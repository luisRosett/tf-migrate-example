output "instance_id" {
  description = "ID de la instancia. Debe ser IDÉNTICO antes y después de la migración."
  value       = aws_instance.demo.id
}

output "instance_private_ip" {
  description = "IP privada de la instancia."
  value       = aws_instance.demo.private_ip
}
