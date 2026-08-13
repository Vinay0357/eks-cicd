# Sample App → EKS, with full CI/CD

A minimal Python (Flask) app deployed to Amazon EKS behind an ALB, with a
GitHub → CodePipeline → CodeBuild → ECR → EKS pipeline, and every piece of
infrastructure as Terraform.

**Nothing in this repo has been applied/deployed.** All files are here for you
to review and run yourself — see [Deploying it](#deploying-it) below.

## A correction, upfront: no CodeDeploy

**AWS CodeDeploy does not support EKS as a deployment target** — it only
supports EC2/on-premises, AWS Lambda, and Amazon ECS. There's no "CodeDeploy
application type" for Kubernetes. So this project does **not** use CodeDeploy,
even though it was in the original ask.

What it uses instead — and what AWS's own reference architectures use for this
exact scenario — is **two CodeBuild projects**: one builds and pushes the
image, the other runs `kubectl` against the cluster. The second CodeBuild
project *is* the deploy step. This is a real, standard, documented pattern,
not a workaround.

## Architecture

```
GitHub repo (you push)
   │  (CodeStar Connection)
   ▼
CodePipeline
   │
   ├─ Source stage ──────────────────────────────────────────────┐
   │                                                              │
   ├─ Build stage (CodeBuild)                                    │
   │    • pytest app/tests/                                      │
   │    • docker build (app/Dockerfile)                          │
   │    • docker push → ECR, tagged with the commit SHA          │
   │    • writes image-uri.txt as an output artifact             │
   │                                                              │
   └─ Deploy stage (CodeBuild)  ◄── reads SourceOutput + BuildOutput
        • aws eks update-kubeconfig
        • kubectl apply k8s/deployment.yaml (image swapped in)
        • kubectl apply k8s/service.yaml, k8s/ingress.yaml
        • kubectl rollout status (fails the stage if the rollout fails)

                              ▼
                    EKS cluster (private subnets)
                    AWS Load Balancer Controller
                    watches the Ingress, provisions/updates
                              ▼
                    Application Load Balancer (public subnets)
                              ▼
                            You, in a browser
```

Terraform owns: VPC, EKS cluster + node group, ECR repo, the ALB controller
(IAM + install), the app's namespace/ServiceAccount, and the entire
CodePipeline/CodeBuild/IAM/S3 CI/CD stack.

The CI/CD pipeline owns: building the image and rolling out
Deployment/Service/Ingress changes inside that one namespace. It cannot touch
anything else in the cluster or account — see [IAM scoping](#iam-scoping-what-each-role-can-and-cant-do) below.

## Repo layout

```
eks-app-cicd/
├── app/
│   ├── app.py                  Flask app: /, /health, /version
│   ├── requirements.txt
│   ├── requirements-dev.txt
│   ├── Dockerfile              multi-stage, non-root, HEALTHCHECK
│   └── tests/test_app.py
├── k8s/
│   ├── deployment.yaml         image swapped in by the CI/CD deploy stage
│   ├── service.yaml
│   └── ingress.yaml            ALB annotations, auto-discovers subnets by tag
├── buildspec/
│   ├── buildspec-build.yml     test → build → push (CodeBuild project #1)
│   └── buildspec-deploy.yml    kubectl apply → rollout status (CodeBuild project #2)
└── infra/                      Terraform - one resource group per file
    ├── versions.tf             provider version pins
    ├── providers.tf            aws + kubernetes provider config
    ├── backend.tf              local state by default; S3 backend commented out
    ├── variables.tf            every input, documented, with sensible defaults
    ├── terraform.tfvars        your values (gitignored — see Deploying it below)
    ├── data.tf
    ├── vpc.tf                  VPC, public/private subnets, IGW, NAT
    ├── eks.tf                  cluster, IAM role, OIDC provider, log group
    ├── eks-node-group.tf       managed node group + node IAM role
    ├── k8s-app-namespace.tf    Namespace + ServiceAccount (Terraform-owned)
    ├── ecr.tf                  ECR repo (immutable tags) + lifecycle policy
    ├── alb-controller.tf       IRSA role/policy + kubectl-based install (no Helm)
    ├── policies/
    │   └── alb-controller-iam-policy.json   AWS's official policy for this controller
    ├── s3-artifacts.tf         pipeline artifact bucket
    ├── codestar-connection.tf  GitHub link (needs one manual auth step - see below)
    ├── iam-codebuild.tf        two CodeBuild roles (build vs deploy, least privilege)
    ├── iam-codepipeline.tf     CodePipeline's own role
    ├── iam-eks-access.tf       EKS access entry, scoped to one namespace
    ├── codebuild.tf            the two CodeBuild projects
    ├── codepipeline.tf         the pipeline itself
    └── outputs.tf              everything worth referencing after apply
```

## Prerequisites

- Terraform >= 1.6, AWS CLI v2, `kubectl`, `docker` — all installed locally (this was built and validated with Terraform 1.12, kubectl 1.32, Docker 28).
- An AWS account with permission to create VPCs, EKS clusters, IAM roles, CodePipeline/CodeBuild, ECR, S3.
- Your code pushed to a GitHub repo (this repo's own `app/`, `k8s/`, `buildspec/` folders — push the whole thing, or restructure to taste, just keep the relative paths the buildspecs and Terraform expect).
- `aws configure` run, with credentials that have the permissions above.

## Deploying it

```bash
cd infra
# edit terraform.tfvars: at minimum set github_owner and github_repo

terraform init
terraform plan     # review what it's about to create
terraform apply    # takes ~15-20 minutes, mostly waiting on the EKS control plane
```

After `terraform apply` finishes:

1. **Authorize the GitHub connection (one-time, manual — Terraform cannot do this part):**
   AWS Console → Developer Tools → Settings → Connections → find the connection named in `terraform output codestar_connection_arn` → "Update pending connection" → authorize AWS Connector for GitHub → pick your repo. Status flips from `PENDING` to `AVAILABLE`.

2. **Push to your `github_branch`** (default `main`). CodePipeline detects the change and runs automatically (or trigger it manually from the console the first time).

3. **Watch it run:** `terraform output codepipeline_console_url`, or:
   ```bash
   aws codepipeline get-pipeline-state --name "$(terraform output -raw codepipeline_name)"
   ```

4. **Once the Deploy stage succeeds, get the app's URL** (the ALB doesn't exist until the first successful deploy creates the Ingress):
   ```bash
   terraform output -raw configure_kubectl_command | bash   # one-time kubectl setup
   kubectl get ingress sample-app -n sample-app -o jsonpath='{.status.loadBalancer.ingress[0].hostname}'
   ```
   DNS propagation for a fresh ALB can take a few minutes. Once it resolves, open `http://<that-hostname>/` — you should see the app, with the exact commit SHA it was built from.

## IAM scoping — what each role can and can't do

| Role | Can | Cannot |
|---|---|---|
| `codebuild-build` | Push images to *this one* ECR repo, write to the artifact bucket, write its own logs | Touch EKS, IAM, or any other AWS resource |
| `codebuild-deploy` | `kubectl` inside the `sample-app` namespace only (via a namespace-scoped EKS access entry), `eks:DescribeCluster`, read the artifact bucket | Touch any other namespace, cluster-scoped resources, RBAC itself, or ECR |
| `codepipeline` | Start the two CodeBuild projects, use the GitHub connection, read/write the artifact bucket | Everything else |
| `alb-controller` (IRSA) | Exactly the actions in `alb-controller-iam-policy.json` (AWS's own published policy) — manage ALBs/target groups/security groups it created | Anything outside what that policy grants |

None of these get anything close to account-admin, and the two most
interesting ones (deploy role, ALB controller) are scoped down to a single
namespace / a single published least-privilege policy respectively.

## Cost note

Running this costs real money the whole time it exists, roughly:
- EKS control plane: ~$0.10/hour (~$73/month) — flat, regardless of usage
- 2× `t3.medium` nodes: ~$0.08/hour combined (~$60/month)
- 1 NAT Gateway: ~$0.045/hour + data processing (~$33/month, before data charges)
- ALB: ~$0.025/hour + LCU charges (~$18/month baseline)
- CodeBuild/CodePipeline/ECR/S3: usually cents/month at this scale

Roughly **$150-200/month** if left running continuously. `single_nat_gateway = false` and a second AZ's worth of NAT roughly adds another $33/month. Run `terraform destroy` when you're done experimenting (see below).

## Tearing it down

```bash
cd infra
terraform destroy
```

Note the dependency order: Terraform will try to delete the EKS node group,
cluster, and VPC — but the **ALB itself** was created by the AWS Load Balancer
Controller (via `kubectl`, not Terraform), so it exists outside Terraform's
state. **Delete the Ingress first** (`kubectl delete ingress sample-app -n
sample-app`) and give the controller a minute to actually delete the ALB in
AWS, *then* run `terraform destroy` — otherwise you can be left with an
orphaned ALB that nothing manages anymore (or `terraform destroy` can hang
waiting on ENIs the ALB is still using inside the VPC it's trying to delete).

## Extending this

- **HTTPS**: get an ACM certificate, uncomment the 3 lines at the bottom of `k8s/ingress.yaml`'s annotations, fill in the certificate ARN.
- **A second environment**: copy `terraform.tfvars`, change `environment`, point it at a separate Terraform workspace or a separate S3 backend key — every resource name is derived from `${project_name}-${environment}`, so nothing collides.
- **The app needs to call an AWS API**: add an IAM role for it (same IRSA pattern as `alb-controller.tf`), annotate `k8s/deployment.yaml`'s ServiceAccount (or add the annotation directly to the Terraform-managed one in `k8s-app-namespace.tf`) with the new role's ARN.
- **A private EKS endpoint** (`eks_endpoint_public_access = false`): CodeBuild then needs `vpc_config` added to both projects in `codebuild.tf` (a subnet + security group inside the same VPC) to reach the cluster at all — not included by default since it adds a NAT/security-group dependency most people don't need on day one.
