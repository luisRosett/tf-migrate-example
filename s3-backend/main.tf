###############################################################################
# Bootstrap: bucket S3 que guarda el estado remoto del ejemplo `ec2/`.
#
# Este directorio usa estado LOCAL a propósito (el bucket no puede guardar su
# propio estado) y se excluye de la migración con `tf-migrate prepare
# -skip-dir="s3-backend"`.
###############################################################################

terraform {
  required_version = ">= 1.10.0"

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
}

provider "aws" {
  region = var.aws_region
}

# Sufijo aleatorio: los nombres de bucket S3 son globales.
resource "random_pet" "suffix" {
  length = 2
}

resource "aws_s3_bucket" "state" {
  bucket = "${var.bucket_prefix}-${random_pet.suffix.id}"

  # Permite `terraform destroy` aunque queden versiones del estado dentro.
  force_destroy = true

  tags = {
    Name    = "${var.bucket_prefix}-${random_pet.suffix.id}"
    Purpose = "terraform-state"
  }
}

# El versionado permite recuperar versiones anteriores del estado.
resource "aws_s3_bucket_versioning" "state" {
  bucket = aws_s3_bucket.state.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "state" {
  bucket = aws_s3_bucket.state.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "state" {
  bucket = aws_s3_bucket.state.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}
