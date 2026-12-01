# Copyright 2026 Nicole Roy
# SPDX-License-Identifier: Apache-2.0

variable "aws_account_id" {
  description = "The only AWS account this config may touch. The provider refuses to run against any other account. Set it in personal.auto.tfvars (gitignored)."
  type        = string

  validation {
    condition     = can(regex("^[0-9]{12}$", var.aws_account_id))
    error_message = "aws_account_id must be a 12-digit AWS account ID."
  }
}

variable "aws_profile" {
  description = "AWS CLI profile with credentials for aws_account_id. null uses the default credential chain."
  type        = string
  default     = null
}

variable "region" {
  description = <<-EOT
    Region for the ground VM. Put it close to where your flight's satellite
    traffic reaches fiber (run `curl ipinfo.io` on the raw cabin Wi-Fi):
    US flights -> us-east-1/us-east-2/us-west-2, Inmarsat GX via SITA
    (Amsterdam) -> eu-west-1/eu-central-1, APAC -> ap-southeast-1/ap-northeast-1.
  EOT
  type        = string
  default     = "us-east-2"
}

variable "instance_type" {
  description = "Graviton (arm64) instance type. t4g.micro (1 GiB) is about $6/month on-demand. t4g.nano (512 MiB) is too tight for satmux under load."
  type        = string
  default     = "t4g.micro"
}

variable "listen_port" {
  description = "TCP port satmux listens on. It must not be 443, because the cabin proxy intercepts 443."
  type        = number
  default     = 8444
}

variable "allowed_cidrs" {
  description = <<-EOT
    IPv4 CIDRs allowed to reach the satmux port. Cabin egress IPs change from
    flight to flight, so the default is open. Carriers authenticate with an
    HMAC over the PSK, and a connection that fails that check is dropped.
  EOT
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

variable "satmux_commit" {
  description = "Th0rgal/satmux commit to deploy. Pinned, and verified against satmux_sha256."
  type        = string
  default     = "2922ebb835d0eb939ddbdfa3b5e7e0f247a0dc0c"
}

variable "satmux_sha256" {
  description = "SHA-256 of satmux.py at satmux_commit."
  type        = string
  default     = "98f5e4f439883b806c211acacca63abf8eb1c1748f4179098ad087e8ff404d04"
}
