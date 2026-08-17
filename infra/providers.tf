provider "aws" {
  region = var.aws_region

  default_tags {
    tags = local.common_tags
  }
}

# Authenticates via `exec`, calling `aws eks get-token` at the moment each
# Kubernetes API request actually happens - not a token computed once, up
# front, and reused for the whole run. That's a deliberate fix, not a style
# choice: a plan-time `data.aws_eks_cluster_auth` token (the previous
# approach) gets baked into the provider config early, and on long applies
# (waiting on the EKS control plane + node group) or on `terraform destroy`
# specifically, that token can end up stale or evaluated before it's fully
# resolved - the API server then can't identify the caller at all and
# rejects the request as `system:anonymous`, regardless of your IAM
# permissions. `exec` re-invokes the AWS CLI fresh every time, so this can't
# go stale mid-run. Needs the `aws` CLI installed (already a prerequisite).
provider "kubernetes" {
  host                   = aws_eks_cluster.this.endpoint
  cluster_ca_certificate = base64decode(aws_eks_cluster.this.certificate_authority[0].data)

  exec {
    api_version = "client.authentication.k8s.io/v1beta1"
    command     = "aws"
    args        = ["eks", "get-token", "--cluster-name", aws_eks_cluster.this.name, "--region", var.aws_region]
  }
}
