# AWS Load Balancer Controller: watches Ingress objects and provisions the
# real ALB. Installed WITHOUT Helm, per project requirements - instead:
#
#   1. Terraform creates the IRSA IAM role (this file, using the OIDC provider
#      from eks.tf) with the exact IAM policy AWS publishes for this controller
#      (infra/policies/alb-controller-iam-policy.json).
#   2. A null_resource shells out to `kubectl apply` against AWS's own
#      published release manifest (not hand-reconstructed - that manifest is
#      large and easy to get subtly wrong by hand), then annotates the
#      ServiceAccount it creates with our IAM role and restarts it so the
#      pods pick up the projected IRSA token.
#
# Requires `aws` and `kubectl` CLI on whatever machine runs `terraform apply`
# (see README prerequisites) - this is a one-time platform-setup step, not
# something the app's CI/CD pipeline runs.

locals {
  # Bump these together when you want a newer controller version - the asset
  # filename AWS publishes follows this exact "v2_x_y_full.yaml" pattern.
  alb_controller_version   = "v2.9.0"
  alb_controller_manifest  = "v2_9_0_full.yaml"
  alb_controller_sa_name   = "aws-load-balancer-controller"
  alb_controller_namespace = "kube-system"

  # On Windows, plain "bash" can resolve to C:\Windows\System32\bash.exe -
  # the WSL launcher stub, not a real shell - which fails outright if no WSL
  # distro is installed, regardless of IAM/kubectl/cluster state. If Git for
  # Windows is installed at its default path, use its bash.exe explicitly;
  # otherwise fall back to plain "bash" (correct as-is on macOS/Linux, or on
  # Windows with Git installed somewhere else - see README prerequisites).
  git_bash_path    = "C:/Program Files/Git/bin/bash.exe"
  local_exec_shell = fileexists(local.git_bash_path) ? [local.git_bash_path, "-c"] : ["bash", "-c"]
}

data "aws_iam_policy_document" "alb_controller_assume_role" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.eks.arn]
    }

    condition {
      test     = "StringEquals"
      variable = "${replace(aws_iam_openid_connect_provider.eks.url, "https://", "")}:sub"
      values   = ["system:serviceaccount:${local.alb_controller_namespace}:${local.alb_controller_sa_name}"]
    }

    condition {
      test     = "StringEquals"
      variable = "${replace(aws_iam_openid_connect_provider.eks.url, "https://", "")}:aud"
      values   = ["sts.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "alb_controller" {
  name               = "${local.name_prefix}-alb-controller"
  assume_role_policy = data.aws_iam_policy_document.alb_controller_assume_role.json

  tags = local.common_tags
}

resource "aws_iam_policy" "alb_controller" {
  name   = "${local.name_prefix}-alb-controller-policy"
  policy = file("${path.module}/policies/alb-controller-iam-policy.json")
}

resource "aws_iam_role_policy_attachment" "alb_controller" {
  role       = aws_iam_role.alb_controller.name
  policy_arn = aws_iam_policy.alb_controller.arn
}

resource "null_resource" "alb_controller_install" {
  triggers = {
    cluster_name       = aws_eks_cluster.this.name
    controller_version = local.alb_controller_version
    role_arn           = aws_iam_role.alb_controller.arn
  }

  provisioner "local-exec" {
    interpreter = local.local_exec_shell
    command     = <<-EOT
      set -euo pipefail

      echo "Configuring kubectl for cluster ${aws_eks_cluster.this.name}..."
      aws eks update-kubeconfig --name "${aws_eks_cluster.this.name}" --region "${var.aws_region}"

      MANIFEST_URL="https://github.com/kubernetes-sigs/aws-load-balancer-controller/releases/download/${local.alb_controller_version}/${local.alb_controller_manifest}"
      TMP_FILE="$(mktemp)"

      echo "Downloading $MANIFEST_URL ..."
      curl -sL "$MANIFEST_URL" -o "$TMP_FILE"

      echo "Patching cluster name into the manifest..."
      sed -i.bak "s/your-cluster-name/${aws_eks_cluster.this.name}/g" "$TMP_FILE"

      echo "Applying the controller manifest (CRDs, RBAC, Deployment, webhook)..."
      kubectl apply -f "$TMP_FILE"

      echo "Waiting for the CRDs to register..."
      kubectl wait --for=condition=Established --timeout=60s \
        crd/ingressclassparams.elbv2.k8s.aws crd/targetgroupbindings.elbv2.k8s.aws

      echo "Annotating the controller's ServiceAccount with our IRSA role..."
      kubectl annotate serviceaccount "${local.alb_controller_sa_name}" \
        -n "${local.alb_controller_namespace}" \
        "eks.amazonaws.com/role-arn=${aws_iam_role.alb_controller.arn}" --overwrite

      echo "Restarting the controller so pods pick up the projected IRSA token..."
      kubectl rollout restart deployment "${local.alb_controller_sa_name}" -n "${local.alb_controller_namespace}"
      kubectl rollout status deployment "${local.alb_controller_sa_name}" -n "${local.alb_controller_namespace}" --timeout=180s

      rm -f "$TMP_FILE" "$TMP_FILE.bak"
      echo "AWS Load Balancer Controller installed."
    EOT
  }

  depends_on = [
    aws_eks_node_group.default,
    aws_iam_role_policy_attachment.alb_controller,
  ]
}
