# Everything you'd realistically need to reference from elsewhere (another
# Terraform root, a script, or just to paste into a terminal) - grouped to
# match the resource-level files above.

# ---------------------------------------------------------------------------
# Networking
# ---------------------------------------------------------------------------

output "vpc_id" {
  description = "ID of the VPC this project created."
  value       = aws_vpc.this.id
}

output "public_subnet_ids" {
  description = "Public subnet IDs (ALB lives here)."
  value       = aws_subnet.public[*].id
}

output "private_subnet_ids" {
  description = "Private subnet IDs (EKS worker nodes/pods live here)."
  value       = aws_subnet.private[*].id
}

# ---------------------------------------------------------------------------
# EKS
# ---------------------------------------------------------------------------

output "eks_cluster_name" {
  description = "EKS cluster name - pass to `aws eks update-kubeconfig --name <this>`."
  value       = aws_eks_cluster.this.name
}

output "eks_cluster_endpoint" {
  description = "EKS API server endpoint."
  value       = aws_eks_cluster.this.endpoint
}

output "eks_cluster_arn" {
  value = aws_eks_cluster.this.arn
}

output "eks_oidc_provider_arn" {
  description = "OIDC provider ARN - reference this when creating any future IRSA role (same pattern as alb-controller.tf)."
  value       = aws_iam_openid_connect_provider.eks.arn
}

output "configure_kubectl_command" {
  description = "Run this once to point your local kubectl at the cluster."
  value       = "aws eks update-kubeconfig --name ${aws_eks_cluster.this.name} --region ${var.aws_region}"
}

# ---------------------------------------------------------------------------
# Application
# ---------------------------------------------------------------------------

output "ecr_repository_url" {
  description = "Push images here (also set as CodeBuild's ECR_REPO_URI env var automatically)."
  value       = aws_ecr_repository.app.repository_url
}

output "k8s_namespace" {
  value = kubernetes_namespace.app.metadata[0].name
}

output "alb_controller_role_arn" {
  description = "IRSA role the AWS Load Balancer Controller runs as."
  value       = aws_iam_role.alb_controller.arn
}

output "get_alb_dns_name_command" {
  description = "The ALB doesn't exist until the first successful deploy creates the Ingress - run this after that to get its DNS name."
  value       = "kubectl get ingress ${var.app_name} -n ${var.k8s_namespace} -o jsonpath='{.status.loadBalancer.ingress[0].hostname}'"
}

# ---------------------------------------------------------------------------
# CI/CD
# ---------------------------------------------------------------------------

output "codestar_connection_arn" {
  description = "GitHub connection ARN. Remember: this needs a ONE-TIME manual authorization in the console before the pipeline's Source stage will work - see infra/codestar-connection.tf."
  value       = aws_codestarconnections_connection.github.arn
}

output "codestar_connection_status" {
  description = "Will show PENDING until you complete the manual authorization step."
  value       = aws_codestarconnections_connection.github.connection_status
}

output "codepipeline_name" {
  value = aws_codepipeline.this.name
}

output "codepipeline_console_url" {
  value = "https://${var.aws_region}.console.aws.amazon.com/codesuite/codepipeline/pipelines/${aws_codepipeline.this.name}/view"
}

output "codebuild_build_project_name" {
  value = aws_codebuild_project.build.name
}

output "codebuild_deploy_project_name" {
  value = aws_codebuild_project.deploy.name
}

output "pipeline_artifact_bucket" {
  value = aws_s3_bucket.pipeline_artifacts.bucket
}
