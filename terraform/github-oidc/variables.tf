variable "region" {
  type    = string
  default = "us-east-2"
}

variable "github_repo" {
  type    = string
  default = "Tenacity-Systems@327612867/webapp-Evans@1364643765"
}

variable "apply_environment" {
  type    = string
  default = "terraform-prod"
}

variable "state_bucket" {
  type    = string
  default = "tenacity-tfstate-357074163503"
}

variable "state_key" {
  type    = string
  default = "aws-secrets/terraform.tfstate"
}

variable "parameter_path" {
  type    = string
  default = "/tenacity/mongo"
}

variable "eso_user_name" {
  type    = string
  default = "eso-tenacity"
}

variable "eso_policy_name" {
  type    = string
  default = "eso-tenacity-read"
}
