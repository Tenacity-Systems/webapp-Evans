terraform {
  required_version = ">= 1.11"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  backend "s3" {}
}

provider "aws" {
  region = var.region
}

data "aws_caller_identity" "current" {}

locals {
  account_id   = data.aws_caller_identity.current.account_id
  state_bucket = "arn:aws:s3:::${var.state_bucket}"
  state_object = "arn:aws:s3:::${var.state_bucket}/${var.state_key}"
  lock_object  = "arn:aws:s3:::${var.state_bucket}/${var.state_key}.tflock"
  params       = "arn:aws:ssm:${var.region}:${local.account_id}:parameter${var.parameter_path}/*"
  eso_user     = "arn:aws:iam::${local.account_id}:user/${var.eso_user_name}"
  eso_policy   = "arn:aws:iam::${local.account_id}:policy/${var.eso_policy_name}"
}

# GitHub as a trusted identity provider in this AWS account
resource "aws_iam_openid_connect_provider" "github" {
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
}
