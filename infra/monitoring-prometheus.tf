# Prometheus - scrapes and stores metrics from three sources:
#   1. cadvisor (via the kubelet's /metrics/cadvisor proxy)  -> real container CPU/memory/network usage
#   2. kube-state-metrics                                    -> Kubernetes object state (see monitoring-kube-state-metrics.tf)
#   3. any pod annotated prometheus.io/scrape: "true"         -> app-level custom metrics (see app/app.py's /metrics)
#
# No Helm, no Prometheus Operator/CRDs - a single Deployment reading a plain
# ConfigMap, same "no Helm" approach as the ALB controller (alb-controller.tf),
# just without needing to shell out to kubectl since this needs no CRDs.

resource "kubernetes_service_account" "prometheus" {
  metadata {
    name      = "prometheus"
    namespace = kubernetes_namespace.monitoring.metadata[0].name
  }
}

resource "kubernetes_cluster_role" "prometheus" {
  metadata {
    name = "${local.name_prefix}-prometheus"
  }

  rule {
    api_groups = [""]
    resources  = ["nodes", "nodes/proxy", "nodes/metrics", "services", "endpoints", "pods"]
    verbs      = ["get", "list", "watch"]
  }

  rule {
    api_groups = [""]
    resources  = ["configmaps"]
    verbs      = ["get"]
  }

  rule {
    api_groups = ["networking.k8s.io"]
    resources  = ["ingresses"]
    verbs      = ["get", "list", "watch"]
  }

  rule {
    non_resource_urls = ["/metrics"]
    verbs             = ["get"]
  }
}

resource "kubernetes_cluster_role_binding" "prometheus" {
  metadata {
    name = "${local.name_prefix}-prometheus"
  }

  role_ref {
    api_group = "rbac.authorization.k8s.io"
    kind      = "ClusterRole"
    name      = kubernetes_cluster_role.prometheus.metadata[0].name
  }

  subject {
    kind      = "ServiceAccount"
    name      = kubernetes_service_account.prometheus.metadata[0].name
    namespace = kubernetes_namespace.monitoring.metadata[0].name
  }
}

# Scrape config: kubernetes_sd_configs do live service-discovery against the
# API server (using this pod's own ServiceAccount token) - nothing here is a
# hardcoded pod/node list, so it stays correct as nodes and pods come and go.
resource "kubernetes_config_map" "prometheus_config" {
  metadata {
    name      = "prometheus-config"
    namespace = kubernetes_namespace.monitoring.metadata[0].name
  }

  data = {
    "prometheus.yml" = <<-EOT
      global:
        scrape_interval: 15s
        evaluation_interval: 15s

      scrape_configs:
        # Prometheus scraping itself
        - job_name: prometheus
          static_configs:
            - targets: ["localhost:9090"]

        # Kubernetes object state (pod/deployment/node counts, restarts, phases...)
        - job_name: kube-state-metrics
          static_configs:
            - targets: ["kube-state-metrics.${kubernetes_namespace.monitoring.metadata[0].name}.svc.cluster.local:8080"]

        # Real container CPU/memory/network usage, proxied through each node's kubelet
        - job_name: kubernetes-nodes-cadvisor
          scheme: https
          tls_config:
            ca_file: /var/run/secrets/kubernetes.io/serviceaccount/ca.crt
            insecure_skip_verify: true
          bearer_token_file: /var/run/secrets/kubernetes.io/serviceaccount/token
          kubernetes_sd_configs:
            - role: node
          relabel_configs:
            - action: labelmap
              regex: __meta_kubernetes_node_label_(.+)
            - target_label: __address__
              replacement: kubernetes.default.svc:443
            - source_labels: [__meta_kubernetes_node_name]
              regex: (.+)
              target_label: __metrics_path__
              replacement: /api/v1/nodes/$${1}/proxy/metrics/cadvisor

        # Any pod anywhere in the cluster that opts in via annotations -
        # this is how app/app.py's /metrics endpoint (see k8s/deployment.yaml's
        # prometheus.io/scrape annotation) gets picked up automatically.
        - job_name: kubernetes-pods
          kubernetes_sd_configs:
            - role: pod
          relabel_configs:
            - source_labels: [__meta_kubernetes_pod_annotation_prometheus_io_scrape]
              action: keep
              regex: true
            - source_labels: [__meta_kubernetes_pod_annotation_prometheus_io_path]
              action: replace
              target_label: __metrics_path__
              regex: (.+)
            - source_labels: [__address__, __meta_kubernetes_pod_annotation_prometheus_io_port]
              action: replace
              regex: ([^:]+)(?::\d+)?;(\d+)
              replacement: $${1}:$${2}
              target_label: __address__
            - action: labelmap
              regex: __meta_kubernetes_pod_label_(.+)
            - source_labels: [__meta_kubernetes_namespace]
              action: replace
              target_label: kubernetes_namespace
            - source_labels: [__meta_kubernetes_pod_name]
              action: replace
              target_label: kubernetes_pod_name
    EOT
  }
}

