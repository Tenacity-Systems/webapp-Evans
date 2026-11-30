# ================= TRUST: who can assume each role =================

data "aws_iam_policy_document" "plan_trust" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = ["repo:${var.github_repo}:pull_request"]
    }
  }
}

data "aws_iam_policy_document" "apply_trust" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = ["repo:${var.github_repo}:environment:${var.apply_environment}"]
    }
  }
}

# ================= PERMISSIONS: what each role can do =================

# Read access: state, the Mongo parameters, the ESO user + policy.
# Used as-is by the plan role. Note: plan needs kms:Decrypt (via the
# AWS-managed aws/ssm key policy) because the AWS provider refreshes
# SecureString parameters with decryption. Accepted risk: only PRs
# from this exact repo (pinned by owner/repo ID) can assume the role.
data "aws_iam_policy_document" "read" {
  statement {
    sid       = "StateList"
    actions   = ["s3:ListBucket"]
    resources = [local.state_bucket]
  }
  statement {
    sid       = "StateRead"
    actions   = ["s3:GetObject"]
    resources = [local.state_object]
  }
  statement {
    sid       = "StateLock"
    actions   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
    resources = [local.lock_object]
  }
  statement {
    sid       = "SsmDescribe"
    actions   = ["ssm:DescribeParameters"]
    resources = ["*"]
  }
  statement {
    sid       = "SsmRead"
    actions   = ["ssm:GetParameter", "ssm:GetParameters", "ssm:ListTagsForResource"]
    resources = [local.params]
  }
  statement {
    sid       = "IamRead"
    actions   = ["iam:Get*", "iam:List*"]
    resources = [local.eso_user, local.eso_policy]
  }
}

# Apply = read + write, only on the things aws-secrets manages
data "aws_iam_policy_document" "apply" {
  source_policy_documents = [data.aws_iam_policy_document.read.json]

  statement {
    sid       = "StateWrite"
    actions   = ["s3:PutObject"]
    resources = [local.state_object]
  }
  statement {
    sid = "SsmWrite"
    actions = [
      "ssm:PutParameter", "ssm:DeleteParameter",
      "ssm:AddTagsToResource", "ssm:RemoveTagsFromResource",
    ]
    resources = [local.params]
  }
  statement {
    sid = "IamManageEso"
    actions = [
      "iam:CreateUser", "iam:DeleteUser", "iam:TagUser", "iam:UntagUser",
      "iam:CreatePolicy", "iam:DeletePolicy", "iam:CreatePolicyVersion",
      "iam:DeletePolicyVersion", "iam:TagPolicy", "iam:UntagPolicy",
    ]
    resources = [local.eso_user, local.eso_policy]
  }
  statement {
    sid       = "AttachOnlyEsoPolicy"
    actions   = ["iam:AttachUserPolicy", "iam:DetachUserPolicy"]
    resources = [local.eso_user]
    condition {
      test     = "ArnEquals"
      variable = "iam:PolicyARN"
      values   = [local.eso_policy]
    }
  }
}

# ================= ROLES =================

resource "aws_iam_role" "tf_plan" {
  name                 = "github-tenacity-tf-plan"
  assume_role_policy   = data.aws_iam_policy_document.plan_trust.json
  max_session_duration = 3600
}

resource "aws_iam_role_policy" "tf_plan" {
  name   = "tf-plan"
  role   = aws_iam_role.tf_plan.id
  policy = data.aws_iam_policy_document.read.json
}

resource "aws_iam_role" "tf_apply" {
  name                 = "github-tenacity-tf-apply"
  assume_role_policy   = data.aws_iam_policy_document.apply_trust.json
  max_session_duration = 3600
}

resource "aws_iam_role_policy" "tf_apply" {
  name   = "tf-apply"
  role   = aws_iam_role.tf_apply.id
  policy = data.aws_iam_policy_document.apply.json
}
