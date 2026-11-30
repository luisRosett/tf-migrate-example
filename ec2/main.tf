###############################################################################
# Ejemplo sencillo: una instancia EC2 gestionada con estado remoto en S3.
#
# La instancia se crea primero con el backend S3 y después se migra su estado
# a HCP Terraform con `tf-migrate`, sin destruir ni recrear nada.
###############################################################################

provider "aws" {
  region = var.aws_region
}

# Última AMI de Amazon Linux 2023, para no fijar un ID de AMI por región.
data "aws_ami" "al2023" {
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "name"
    values = ["al2023-ami-2023.*-x86_64"]
  }
}

resource "aws_instance" "demo" {
  ami           = data.aws_ami.al2023.id
  instance_type = var.instance_type

  tags = {
    Name        = var.instance_name
    Environment = "demo"
    ManagedBy   = "terraform-s3-backend"
    Owner       = var.owner
  }

  lifecycle {
    # Si Amazon publica una AMI nueva, no queremos que el primer plan tras la
    # migración proponga reemplazar la instancia.
    ignore_changes = [ami]
  }
}
