# Being a valid IAM principal (iam-codebuild.tf) grants ZERO Kubernetes
# permissions on its own - EKS access entries are the separate, explicit
# Kubernetes-side grant. Modern equivalent of hand-editing the aws-auth
# ConfigMap, fully managed by Terraform instead.
#
# Scoped to the app's namespace only (AmazonEKSEditPolicy, type=namespace) -
# the CodeBuild deploy role can create/update/delete Deployments, Services,
# Ingresses, etc *inside sample-app*, and nothing else. It cannot touch other
# namespaces, cluster-scoped resources, or RBAC itself.

resource "aws_eks_access_entry" "codebuild_deploy" {
  cluster_name  = aws_eks_cluster.this.name
  principal_arn = aws_iam_role.codebuild_deploy.arn
  type          = "STANDARD"

  tags = local.common_tags
}

resource "aws_eks_access_policy_association" "codebuild_deploy" {
  cluster_name  = aws_eks_cluster.this.name
  principal_arn = aws_iam_role.codebuild_deploy.arn
  policy_arn    = "arn:${data.aws_partition.current.partition}:eks::aws:cluster-access-policy/AmazonEKSEditPolicy"

  access_scope {
    type       = "namespace"
    namespaces = [var.k8s_namespace]
  }

  depends_on = [aws_eks_access_entry.codebuild_deploy]
}
