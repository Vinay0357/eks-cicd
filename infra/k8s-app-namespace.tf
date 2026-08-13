# The app's namespace + ServiceAccount are treated as *infrastructure* (rarely
# change, define a security boundary) and owned by Terraform - not by the CI/CD
# pipeline. The pipeline (buildspec/buildspec-deploy.yml) only ever touches
# Deployment/Service/Ingress objects *inside* this namespace, which is also why
# its IAM access entry (infra/iam-eks-access.tf) can be scoped down to just this
# one namespace instead of needing cluster-admin.

resource "kubernetes_namespace" "app" {
  metadata {
    name = var.k8s_namespace
    labels = {
      "app.kubernetes.io/managed-by" = "terraform"
    }
  }

  depends_on = [aws_eks_node_group.default]
}

resource "kubernetes_service_account" "app" {
  metadata {
    name      = var.app_name
    namespace = kubernetes_namespace.app.metadata[0].name
    # No IRSA role annotation today - this app doesn't call any AWS APIs yet.
    # The moment it needs one, add it here:
    #   annotations = { "eks.amazonaws.com/role-arn" = aws_iam_role.some_app_role.arn }
  }
}
