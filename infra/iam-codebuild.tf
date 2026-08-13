# Two separate CodeBuild roles, not one shared role - least privilege:
#   codebuild_build   needs to push images to ECR, doesn't need EKS access at all
#   codebuild_deploy  needs EKS access (see iam-eks-access.tf), doesn't need ECR push
# Neither one gets anything close to admin.

data "aws_iam_policy_document" "codebuild_assume_role" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["codebuild.amazonaws.com"]
    }
  }
}

# ---------------------------------------------------------------------------
# Build role: tests + docker build + push to ECR
# ---------------------------------------------------------------------------

resource "aws_iam_role" "codebuild_build" {
  name               = "${local.name_prefix}-codebuild-build"
  assume_role_policy = data.aws_iam_policy_document.codebuild_assume_role.json

  tags = local.common_tags
}

data "aws_iam_policy_document" "codebuild_build" {
  statement {
    sid       = "Logs"
    effect    = "Allow"
    actions   = ["logs:CreateLogGroup", "logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.codebuild_build.arn}:*"]
  }

  statement {
    sid       = "ArtifactBucket"
    effect    = "Allow"
    actions   = ["s3:GetObject", "s3:GetObjectVersion", "s3:PutObject"]
    resources = ["${aws_s3_bucket.pipeline_artifacts.arn}/*"]
  }

  statement {
    sid       = "EcrAuth"
    effect    = "Allow"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"] # this specific action does not support resource-level restriction
  }

  statement {
    sid    = "EcrPush"
    effect = "Allow"
    actions = [
      "ecr:BatchCheckLayerAvailability",
      "ecr:GetDownloadUrlForLayer",
      "ecr:BatchGetImage",
      "ecr:InitiateLayerUpload",
      "ecr:UploadLayerPart",
      "ecr:CompleteLayerUpload",
      "ecr:PutImage",
    ]
    resources = [aws_ecr_repository.app.arn]
  }
}

resource "aws_iam_role_policy" "codebuild_build" {
  name   = "${local.name_prefix}-codebuild-build-policy"
  role   = aws_iam_role.codebuild_build.id
  policy = data.aws_iam_policy_document.codebuild_build.json
}

resource "aws_cloudwatch_log_group" "codebuild_build" {
  name              = "/aws/codebuild/${local.name_prefix}-build"
  retention_in_days = 14

  tags = local.common_tags
}

# ---------------------------------------------------------------------------
# Deploy role: kubectl apply against EKS (scoped to one namespace - see
# iam-eks-access.tf for the Kubernetes-side RBAC grant that pairs with this)
# ---------------------------------------------------------------------------

resource "aws_iam_role" "codebuild_deploy" {
  name               = "${local.name_prefix}-codebuild-deploy"
  assume_role_policy = data.aws_iam_policy_document.codebuild_assume_role.json

  tags = local.common_tags
}

data "aws_iam_policy_document" "codebuild_deploy" {
  statement {
    sid       = "Logs"
    effect    = "Allow"
    actions   = ["logs:CreateLogGroup", "logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.codebuild_deploy.arn}:*"]
  }

  statement {
    sid       = "ArtifactBucket"
    effect    = "Allow"
    actions   = ["s3:GetObject", "s3:GetObjectVersion"]
    resources = ["${aws_s3_bucket.pipeline_artifacts.arn}/*"]
  }

  statement {
    sid       = "EksDescribeForKubeconfig"
    effect    = "Allow"
    actions   = ["eks:DescribeCluster"]
    resources = [aws_eks_cluster.this.arn]
  }
}

resource "aws_iam_role_policy" "codebuild_deploy" {
  name   = "${local.name_prefix}-codebuild-deploy-policy"
  role   = aws_iam_role.codebuild_deploy.id
  policy = data.aws_iam_policy_document.codebuild_deploy.json
}

resource "aws_cloudwatch_log_group" "codebuild_deploy" {
  name              = "/aws/codebuild/${local.name_prefix}-deploy"
  retention_in_days = 14

  tags = local.common_tags
}
