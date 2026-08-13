# Source (GitHub via CodeStar Connections) -> Build (CodeBuild) -> Deploy (CodeBuild).
# Three stages, two CodeBuild projects, zero CodeDeploy - see codebuild.tf for why.

resource "aws_codepipeline" "this" {
  name     = "${local.name_prefix}-pipeline"
  role_arn = aws_iam_role.codepipeline.arn

  artifact_store {
    type     = "S3"
    location = aws_s3_bucket.pipeline_artifacts.bucket
  }

  stage {
    name = "Source"

    action {
      name             = "Source"
      category         = "Source"
      owner            = "AWS"
      provider         = "CodeStarSourceConnection"
      version          = "1"
      output_artifacts = ["SourceOutput"]

      configuration = {
        ConnectionArn    = aws_codestarconnections_connection.github.arn
        FullRepositoryId = "${var.github_owner}/${var.github_repo}"
        BranchName       = var.github_branch
        DetectChanges    = "true"
      }
    }
  }

  stage {
    name = "Build"

    action {
      name             = "Build"
      category         = "Build"
      owner            = "AWS"
      provider         = "CodeBuild"
      version          = "1"
      input_artifacts  = ["SourceOutput"]
      output_artifacts = ["BuildOutput"]

      configuration = {
        ProjectName = aws_codebuild_project.build.name
      }
    }
  }

  stage {
    name = "Deploy"

    action {
      name     = "Deploy"
      category = "Build" # yes, "Build" - CodeBuild-as-a-deploy-step has no separate "Deploy" category/provider
      owner    = "AWS"
      provider = "CodeBuild"
      version  = "1"
      # Two input artifacts: the repo checkout (for k8s/*.yaml) and the build
      # stage's output (for image-uri.txt). PrimarySource below tells CodeBuild
      # which one is $CODEBUILD_SRC_DIR vs $CODEBUILD_SRC_DIR_BuildOutput -
      # buildspec-deploy.yml expects exactly this mapping.
      input_artifacts  = ["SourceOutput", "BuildOutput"]
      output_artifacts = []

      configuration = {
        ProjectName   = aws_codebuild_project.deploy.name
        PrimarySource = "SourceOutput"
      }
    }
  }

  tags = local.common_tags
}
