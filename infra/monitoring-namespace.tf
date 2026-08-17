# Monitoring stack (Prometheus + Grafana + kube-state-metrics) lives in its own
# namespace, separate from the app's (var.k8s_namespace) - it's platform infra
# the CI/CD pipeline never touches, same reasoning as k8s-app-namespace.tf.

resource "kubernetes_namespace" "monitoring" {
  metadata {
    name = var.monitoring_namespace
    labels = {
      "app.kubernetes.io/managed-by" = "terraform"
    }
  }

  depends_on = [aws_eks_node_group.default]
}
