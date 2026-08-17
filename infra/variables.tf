# All inputs live here, nowhere else - every other .tf file only ever reads
# var.* or local.*, never hardcodes an environment-specific value. That's what
# makes this project reusable across dev/staging/prod: copy terraform.tfvars,
# change values, done.

# ---------------------------------------------------------------------------
# General
# ---------------------------------------------------------------------------

variable "project_name" {
  description = "Short name used as a prefix for every resource this project creates (cluster, ECR repo, pipeline, IAM roles, etc)."
  type        = string
  default     = "sample-app"
}

variable "environment" {
  description = "Environment name (dev/staging/prod/...) - appended to resource names/tags."
  type        = string
  default     = "dev"
}

variable "aws_region" {
  description = "AWS region everything gets created in."
  type        = string
  default     = "us-east-1"
}

variable "extra_tags" {
  description = "Extra tags merged onto every resource, on top of the standard Project/Environment/ManagedBy tags."
  type        = map(string)
  default     = {}
}

# ---------------------------------------------------------------------------
# Networking
# ---------------------------------------------------------------------------

variable "vpc_cidr" {
  description = "CIDR block for the VPC this project creates."
  type        = string
  default     = "10.0.0.0/16"
}

variable "az_count" {
  description = "Number of Availability Zones to spread subnets across. EKS requires at least 2."
  type        = number
  default     = 2
  validation {
    condition     = var.az_count >= 2
    error_message = "EKS requires subnets in at least 2 Availability Zones."
  }
}

variable "public_subnet_newbits" {
  description = "cidrsubnet() newbits for public subnets (e.g. 8 turns a /16 VPC into /24 subnets). Public subnets host the ALB only, not workloads - kept small."
  type        = number
  default     = 8
}

variable "private_subnet_newbits" {
  description = "cidrsubnet() newbits for private subnets. Private subnets host the EKS worker nodes/pods - kept larger than public."
  type        = number
  default     = 4
}

variable "single_nat_gateway" {
  description = "true = one shared NAT Gateway for all private subnets (cheaper, single point of failure). false = one NAT Gateway per AZ (higher availability, ~$32/mo extra per additional AZ)."
  type        = bool
  default     = true
}

# ---------------------------------------------------------------------------
# EKS
# ---------------------------------------------------------------------------

variable "eks_cluster_version" {
  description = "Kubernetes version for the EKS control plane. AWS periodically stops publishing node group AMIs for older versions (e.g. 1.30 started failing node group creation with \"Requested AMI for this version 1.30 is not supported\") - if apply fails with that error, bump this to whatever version the error message suggests. Keep buildspec/buildspec-deploy.yml's KUBECTL_VERSION within +/-1 minor version of whatever you set here."
  type        = string
  default     = "1.34"
}

variable "eks_endpoint_public_access" {
  description = "Whether the EKS API server endpoint is reachable from the public internet. false = only reachable from inside the VPC (more secure, but CodeBuild/kubectl from your laptop then need VPN/bastion access - see README)."
  type        = bool
  default     = true
}

