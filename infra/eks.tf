# The EKS control plane, its IAM role, and its OIDC provider (the piece that
# makes IRSA - IAM Roles for Service Accounts - possible; the ALB controller's
# role in alb-controller.tf, and any future pod-level IAM role, depend on this).
#
# authentication_mode = "API" (not the legacy aws-auth ConfigMap) - cluster
# access is granted entirely via aws_eks_access_entry resources (see this file
# and infra/iam-eks-access.tf), which is the modern, Terraform-native way to
# manage "who can kubectl into this cluster."

resource "aws_iam_role" "eks_cluster" {
  name = "${local.name_prefix}-eks-cluster-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "eks.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })

  tags = local.common_tags
}

resource "aws_iam_role_policy_attachment" "eks_cluster_policy" {
  role       = aws_iam_role.eks_cluster.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEKSClusterPolicy"
}

resource "aws_security_group" "eks_cluster" {
  name        = "${local.name_prefix}-eks-cluster-sg"
  description = "Additional SG for the EKS control plane ENIs (EKS also manages its own cluster SG automatically)"
  vpc_id      = aws_vpc.this.id

  egress {
    description = "Allow all outbound"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = merge(local.common_tags, {
    Name = "${local.name_prefix}-eks-cluster-sg"
  })
}

resource "aws_eks_cluster" "this" {
  name     = local.name_prefix
  role_arn = aws_iam_role.eks_cluster.arn
  version  = var.eks_cluster_version

  vpc_config {
    subnet_ids = concat(aws_subnet.public[*].id, aws_subnet.private[*].id)
    # Worker nodes + pods live in private subnets only, but the control plane
    # ENIs themselves span both - the public subnets here are for the ALB, not
    # for exposing the API server (that's controlled separately below).
    security_group_ids      = [aws_security_group.eks_cluster.id]
    endpoint_public_access  = var.eks_endpoint_public_access
    endpoint_private_access = true
    public_access_cidrs     = var.eks_endpoint_public_access_cidrs
  }

  access_config {
    authentication_mode                         = "API"
    bootstrap_cluster_creator_admin_permissions = true
  }

  enabled_cluster_log_types = ["api", "audit", "authenticator"]

  tags = local.common_tags

  depends_on = [aws_iam_role_policy_attachment.eks_cluster_policy]
}

# Short-lived auth token used by the `kubernetes` provider (see providers.tf) -
# regenerated every `terraform apply`/`plan`, never stored anywhere.
data "aws_eks_cluster_auth" "this" {
  name = aws_eks_cluster.this.name
}

# ---------------------------------------------------------------------------
# OIDC provider - required for IRSA. Every pod-level IAM role in this project
# (the ALB controller's, and any future one for the app itself) trusts this.
# ---------------------------------------------------------------------------

data "tls_certificate" "eks_oidc" {
  url = aws_eks_cluster.this.identity[0].oidc[0].issuer
}

resource "aws_iam_openid_connect_provider" "eks" {
  url             = aws_eks_cluster.this.identity[0].oidc[0].issuer
  client_id_list  = ["sts.amazonaws.com"]
  thumbprint_list = [data.tls_certificate.eks_oidc.certificates[0].sha1_fingerprint]

  tags = local.common_tags
}

# ---------------------------------------------------------------------------
# CloudWatch log group for the control plane logs enabled above. EKS creates
# one automatically on first log line if this doesn't exist, but declaring it
# ourselves means we control retention (and Terraform can tear it down cleanly).
# ---------------------------------------------------------------------------

resource "aws_cloudwatch_log_group" "eks_cluster" {
  name              = "/aws/eks/${local.name_prefix}/cluster"
  retention_in_days = 14

  tags = local.common_tags
}
