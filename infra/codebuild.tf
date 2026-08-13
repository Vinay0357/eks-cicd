# Two CodeBuild projects = the pipeline's Build stage and Deploy stage.
# There is no CodeDeploy project here - AWS CodeDeploy does not support EKS as
# a compute platform (only EC2/on-premises, Lambda, ECS), so the Deploy stage
# below (running `kubectl` from buildspec/buildspec-deploy.yml) IS the deploy
# step. This is the standard AWS-documented pattern for EKS + CodePipeline.

resource "aws_codebuild_project" "build" {
  name          = "${local.name_prefix}-build"
  description   = "Runs tests, builds the Docker image, pushes it to ECR"
  service_role  = aws_iam_role.codebuild_build.arn
  build_timeout = 20

  artifacts {
    type = "CODEPIPELINE"
  }

  source {
    type      = "CODEPIPELINE"
    buildspec = "buildspec/buildspec-build.yml"
  }

  environment {
    type            = "LINUX_CONTAINER"
    compute_type    = var.codebuild_compute_type
    image           = var.codebuild_image
    privileged_mode = true # required for `docker build`/`docker push`

    environment_variable {
      name  = "ECR_REPO_URI"
      value = aws_ecr_repository.app.repository_url
    }
  }

  logs_config {
    cloudwatch_logs {
      group_name = aws_cloudwatch_log_group.codebuild_build.name
    }
  }

  tags = local.common_tags
}

resource "aws_codebuild_project" "deploy" {
  name          = "${local.name_prefix}-deploy"
  description   = "Deploys the just-built image to EKS via kubectl (CodeDeploy does not support EKS)"
  service_role  = aws_iam_role.codebuild_deploy.arn
  build_timeout = 15

  artifacts {
    type = "CODEPIPELINE"
  }

  source {
    type      = "CODEPIPELINE"
    buildspec = "buildspec/buildspec-deploy.yml"
  }

  environment {
    type            = "LINUX_CONTAINER"
    compute_type    = var.codebuild_compute_type
    image           = var.codebuild_image
    privileged_mode = false

    environment_variable {
      name  = "EKS_CLUSTER_NAME"
      value = aws_eks_cluster.this.name
    }
    environment_variable {
      name  = "K8S_NAMESPACE"
      value = var.k8s_namespace
    }
  }

  logs_config {
    cloudwatch_logs {
      group_name = aws_cloudwatch_log_group.codebuild_deploy.name
    }
  }

  tags = local.common_tags

  # Don't let the pipeline try to deploy before the controller that makes
  # Ingress/ALB actually work exists, or before this role can reach the cluster.
  depends_on = [
    null_resource.alb_controller_install,
    aws_eks_access_policy_association.codebuild_deploy,
  ]
}