variable "eks_endpoint_public_access_cidrs" {
  description = "CIDR blocks allowed to reach the public EKS API endpoint, when eks_endpoint_public_access = true. Default is wide open - tighten this to your office/VPN CIDR before using this anywhere real."
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

variable "node_instance_types" {
  description = "EC2 instance types for the managed node group."
  type        = list(string)
  default     = ["t3.medium"]
}

variable "node_capacity_type" {
  description = "ON_DEMAND or SPOT."
  type        = string
  default     = "ON_DEMAND"
  validation {
    condition     = contains(["ON_DEMAND", "SPOT"], var.node_capacity_type)
    error_message = "node_capacity_type must be ON_DEMAND or SPOT."
  }
}

variable "node_desired_size" {
  description = "Desired number of worker nodes."
  type        = number
  default     = 2
}

variable "node_min_size" {
  description = "Minimum number of worker nodes."
  type        = number
  default     = 2
}

variable "node_max_size" {
  description = "Maximum number of worker nodes."
  type        = number
  default     = 4
}

variable "node_disk_size_gb" {
  description = "Root EBS volume size (GB) for each worker node."
  type        = number
  default     = 30
}

# ---------------------------------------------------------------------------
# Application / Kubernetes
# ---------------------------------------------------------------------------

variable "k8s_namespace" {
  description = "Kubernetes namespace the application is deployed into. Created by Terraform (see k8s-app-namespace.tf); the CI/CD pipeline only manages objects inside it."
  type        = string
  default     = "sample-app"
}

variable "app_name" {
  description = "Name used for the ECR repo, k8s Deployment/Service selectors, and CodeBuild/CodePipeline resource names."
  type        = string
  default     = "sample-app"
}

# ---------------------------------------------------------------------------
# Monitoring - Prometheus + Grafana
# ---------------------------------------------------------------------------

variable "monitoring_namespace" {
  description = "Kubernetes namespace Prometheus, Grafana, and kube-state-metrics are deployed into. Separate from k8s_namespace on purpose - monitoring is platform infra, not part of the app."
  type        = string
  default     = "monitoring"
}

variable "prometheus_image" {
  description = "Prometheus container image."
  type        = string
  default     = "prom/prometheus:v2.54.1"
}

variable "prometheus_retention" {
  description = "How long Prometheus keeps scraped data before dropping it. Data lives on an emptyDir (see monitoring-prometheus.tf), so it's also lost on pod restart regardless of this setting - see README for how to add persistent storage."
  type        = string
  default     = "15d"
}

variable "kube_state_metrics_image" {
  description = "kube-state-metrics container image - turns Kubernetes object state (pod/deployment/node counts, restarts, etc) into Prometheus metrics."
  type        = string
  default     = "registry.k8s.io/kube-state-metrics/kube-state-metrics:v2.13.0"
}

variable "grafana_image" {
  description = "Grafana container image."
  type        = string
  default     = "grafana/grafana:11.2.0"
}

variable "grafana_admin_username" {
  description = "Grafana admin username. The password is auto-generated (see outputs.tf: grafana_admin_password) - never hardcoded here."
  type        = string
  default     = "admin"
}

variable "enable_grafana_ingress" {
  description = "true = Grafana joins the app's existing ALB (same group.name as k8s/ingress.yaml, path /grafana) - no extra ALB, no meaningful extra cost. false = Grafana is only reachable via `kubectl port-forward` (see outputs.tf)."
  type        = bool
  default     = true
}

variable "grafana_domain" {
  description = "Domain Grafana uses when building absolute URLs (OAuth callbacks, alert links, shared-dashboard links). Leave empty for the first apply - the ALB's DNS name doesn't exist yet. After apply, once the app's Ingress has created the ALB (see the get_alb_dns_name_command / grafana_url outputs), set this to that ALB hostname and re-apply for fully correct absolute links. The Grafana UI itself (browsing, navigation, API calls) works correctly either way - this only affects generated absolute links."
  type        = string
  default     = ""
}

variable "enable_prometheus_ingress" {
  description = "true = Prometheus also joins the app's ALB at path /prometheus. Prometheus has NO built-in authentication, so this defaults to false - leave it off unless you've put something in front of it (e.g. restrict eks_endpoint_public_access_cidrs-style IP allow-listing at a WAF, or add real auth). kubectl port-forward is the safe default for reaching it."
  type        = bool
  default     = false
}

# ---------------------------------------------------------------------------
# CI/CD - GitHub source
# ---------------------------------------------------------------------------

variable "github_owner" {
  description = "GitHub org or username that owns the repository (e.g. \"my-org\" in github.com/my-org/my-repo)."
  type        = string
}

variable "github_repo" {
  description = "GitHub repository name (e.g. \"my-repo\" in github.com/my-org/my-repo)."
  type        = string
}

variable "github_branch" {
  description = "Branch CodePipeline watches for changes."
  type        = string
  default     = "main"
}

# ---------------------------------------------------------------------------
# CI/CD - CodeBuild
# ---------------------------------------------------------------------------

variable "codebuild_image" {
  description = "Docker image CodeBuild runs its build/deploy steps in. Must support privileged mode for `docker build` to work in the build stage."
  type        = string
  default     = "aws/codebuild/amazonlinux2-x86_64-standard:5.0"
}

variable "codebuild_compute_type" {
  description = "CodeBuild compute size."
  type        = string
  default     = "BUILD_GENERAL1_SMALL"
}

# ---------------------------------------------------------------------------
# Locals
# ---------------------------------------------------------------------------

locals {
  name_prefix = "${var.project_name}-${var.environment}"

  common_tags = merge(
    {
      Project     = var.project_name
      Environment = var.environment
      ManagedBy   = "terraform"
    },
    var.extra_tags
  )
}
