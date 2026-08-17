# Grafana - reads from the Prometheus deployed in monitoring-prometheus.tf,
# auto-provisioned with that datasource plus one starter dashboard (cluster
# CPU/memory/restarts + the app's own request rate & latency) so there's
# something real to look at immediately after `terraform apply`, not an empty
# shell you'd have to build yourself first.
#
# No Helm - a Deployment + ConfigMaps (provisioning is just files Grafana
# reads on startup) + a Secret for the generated admin password.

resource "random_password" "grafana_admin" {
  length  = 20
  special = true
  # Restrict to characters that are safe unescaped in YAML/shell/URLs - avoids
  # a generated password that accidentally breaks the env-var injection below.
  override_special = "-_."
}

resource "kubernetes_secret" "grafana_admin" {
  metadata {
    name      = "grafana-admin"
    namespace = kubernetes_namespace.monitoring.metadata[0].name
  }

  data = {
    admin-user     = var.grafana_admin_username
    admin-password = random_password.grafana_admin.result
  }
}

resource "kubernetes_config_map" "grafana_datasources" {
  metadata {
    name      = "grafana-datasources"
    namespace = kubernetes_namespace.monitoring.metadata[0].name
  }

  data = {
    "datasource.yaml" = <<-EOT
      apiVersion: 1
      datasources:
        - name: Prometheus
          uid: prometheus
          type: prometheus
          access: proxy
          url: http://${kubernetes_service.prometheus.metadata[0].name}.${kubernetes_namespace.monitoring.metadata[0].name}.svc.cluster.local:9090
          isDefault: true
          editable: false
    EOT
  }
}

resource "kubernetes_config_map" "grafana_dashboard_provider" {
  metadata {
    name      = "grafana-dashboard-provider"
    namespace = kubernetes_namespace.monitoring.metadata[0].name
  }

  data = {
    "dashboards.yaml" = <<-EOT
      apiVersion: 1
      providers:
        - name: default
          orgId: 1
          folder: ""
          type: file
          disableDeletion: false
          updateIntervalSeconds: 30
          allowUiUpdates: true
          options:
            path: /var/lib/grafana/dashboards
    EOT
  }
}

resource "kubernetes_config_map" "grafana_dashboards" {
  metadata {
    name      = "grafana-dashboards"
    namespace = kubernetes_namespace.monitoring.metadata[0].name
  }

  data = {
    "sample-app-overview.json" = templatefile(
      "${path.module}/monitoring/grafana-dashboard.json.tpl",
      { app_namespace = var.k8s_namespace }
    )
  }
}

