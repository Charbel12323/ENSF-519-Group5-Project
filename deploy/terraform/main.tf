# The Boardly server: one EC2 instance running k3s.
# Use ./run.sh on the Ansible server instead of running terraform directly.

terraform {
  required_version = ">= 1.6"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project   = "boardly"
      ManagedBy = "terraform"
    }
  }
}

# Same VPC as the Ansible server.
data "aws_vpc" "default" {
  default = true
}

resource "aws_security_group" "k8s" {
  name        = "boardly-k8s"
  description = "Boardly Kubernetes server"
  vpc_id      = data.aws_vpc.default.id

  ingress {
    description = "SSH from the Ansible server only"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = [var.ansible_cidr]
  }

  ingress {
    description = "The app, on the frontend NodePort"
    from_port   = var.node_port
    to_port     = var.node_port
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    description = "Everything out: packages, k3s and the Docker Hub images"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_key_pair" "ansible" {
  key_name   = "boardly-ansible"
  public_key = file(pathexpand(var.public_key_path))
}

resource "aws_instance" "k8s" {
  ami                    = var.ami_id
  instance_type          = var.instance_type
  key_name               = aws_key_pair.ansible.key_name
  vpc_security_group_ids = [aws_security_group.k8s.id]

  root_block_device {
    volume_type = "gp3"
    volume_size = 20
  }

  # Require IMDSv2 tokens for the metadata service.
  metadata_options {
    http_tokens = "required"
  }

  tags = {
    Name = "boardly-k8s"
    # Last deployed commit.
    Release = var.release
  }

  lifecycle {
    # A new image would replace the server and wipe the database.
    ignore_changes = [ami]
  }
}

# Fixed public IP so the URL survives restarts.
resource "aws_eip" "k8s" {
  domain   = "vpc"
  instance = aws_instance.k8s.id

  tags = {
    Name = "boardly-k8s"
  }
}
