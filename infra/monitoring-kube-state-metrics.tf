# kube-state-metrics turns Kubernetes *object state* (pod phase, deployment
# replica counts, restart counts, node conditions, etc) into Prometheus
# metrics - distinct from cadvisor, which reports actual container CPU/memory
# usage (scraped directly from the kubelet - see monitoring-prometheus.tf).
# Together they're what "how healthy is the cluster" actually means.
#
# No Helm chart - this is the same handful of objects the official static
# manifests create, expressed directly as Kubernetes provider resources.

resource "kubernetes_service_account" "kube_state_metrics" {
  metadata {
    name      = "kube-state-metrics"
    namespace = kubernetes_namespace.monitoring.metadata[0].name
  }
}

resource "kubernetes_cluster_role" "kube_state_metrics" {
  metadata {
    name = "${local.name_prefix}-kube-state-metrics"
  }

  rule {
    api_groups = [""]
    resources = [
      "configmaps", "secrets", "nodes", "pods", "services", "serviceaccounts",
      "resourcequotas", "replicationcontrollers", "limitranges",
      "persistentvolumeclaims", "persistentvolumes", "namespaces", "endpoints"
    ]
    verbs = ["list", "watch"]
  }

  rule {
    api_groups = ["apps"]
    resources  = ["statefulsets", "daemonsets", "deployments", "replicasets"]
    verbs      = ["list", "watch"]
  }

  rule {
    api_groups = ["batch"]
    resources  = ["cronjobs", "jobs"]
    verbs      = ["list", "watch"]
  }

  rule {
    api_groups = ["autoscaling"]
    resources  = ["horizontalpodautoscalers"]
    verbs      = ["list", "watch"]
  }

  rule {
    api_groups = ["networking.k8s.io"]
    resources  = ["ingresses"]
    verbs      = ["list", "watch"]
  }

  rule {
    api_groups = ["storage.k8s.io"]
    resources  = ["storageclasses", "volumeattachments"]
    verbs      = ["list", "watch"]
  }

  rule {
    api_groups = ["policy"]
    resources  = ["poddisruptionbudgets"]
    verbs      = ["list", "watch"]
  }
}

resource "kubernetes_cluster_role_binding" "kube_state_metrics" {
  metadata {
    name = "${local.name_prefix}-kube-state-metrics"
  }

  role_ref {
    api_group = "rbac.authorization.k8s.io"
    kind      = "ClusterRole"
    name      = kubernetes_cluster_role.kube_state_metrics.metadata[0].name
  }

  subject {
    kind      = "ServiceAccount"
    name      = kubernetes_service_account.kube_state_metrics.metadata[0].name
    namespace = kubernetes_namespace.monitoring.metadata[0].name
  }
}

resource "kubernetes_deployment" "kube_state_metrics" {
  metadata {
    name      = "kube-state-metrics"
    namespace = kubernetes_namespace.monitoring.metadata[0].name
    labels    = { app = "kube-state-metrics" }
  }

  spec {
    replicas = 1 # a single replica is the norm for this component - it's stateless and cheap to restart

    selector {
      match_labels = { app = "kube-state-metrics" }
    }

    template {
      metadata {
        labels = { app = "kube-state-metrics" }
      }

      spec {
        service_account_name = kubernetes_service_account.kube_state_metrics.metadata[0].name

        container {
          name  = "kube-state-metrics"
          image = var.kube_state_metrics_image

          port {
            name           = "http-metrics"
            container_port = 8080
          }
          port {
            name           = "telemetry"
            container_port = 8081
          }

          resources {
            requests = { cpu = "50m", memory = "64Mi" }
            limits   = { cpu = "150m", memory = "128Mi" }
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
              path = "/livez"
              port = "http-metrics"
            }
            initial_delay_seconds = 5
            timeout_seconds       = 5
          }
          readiness_probe {
            http_get {
              path = "/readyz"
              port = "telemetry"
            }
            initial_delay_seconds = 5
            timeout_seconds       = 5
          }
        }
      }
    }
  }
}

resource "kubernetes_service" "kube_state_metrics" {
  metadata {
    name      = "kube-state-metrics"
    namespace = kubernetes_namespace.monitoring.metadata[0].name
    labels    = { app = "kube-state-metrics" }
  }

  spec {
    selector = { app = "kube-state-metrics" }

    port {
      name        = "http-metrics"
      port        = 8080
      target_port = "http-metrics"
    }
  }
}
