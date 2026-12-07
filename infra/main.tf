terraform {
  required_version = ">= 1.6.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

variable "endpoint" {
  description = "AWS Emulator endpoint (127.0.0.1, not localhost: the emulator needs path-style S3 requests)"
  type        = string
  default     = "https://127.0.0.1:9297"
}

variable "bucket_name" {
  type    = string
  default = "rag-backups"
}

variable "retention_days" {
  description = "Objects under backups/ expire after this many days"
  type        = number
  default     = 30
}

# Credentials come from the file named by AWS_SHARED_CREDENTIALS_FILE and the certificate from
# AWS_CA_BUNDLE: run `eval "$(scripts/emulator.sh env)"` first. No key appears in this repository.
provider "aws" {
  region                      = "us-east-1"
  skip_credentials_validation = true
  skip_requesting_account_id  = true
  skip_metadata_api_check     = true
  s3_use_path_style           = true

  endpoints {
    s3 = var.endpoint
  }
}

resource "aws_s3_bucket" "backups" {
  bucket = var.bucket_name
  tags = {
    project = "rag-django-docs"
  }
}

resource "aws_s3_bucket_versioning" "backups" {
  bucket = aws_s3_bucket.backups.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "backups" {
  bucket = aws_s3_bucket.backups.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "backups" {
  bucket                  = aws_s3_bucket.backups.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_lifecycle_configuration" "backups" {
  bucket = aws_s3_bucket.backups.id
  rule {
    id     = "expire-old-backups"
    status = "Enabled"
    filter {
      prefix = "backups/"
    }
    expiration {
      days = var.retention_days
    }
  }
  depends_on = [aws_s3_bucket_versioning.backups]
}

output "bucket" {
  value = aws_s3_bucket.backups.id
}
