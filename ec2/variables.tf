variable "aws_region" {
  description = "Región AWS donde se crea la instancia."
  type        = string
  default     = "eu-west-1"
}

variable "instance_type" {
  description = "Tipo de instancia. t3.micro mantiene el coste del ejemplo bajo."
  type        = string
  default     = "t3.micro"
}

variable "instance_name" {
  description = "Tag Name de la instancia."
  type        = string
  default     = "tf-migrate-example"
}

variable "owner" {
  description = "Tag Owner, útil si varias personas usan la misma cuenta."
  type        = string
  default     = "platform-team"
}
