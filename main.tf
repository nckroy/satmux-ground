# Copyright 2026 Nicole Roy
# SPDX-License-Identifier: Apache-2.0

locals {
  name           = "satmux-ground"
  psk_param_name = "/satmux/psk"
}

# ---------------------------------------------------------------- network ---
# Use the default VPC: public subnets, an internet gateway, and no NAT cost.

data "aws_vpc" "default" {
  default = true
}

data "aws_ec2_instance_type_offerings" "azs" {
  location_type = "availability-zone"

  filter {
    name   = "instance-type"
    values = [var.instance_type]
  }
}

data "aws_subnets" "default" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.default.id]
  }

  filter {
    name   = "default-for-az"
    values = ["true"]
  }

  filter {
    name   = "availability-zone"
    values = data.aws_ec2_instance_type_offerings.azs.locations
  }
}

resource "aws_security_group" "satmux" {
  name        = local.name
  description = "satmux carrier port only. Shell access is through SSM Session Manager."
  vpc_id      = data.aws_vpc.default.id
}

resource "aws_vpc_security_group_ingress_rule" "satmux" {
  for_each = toset(var.allowed_cidrs)

  security_group_id = aws_security_group.satmux.id
  description       = "satmux carriers"
  ip_protocol       = "tcp"
  from_port         = var.listen_port
  to_port           = var.listen_port
  cidr_ipv4         = each.value
}

# The relay dials arbitrary origins on behalf of the client.
resource "aws_vpc_security_group_egress_rule" "all" {
  security_group_id = aws_security_group.satmux.id
  description       = "relay egress"
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}

# -------------------------------------------------------------------- PSK ---

resource "random_id" "psk" {
  byte_length = 32
}

resource "aws_ssm_parameter" "psk" {
  name        = local.psk_param_name
  description = "satmux pre-shared key (hex)"
  type        = "SecureString"
  value       = random_id.psk.hex
}

# ---------------------------------------------------------------- IAM -------

data "aws_iam_policy_document" "assume_ec2" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "satmux" {
  name               = local.name
  assume_role_policy = data.aws_iam_policy_document.assume_ec2.json
}

# Session Manager shell access, so the VM needs no SSH port or key pair.
resource "aws_iam_role_policy_attachment" "ssm_core" {
  role       = aws_iam_role.satmux.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

data "aws_iam_policy_document" "read_psk" {
  statement {
    actions   = ["ssm:GetParameter"]
    resources = [aws_ssm_parameter.psk.arn]
  }
}

resource "aws_iam_role_policy" "read_psk" {
  name   = "read-satmux-psk"
  role   = aws_iam_role.satmux.id
  policy = data.aws_iam_policy_document.read_psk.json
}

resource "aws_iam_instance_profile" "satmux" {
  name = local.name
  role = aws_iam_role.satmux.name
}

# --------------------------------------------------------------- instance ---

data "aws_ssm_parameter" "al2023_arm64" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-arm64"
}

resource "aws_instance" "satmux" {
  ami                    = data.aws_ssm_parameter.al2023_arm64.value
  instance_type          = var.instance_type
  subnet_id              = data.aws_subnets.default.ids[0]
  vpc_security_group_ids = [aws_security_group.satmux.id]
  iam_instance_profile   = aws_iam_instance_profile.satmux.name

  # The stable address is the Elastic IP below. While the EIP is associated,
  # AWS releases this auto-assigned IP, so it isn't billed. It is kept true
  # only because changing it would force the instance to be replaced.
  associate_public_ip_address = true

  metadata_options {
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  root_block_device {
    volume_type = "gp3"
    volume_size = 8
    encrypted   = true
  }

  user_data = templatefile("${path.module}/templates/user-data.sh.tftpl", {
    region         = var.region
    psk_param_name = aws_ssm_parameter.psk.name
    listen_port    = var.listen_port
    satmux_commit  = var.satmux_commit
    satmux_sha256  = var.satmux_sha256
  })
  user_data_replace_on_change = true

  tags = {
    Name = local.name
  }

  lifecycle {
    # Don't replace the VM whenever Amazon publishes a new AL2023 AMI. Taint it
    # (or change satmux_commit) to rebuild.
    ignore_changes = [ami]
  }

  depends_on = [aws_iam_role_policy.read_psk]
}

# Static IPv4. It is billed at the public-IPv4 rate (~$3.65/month) whether the
# instance is running or stopped. prevent_destroy keeps a stray `tofu destroy`
# from giving the address back to AWS. Remove it deliberately if you want that.
resource "aws_eip" "satmux" {
  domain = "vpc"

  tags = {
    Name = local.name
  }

  lifecycle {
    prevent_destroy = true
  }
}

resource "aws_eip_association" "satmux" {
  allocation_id = aws_eip.satmux.id
  instance_id   = aws_instance.satmux.id
}
