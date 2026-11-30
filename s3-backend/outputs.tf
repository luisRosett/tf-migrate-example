output "bucket_name" {
  description = "Nombre del bucket. Cópialo en ec2/backend.tf."
  value       = aws_s3_bucket.state.bucket
}

output "bucket_region" {
  description = "Región del bucket. Cópiala en ec2/backend.tf."
  value       = var.aws_region
}
