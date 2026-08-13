# One ECR repo for the app image. IMMUTABLE tags on purpose - once
# <repo>:<commit-sha> is pushed it can never be silently overwritten, so an
# incident six months from now can always be traced back to the exact commit
# that's actually running. (This is also why buildspec-build.yml doesn't push
# a ":latest" tag - that would be mutable by definition and defeat the point.)

resource "aws_ecr_repository" "app" {
  name                 = var.app_name
  image_tag_mutability = "IMMUTABLE"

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
