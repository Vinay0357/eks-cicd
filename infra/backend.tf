# Local state by default (state file sits in infra/terraform.tfstate, gitignored)
# so this project works out of the box with zero extra setup.
#
# For anything beyond a solo experiment, switch to a remote backend so state
# isn't only on one laptop and isn't lost/overwritten by two people applying at
# once. You have to create the S3 bucket + DynamoDB table FIRST (outside this
# same Terraform run - classic chicken-and-egg problem with backends), e.g.:
#
#   aws s3api create-bucket --bucket <your-unique-bucket-name> --region us-east-1
#   aws s3api put-bucket-versioning --bucket <your-unique-bucket-name> --versioning-configuration Status=Enabled
#   aws dynamodb create-table --table-name terraform-locks \
#       --attribute-definitions AttributeName=LockID,AttributeType=S \
#       --key-schema AttributeName=LockID,KeyType=HASH \
#       --billing-mode PAY_PER_REQUEST
#
# then uncomment this block, fill in your bucket name, and run `terraform init`
# again (it'll offer to migrate your existing local state into S3 for you):
#
# terraform {
#   backend "s3" {
#     bucket         = "<your-unique-bucket-name>"
#     key            = "eks-app-cicd/terraform.tfstate"
#     region         = "us-east-1"
#     dynamodb_table = "terraform-locks"
#     encrypt        = true
#   }
# }
