variable "aws_region" {
  description = "Región AWS donde se crea el bucket de estado."
  type        = string
  default     = "eu-west-1"
}

variable "bucket_prefix" {
  description = "Prefijo del nombre del bucket. Se le añade un sufijo aleatorio."
  type        = string
  default     = "tf-migrate-example-state"
}
