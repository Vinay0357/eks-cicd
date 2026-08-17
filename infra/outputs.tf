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
# Monitoring - Prometheus + Grafana
# ---------------------------------------------------------------------------

output "monitoring_namespace" {
  description = "Namespace holding Prometheus, Grafana, and kube-state-metrics."
  value       = kubernetes_namespace.monitoring.metadata[0].name
}

output "prometheus_internal_url" {
  description = "Prometheus's in-cluster DNS name - what Grafana's datasource, and any other in-cluster client, uses to reach it."
  value       = "http://${kubernetes_service.prometheus.metadata[0].name}.${kubernetes_namespace.monitoring.metadata[0].name}.svc.cluster.local:9090"
}

output "prometheus_port_forward_command" {
  description = "Run this, then open http://localhost:9090 - the reliable way to browse the full Prometheus UI regardless of enable_prometheus_ingress."
  value       = "kubectl port-forward -n ${var.monitoring_namespace} svc/prometheus 9090:9090"
}

output "prometheus_url" {
  description = "Only set if enable_prometheus_ingress = true. Prometheus has no built-in auth - see the enable_prometheus_ingress variable before turning this on."
  value       = var.enable_prometheus_ingress ? "http://<alb-dns-name>/prometheus (run: terraform output -raw get_alb_dns_name_command | bash)" : "disabled - see prometheus_port_forward_command, or set enable_prometheus_ingress = true"
}

output "grafana_internal_url" {
  description = "Grafana's in-cluster DNS name."
  value       = "http://${kubernetes_service.grafana.metadata[0].name}.${kubernetes_namespace.monitoring.metadata[0].name}.svc.cluster.local:3000"
}

output "grafana_port_forward_command" {
  description = "Run this, then open http://localhost:3000 - works regardless of enable_grafana_ingress."
  value       = "kubectl port-forward -n ${var.monitoring_namespace} svc/grafana 3000:3000"
}

output "grafana_url" {
  description = "Only set if enable_grafana_ingress = true (the default). Get the actual hostname with: terraform output -raw get_alb_dns_name_command | bash"
  value       = var.enable_grafana_ingress ? "http://<alb-dns-name>/grafana (run: terraform output -raw get_alb_dns_name_command | bash to get <alb-dns-name>)" : "disabled - see grafana_port_forward_command, or set enable_grafana_ingress = true"
}

output "grafana_admin_username" {
  description = "Grafana login username."
  value       = var.grafana_admin_username
}

output "grafana_admin_password" {
  description = "Grafana login password - auto-generated, never hardcoded. Marked sensitive so it doesn't print by default; reveal it with: terraform output -raw grafana_admin_password. It's also always retrievable straight from the cluster (bypassing Terraform state entirely) with: kubectl get secret grafana-admin -n monitoring -o jsonpath='{.data.admin-password}' | base64 -d"
  value       = random_password.grafana_admin.result
  sensitive   = true
}

output "grafana_get_password_kubectl_command" {
  description = "Same password as grafana_admin_password, fetched directly from the cluster instead of Terraform state/output - handy if someone other than whoever ran `terraform apply` needs it."
  value       = "kubectl get secret grafana-admin -n ${var.monitoring_namespace} -o jsonpath='{.data.admin-password}' | base64 -d && echo"
}

output "dashboards_provisioned" {
  description = "What's already in Grafana after apply, no manual setup - a Prometheus datasource plus one starter dashboard covering pod CPU/memory/restarts and the app's own request rate + p95 latency."
  value       = "Prometheus datasource (auto) + \"Sample App - Cluster & Request Overview\" dashboard (auto) - see infra/monitoring/grafana-dashboard.json.tpl"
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
