# Copyright 2026 Nicole Roy
# SPDX-License-Identifier: Apache-2.0

output "instance_id" {
  value = aws_instance.satmux.id
}

output "region" {
  value = var.region
}

output "aws_profile" {
  value = var.aws_profile
}

output "listen_port" {
  value = var.listen_port
}

output "public_ip" {
  description = "Static Elastic IP of the ground VM."
  value       = aws_eip.satmux.public_ip
}

output "psk_hex" {
  value     = random_id.psk.hex
  sensitive = true
}
