terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

provider "aws" {
  region  = var.aws_region
  profile = var.aws_profile
}

# ─── Security Group ─────────────────────────────────────────────────────────

locals {
  # SSH mode: open ssh_port from allowed_ip + each additional_ips entry
  ssh_rules = var.mode == "ssh" ? merge(
    { "ssh-${var.ssh_port}-${var.allowed_ip}" = { port = var.ssh_port, cidr = var.allowed_ip, desc = "SSH from primary IP" } },
    { for ip in var.additional_ips :
      "ssh-${var.ssh_port}-${ip}" => { port = var.ssh_port, cidr = ip, desc = "SSH from ${ip}" }
    }
  ) : {}

  # TCP mode: port 22 from allowed_ip only + tcp_port from allowed_ip + each additional_ips entry
  tcp_rules = var.mode == "tcp" ? merge(
    { "mgmt-22-${var.allowed_ip}" = { port = 22, cidr = var.allowed_ip, desc = "SSH management from primary IP" } },
    { "tcp-${var.tcp_port}-${var.allowed_ip}" = { port = var.tcp_port, cidr = var.allowed_ip, desc = "TCP ${var.tcp_port} from primary IP" } },
    { for ip in var.additional_ips :
      "tcp-${var.tcp_port}-${ip}" => { port = var.tcp_port, cidr = ip, desc = "TCP ${var.tcp_port} from ${ip}" }
    }
  ) : {}

  ingress_rules = merge(local.ssh_rules, local.tcp_rules)
}

resource "aws_security_group" "instance_sg" {
  name        = "${var.instance_name}-sg"
  description = "Security group for ${var.instance_name}"

  # All outbound traffic
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "${var.instance_name}-sg"
  }
}

resource "aws_security_group_rule" "ingress" {
  for_each = local.ingress_rules

  type              = "ingress"
  from_port         = each.value.port
  to_port           = each.value.port
  protocol          = "tcp"
  cidr_blocks       = [each.value.cidr]
  security_group_id = aws_security_group.instance_sg.id
  description       = each.value.desc
}

# ─── EC2 Instance ────────────────────────────────────────────────────────────

resource "aws_instance" "ubuntu_server" {
  ami                         = var.ami_id
  instance_type               = "t2.micro" # 1 GB RAM
  associate_public_ip_address = true
  vpc_security_group_ids      = [aws_security_group.instance_sg.id]
  key_name                    = var.key_pair_name

  user_data = templatefile("${path.module}/user_data.sh.tftpl", {
    ssh_password = var.ssh_password
    ssh_port     = var.ssh_port
    mode         = var.mode
  })

  user_data_replace_on_change = true

  tags = {
    Name = var.instance_name
  }
}
