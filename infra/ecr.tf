# One ECR repo for the app image. IMMUTABLE tags on purpose - once
# <repo>:<commit-sha> is pushed it can never be silently overwritten, so an
# incident six months from now can always be traced back to the exact commit
# that's actually running. (This is also why buildspec-build.yml doesn't push
# a ":latest" tag - that would be mutable by definition and defeat the point.)

resource "aws_ecr_repository" "app" {
  name                 = var.app_name
  image_tag_mutability = "IMMUTABLE"
  # Without this, `terraform destroy` fails outright the moment this repo has
  # ever had an image pushed to it (which it will, after one pipeline run) -
  # force_delete deletes any remaining images along with the repo instead of
  # erroring out and leaving you to empty it by hand first.
  force_delete = true

  image_scanning_configuration {
    scan_on_push = true
  }

  tags = local.common_tags
}

resource "aws_ecr_lifecycle_policy" "app" {
  repository = aws_ecr_repository.app.name

  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "Keep the last 20 images, expire the rest (untagged or not)"
      selection = {
        tagStatus   = "any"
        countType   = "imageCountMoreThan"
        countNumber = 20
      }
      action = { type = "expire" }
    }]
  })
}
