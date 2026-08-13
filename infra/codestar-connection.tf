# The GitHub link CodePipeline's Source stage uses. Terraform can create this
# resource, but CANNOT finish authorizing it - AWS requires a human to click
# through the GitHub OAuth consent screen in the console exactly once. Until
# that happens, the connection sits in "PENDING" status and the pipeline's
# Source stage will fail.
#
# After `terraform apply`:
#   1. Go to CodePipeline console -> Settings -> Connections
#   2. Find "<name_prefix>-github", click "Update pending connection"
#   3. Authorize AWS Connector for GitHub, pick this specific repo
#   4. Status flips to "Available" - the pipeline can now pull from it
#
# This is a one-time step per connection, not per pipeline run.

resource "aws_codestarconnections_connection" "github" {
  name          = "${local.name_prefix}-github"
  provider_type = "GitHub"

  tags = local.common_tags
}