resource "kubernetes_deployment" "grafana" {
  metadata {
    name      = "grafana"
    namespace = kubernetes_namespace.monitoring.metadata[0].name
    labels    = { app = "grafana" }
  }

  spec {
    replicas = 1

    selector {
      match_labels = { app = "grafana" }
    }

    template {
      metadata {
        labels = { app = "grafana" }
      }

      spec {
        container {
          name  = "grafana"
          image = var.grafana_image

          port {
            name           = "http"
            container_port = 3000
          }

          env {
            name = "GF_SECURITY_ADMIN_USER"
            value_from {
              secret_key_ref {
                name = kubernetes_secret.grafana_admin.metadata[0].name
                key  = "admin-user"
              }
            }
          }
          env {
            name = "GF_SECURITY_ADMIN_PASSWORD"
            value_from {
              secret_key_ref {
                name = kubernetes_secret.grafana_admin.metadata[0].name
                key  = "admin-password"
              }
            }
          }
          # Served at /grafana on the shared ALB (see the Ingress below) -
          # these two make Grafana aware it's not living at "/". See the
          # grafana_domain variable for why GF_SERVER_DOMAIN starts empty.
          env {
            name  = "GF_SERVER_ROOT_URL"
            value = "%(protocol)s://%(domain)s/grafana/"
          }
          env {
            name  = "GF_SERVER_SERVE_FROM_SUB_PATH"
            value = "true"
          }
          env {
            name  = "GF_SERVER_DOMAIN"
            value = var.grafana_domain != "" ? var.grafana_domain : "localhost"
          }
          env {
            name  = "GF_USERS_ALLOW_SIGN_UP"
            value = "false"
          }
          env {
            name  = "GF_AUTH_ANONYMOUS_ENABLED"
            value = "false"
          }

          resources {
            requests = { cpu = "100m", memory = "128Mi" }
            limits   = { cpu = "300m", memory = "256Mi" }
          }

          volume_mount {
            name       = "datasources"
            mount_path = "/etc/grafana/provisioning/datasources"
          }
          volume_mount {
            name       = "dashboard-provider"
            mount_path = "/etc/grafana/provisioning/dashboards"
          }
          volume_mount {
            name       = "dashboards"
            mount_path = "/var/lib/grafana/dashboards"
          }
          volume_mount {
            name       = "data"
            mount_path = "/var/lib/grafana"
          }
          volume_mount {
            name       = "tmp"
            mount_path = "/tmp"
          }

          security_context {
            run_as_non_root            = true
            run_as_user                = 472 # the grafana/grafana image's built-in "grafana" user
            run_as_group               = 472
            allow_privilege_escalation = false
            read_only_root_filesystem  = true
            capabilities {
              drop = ["ALL"]
            }
          }

          # These hit the pod directly (bypass the ALB/Ingress), and with
          # GF_SERVER_SERVE_FROM_SUB_PATH=true Grafana mounts its whole app
          # under /grafana internally too - so the health endpoint moves with it.
          liveness_probe {
            http_get {
              path = "/grafana/api/health"
              port = "http"
            }
            initial_delay_seconds = 10
            timeout_seconds       = 5
          }
          readiness_probe {
            http_get {
              path = "/grafana/api/health"
              port = "http"
            }
            initial_delay_seconds = 5
            timeout_seconds       = 5
          }
        }

        security_context {
          fs_group = 472
        }

        volume {
          name = "datasources"
          config_map {
            name = kubernetes_config_map.grafana_datasources.metadata[0].name
          }
        }
        volume {
          name = "dashboard-provider"
          config_map {
            name = kubernetes_config_map.grafana_dashboard_provider.metadata[0].name
          }
        }
        volume {
          name = "dashboards"
          config_map {
            name = kubernetes_config_map.grafana_dashboards.metadata[0].name
          }
        }
        # emptyDir, not a PVC: Grafana's own DB (users, dashboard edits made
        # via the UI, star/favorites) does NOT survive a pod restart. The
        # starter dashboard is fine either way since it's re-provisioned from
        # the ConfigMap above on every start - only manual UI changes are at
        # risk. For anything real, swap this for a persistent_volume_claim.
        volume {
          name = "data"
          empty_dir {
            size_limit = "256Mi"
          }
        }
        volume {
          name = "tmp"
          empty_dir {
            size_limit = "64Mi"
          }
        }
      }
    }
  }
}

resource "kubernetes_service" "grafana" {
  metadata {
    name      = "grafana"
    namespace = kubernetes_namespace.monitoring.metadata[0].name
    labels    = { app = "grafana" }
  }

  spec {
    selector = { app = "grafana" }

    port {
      name        = "http"
      port        = 3000
      target_port = "http"
    }
  }
}

# On by default (unlike Prometheus's Ingress) - Grafana has real
# authentication in front of it, and this shares the app's existing ALB
# (same group.name as k8s/ingress.yaml), so there's no meaningful extra cost.
resource "kubernetes_ingress_v1" "grafana" {
  count = var.enable_grafana_ingress ? 1 : 0

  metadata {
    name      = "grafana"
    namespace = kubernetes_namespace.monitoring.metadata[0].name
    annotations = {
      "alb.ingress.kubernetes.io/scheme"           = "internet-facing"
      "alb.ingress.kubernetes.io/target-type"      = "ip"
      "alb.ingress.kubernetes.io/healthcheck-path" = "/grafana/api/health"
      # Must match k8s/ingress.yaml's group.name to land on the same ALB.
      "alb.ingress.kubernetes.io/group.name"  = "sample-app-group"
      "alb.ingress.kubernetes.io/group.order" = "10" # evaluated before /prometheus (20) and the app's "/" catch-all (100)
    }
  }

  spec {
    ingress_class_name = "alb"
    rule {
      http {
        path {
          path      = "/grafana"
          path_type = "Prefix"
          backend {
            service {
              name = kubernetes_service.grafana.metadata[0].name
              port {
                number = 3000
              }
            }
          }
        }
      }
    }
  }
}
