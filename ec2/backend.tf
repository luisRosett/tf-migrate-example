###############################################################################
# Estado remoto en S3 (situación "antes" de la migración).
#
# Sustituye REPLACE_ME por la salida `bucket_name` de `s3-backend/` y haz
# commit de este fichero ANTES de ejecutar `tf-migrate prepare`.
#
# `tf-migrate execute` reemplazará este bloque `backend "s3"` por un bloque
# `cloud` apuntando al workspace de HCP Terraform (en la rama hcp-migrate-main).
###############################################################################

terraform {
  cloud {
    organization = "luisroset-org"
    hostname     = "app.terraform.io"
    workspaces {
      project = "ec2"
      name    = "ec2_default"
    }
  }
}
