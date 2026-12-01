# Copyright 2026 Nicole Roy
# SPDX-License-Identifier: Apache-2.0

terraform {
  required_version = "~> 1.12.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }

  # Local state on purpose: single operator, one small VM. The state holds the
  # satmux PSK, so it is gitignored. Do not commit it.
}

provider "aws" {
  region  = var.region
  profile = var.aws_profile

  # Guard rail: refuse to touch any account except var.aws_account_id.
  allowed_account_ids = [var.aws_account_id]

  default_tags {
    tags = {
      Project   = "satmux-ground"
      ManagedBy = "opentofu"
    }
  }
}
