provider "aws" {
  region = var.aws_region

  default_tags {
    tags = local.common_tags
  }
}

# Authenticates to the cluster using a short-lived STS token (via the
# aws_eks_cluster_auth data source in eks.tf) instead of an exec-plugin/kubeconfig
# file - so `terraform apply` can manage the Namespace/ServiceAccount objects
# below without you having to run `aws eks update-kubeconfig` first.
provider "kubernetes" {
  host                   = aws_eks_cluster.this.endpoint
  cluster_ca_certificate = base64decode(aws_eks_cluster.this.certificate_authority[0].data)
  token                  = data.aws_eks_cluster_auth.this.token
}