resource "kubernetes_deployment" "prometheus" {
  metadata {
    name      = "prometheus"
    namespace = kubernetes_namespace.monitoring.metadata[0].name
    labels    = { app = "prometheus" }
  }

  spec {
    replicas = 1 # single replica: this is a demo/learning setup, not an HA Prometheus pair - see README extension notes

    selector {
      match_labels = { app = "prometheus" }
    }

    template {
      metadata {
        labels = { app = "prometheus" }
        annotations = {
          # Prometheus scraping itself is already handled by the static
          # "prometheus" job above - this annotation is left OFF on purpose
          # so the kubernetes-pods job (annotation-based discovery) doesn't
          # also pick it up and double-count it.
        }
      }

      spec {
        service_account_name = kubernetes_service_account.prometheus.metadata[0].name

        # ConfigMap changes need a pod restart to take effect - bump this
        # when you hand-edit prometheus.yml outside of `terraform apply`
        # (the resource's own checksum already forces a restart otherwise).
        container {
          name  = "prometheus"
          image = var.prometheus_image
          args = [
            "--config.file=/etc/prometheus/prometheus.yml",
            "--storage.tsdb.path=/prometheus",
            "--storage.tsdb.retention.time=${var.prometheus_retention}",
            "--web.enable-lifecycle",
          ]

          port {
            name           = "http"
            container_port = 9090
          }

          resources {
            requests = { cpu = "100m", memory = "256Mi" }
            limits   = { cpu = "500m", memory = "512Mi" }
          }

          volume_mount {
            name       = "config"
            mount_path = "/etc/prometheus"
          }
          volume_mount {
            name       = "data"
            mount_path = "/prometheus"
          }

          security_context {
            run_as_non_root            = true
            run_as_user                = 65534
            allow_privilege_escalation = false
            read_only_root_filesystem  = true
            capabilities {
              drop = ["ALL"]
            }
          }

          liveness_probe {
            http_get {
              path = "/-/healthy"
              port = "http"
            }
            initial_delay_seconds = 15
            timeout_seconds       = 5
          }
          readiness_probe {
            http_get {
              path = "/-/ready"
              port = "http"
            }
            initial_delay_seconds = 5
            timeout_seconds       = 5
          }
        }

        volume {
          name = "config"
          config_map {
            name = kubernetes_config_map.prometheus_config.metadata[0].name
          }
        }
        # emptyDir, not a PVC: data does NOT survive a pod restart/reschedule.
        # Fine for a learning setup; for anything real, swap this for a
        # persistent_volume_claim backed by an EBS gp3 StorageClass.
        volume {
          name = "data"
          empty_dir {
            size_limit = "2Gi"
          }
        }
      }
    }
  }
}

resource "kubernetes_service" "prometheus" {
  metadata {
    name      = "prometheus"
    namespace = kubernetes_namespace.monitoring.metadata[0].name
    labels    = { app = "prometheus" }
  }

  spec {
    selector = { app = "prometheus" }

    port {
      name        = "http"
      port        = 9090
      target_port = "http"
    }
  }
}

# Opt-in only (var.enable_prometheus_ingress defaults to false) - Prometheus
# ships with NO authentication, so exposing it publicly is a deliberate,
# explicit choice, not a default. Joins the app's existing ALB (same
# group.name as k8s/ingress.yaml) rather than provisioning a second ALB.
#
# Known limitation: the Prometheus UI's internal links assume it's served at
# "/", so some in-UI navigation can point at the wrong path when reached via
# "/prometheus" on a shared ALB. The API (e.g. /prometheus/api/v1/query) works
# fine for scripts/Grafana either way. `kubectl port-forward` remains the
# reliable way to browse the full UI.
resource "kubernetes_ingress_v1" "prometheus" {
  count = var.enable_prometheus_ingress ? 1 : 0

  metadata {
    name      = "prometheus"
    namespace = kubernetes_namespace.monitoring.metadata[0].name
    annotations = {
      "alb.ingress.kubernetes.io/scheme"           = "internet-facing"
      "alb.ingress.kubernetes.io/target-type"      = "ip"
      "alb.ingress.kubernetes.io/healthcheck-path" = "/-/healthy"
      # Must match k8s/ingress.yaml's group.name to land on the same ALB.
      "alb.ingress.kubernetes.io/group.name"  = "sample-app-group"
      "alb.ingress.kubernetes.io/group.order" = "20" # evaluated before the app's "/" catch-all (order 100)
    }
  }

  spec {
    ingress_class_name = "alb"
    rule {
      http {
        path {
          path      = "/prometheus"
          path_type = "Prefix"
          backend {
            service {
              name = kubernetes_service.prometheus.metadata[0].name
              port {
                number = 9090
              }
            }
          }
        }
      }
    }
  }
}
