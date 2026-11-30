# Migrar el estado de Terraform de S3 a HCP Terraform con `tf-migrate`

Este repositorio es un ejemplo mínimo: **una instancia EC2** cuyo estado de Terraform se guarda en un **bucket S3**. El tutorial explica cómo mover ese estado a un **workspace de HCP Terraform** usando la herramienta [`tf-migrate`](https://developer.hashicorp.com/terraform/migrate), **sin destruir ni recrear la instancia**.

Basado en el tutorial oficial de HashiCorp: [Migrate to HCP Terraform in bulk](https://developer.hashicorp.com/terraform/tutorials/cloud/bulk-migrate-hcp).

```
ANTES                                        DESPUÉS
─────                                        ───────
ec2/  ──backend "s3"──►  s3://<bucket>/...   ec2/  ──cloud {}──►  HCP Terraform
                                                                  └─ proyecto / workspace
aws_instance.demo  (i-0abc...)               aws_instance.demo  (i-0abc...)  ← mismo ID
```

## Estructura del repositorio

| Ruta | Qué contiene |
|---|---|
| `s3-backend/` | *Bootstrap*: crea el bucket S3 (versionado, cifrado, sin acceso público) que guardará el estado. Usa estado **local** y **no se migra**. |
| `ec2/backend.tf` | Bloque `backend "s3"`. Es el único fichero que `tf-migrate` modificará. |
| `ec2/versions.tf` | Versiones de Terraform y del provider AWS. |
| `ec2/main.tf` | Provider, AMI de Amazon Linux 2023 y la instancia `aws_instance.demo`. |
| `ec2/variables.tf` | Región, tipo de instancia y tags. |
| `ec2/outputs.tf` | `instance_id` — la prueba de que la instancia no cambia. |

---

## 1. Requisitos previos

### 1.1 Cuentas y permisos

| Requisito | Cómo comprobarlo |
|---|---|
| Cuenta de **HCP Terraform** y una **organización** donde puedas crear proyectos y workspaces (rol *Owner* o equipo con *Manage Projects/Workspaces*) | <https://app.terraform.io> |
| Cuenta de **AWS** con permisos para S3 y EC2 (`s3:*` sobre el bucket, `ec2:RunInstances`, `ec2:Describe*`, `ec2:CreateTags`, `ec2:TerminateInstances`) | `aws sts get-caller-identity` |
| **VPC por defecto** en la región elegida (o añade `subnet_id` a la instancia) | `aws ec2 describe-vpcs --filters Name=isDefault,Values=true` |
| Cuenta de **GitHub** y este repositorio en tu cuenta (fork o copia) | `git remote -v` |
| **Personal Access Token de GitHub** con scope `repo` (lo usa `tf-migrate` para crear la rama y el pull request) | GitHub → Settings → Developer settings → Personal access tokens |

### 1.2 Herramientas

| Herramienta | Versión | Comprobación |
|---|---|---|
| Terraform CLI | **1.10+** (por el bloqueo nativo `use_lockfile` de S3) | `terraform version` |
| `tf-migrate` | la más reciente | `tf-migrate -version` |
| AWS CLI | v2 | `aws --version` |
| git | cualquiera reciente | `git --version` |

Instalar `tf-migrate` en macOS:

```bash
brew tap hashicorp/tap
brew install hashicorp/tap/tf-migrate
```

Para otros sistemas, descarga el binario desde <https://releases.hashicorp.com/tf-migrate/>.

### 1.3 Coste

Una `t3.micro` y un bucket S3 casi vacío durante el tutorial: céntimos (o gratis con la capa gratuita de AWS). La sección 9 lo elimina todo.

---

## 2. Clonar el repositorio

`tf-migrate` trabaja sobre un repositorio git con remoto en GitHub, así que necesitas tu propia copia (fork) con permisos de escritura.

```bash
git clone https://github.com/<TU_USUARIO>/tf-migrate-example.git
cd tf-migrate-example
```

Carga tus credenciales de AWS en la terminal (perfil, SSO o variables de entorno) y verifica:

```bash
aws sts get-caller-identity
```

> Si usas credenciales temporales (SSO / *assumed role*), necesitas también `AWS_SESSION_TOKEN` y caducan. Renuévalas antes de empezar.

---

## 3. Crear el bucket S3 para el estado

```bash
cd s3-backend
terraform init
terraform apply
```

Escribe `yes`. Al terminar verás algo como:

```
Outputs:

bucket_name   = "tf-migrate-example-state-happy-otter"
bucket_region = "eu-west-1"
```

Anota `bucket_name`. Vuelve a la raíz:

```bash
cd ..
```

> Este directorio guarda su estado en local (`s3-backend/terraform.tfstate`, ignorado por git). **No lo borres**: lo necesitarás para destruir el bucket al final.

---

## 4. Desplegar la EC2 con el backend S3 (situación "antes")

### 4.1 Configurar el backend

Edita `ec2/backend.tf` y sustituye `REPLACE_ME` por tu `bucket_name`. Si cambiaste la región del bucket, ajusta también `region`:

```hcl
terraform {
  backend "s3" {
    bucket       = "tf-migrate-example-state-happy-otter"
    key          = "tf-migrate-example/ec2/terraform.tfstate"
    region       = "eu-west-1"
    encrypt      = true
    use_lockfile = true
  }
}
```

Haz commit y push. **`tf-migrate prepare` exige que no haya cambios sin commitear.**

```bash
git add ec2/backend.tf
git commit -m "Configurar backend S3"
git push origin main
```

### 4.2 Crear la instancia

```bash
cd ec2
terraform init
terraform apply
```

Escribe `yes`. Tras ~30 segundos:

```
Apply complete! Resources: 1 added, 0 changed, 0 destroyed.

Outputs:

instance_id         = "i-0b39706815d75603d"
instance_private_ip = "172.31.20.15"
```

**Anota el `instance_id`**: es la prueba de que la migración no toca la instancia.

Comprueba dónde está el estado ahora:

```bash
aws s3 ls s3://<bucket_name>/tf-migrate-example/ec2/
terraform state list        # -> data.aws_ami.al2023, aws_instance.demo
cd ..
```

---

## 5. Autenticarse en HCP Terraform y GitHub

### 5.1 HCP Terraform

```bash
terraform login
```

Responde `yes`, se abre el navegador, genera un token y pégalo en la terminal. Queda guardado en `~/.terraform.d/credentials.tfrc.json` y `tf-migrate` lo usa automáticamente.

### 5.2 GitHub

```bash
export TF_GIT_PAT_TOKEN=<tu_personal_access_token>
```

> Nunca guardes este token en un fichero del repositorio.

---

## 6. `tf-migrate prepare`: generar la configuración de migración

Desde la **raíz del repositorio**, excluyendo el directorio del bucket (no queremos migrar el estado del propio bucket):

```bash
tf-migrate prepare -skip-dir="s3-backend"
```

El comando escanea el repositorio, detecta `ec2/` con su backend S3 y su workspace `default`, y te hace varias preguntas. Respuestas típicas:

| Pregunta (aproximada) | Respuesta |
|---|---|
| Nombre de la organización de HCP Terraform | `<tu-organizacion>` |
| ¿Crear una rama local llamada `hcp-migrate-main`? | `yes` |
| ¿Abrir un pull request? | `yes` |

Resultado:

- Una nueva rama local **`hcp-migrate-main`**.
- Un directorio **`_hcp-migrate-configs/`** con configuración de Terraform (`main.tf`, `variables.tf`, `workspace_variables_module/`…) que usa el provider `tfe` para crear en HCP Terraform:
  - un **proyecto** y un **workspace** derivados de la ruta del directorio (para `ec2/` con el workspace `default`, algo como proyecto `ec2` y workspace `ec2_default`);
  - las **variables** del workspace a partir de las variables de Terraform detectadas.
- Nada se ha creado todavía en HCP Terraform y tus ficheros `.tf` no han cambiado.

Revisa lo generado antes de continuar:

```bash
git status
ls _hcp-migrate-configs/
cat _hcp-migrate-configs/variables.tf
```

Si quieres cambiar nombres de proyecto o workspace, hazlo ahora en `_hcp-migrate-configs/`.

---

## 7. `tf-migrate execute`: migrar el estado

Opcional, para ver qué haría sin cambiar nada:

```bash
tf-migrate execute -dry-run
```

Ejecuta la migración:

```bash
tf-migrate execute
```

`tf-migrate`:

1. Aplica la configuración de `_hcp-migrate-configs/` → crea el proyecto, el workspace y sus variables en HCP Terraform.
2. **Copia el estado** de `s3://<bucket>/tf-migrate-example/ec2/terraform.tfstate` al nuevo workspace.
3. **Sustituye** el bloque `backend "s3"` de `ec2/backend.tf` por un bloque `cloud`:

   ```hcl
   terraform {
     cloud {
       organization = "<tu-organizacion>"
       hostname     = "app.terraform.io"
       workspaces {
         project = "ec2"
         name    = "ec2_default"
       }
     }
   }
   ```

4. Hace commit en `hcp-migrate-main`, hace push y abre el **pull request** en GitHub.

Al final muestra un resumen:

```
Migration Summary
┌───────────────────────────────┬───────┐
│             Metric            │ Count │
├───────────────────────────────┼───────┤
│ Number of Projects Migrated   │     1 │
│ Number of Directories Skipped │     1 │
│ Number of New Workspaces      │     1 │
│ Number of Variables Migrated  │     4 │
└───────────────────────────────┴───────┘

Workspace URLs:
https://app.terraform.io/app/<tu-organizacion>/workspaces/ec2_default

Pull Request Link:
https://github.com/<TU_USUARIO>/tf-migrate-example/pull/1
```

> **La instancia EC2 no se ha tocado.** Solo se ha copiado el fichero de estado y cambiado el bloque del backend. El objeto en S3 sigue existiendo como copia de seguridad.

---

## 8. Verificar la migración

### 8.1 En la interfaz de HCP Terraform

En <https://app.terraform.io> → tu organización:

| Dónde | Qué comprobar |
|---|---|
| **Projects** | Existe el proyecto nuevo |
| Workspace → **States** | Hay una versión de estado con `aws_instance.demo` y el mismo `id` que anotaste |
| Workspace → **Variables** | Aparecen `aws_region`, `instance_type`, `instance_name`, `owner` |

### 8.2 Dar credenciales de AWS al workspace

Por defecto el workspace usa **ejecución remota**: los `plan`/`apply` se ejecutan en HCP Terraform, así que el **workspace** (no tu portátil) necesita credenciales de AWS. `tf-migrate` migra las variables de Terraform, pero **no** las credenciales de AWS. Elige una opción:

- **A. Variables de entorno** (rápido): Workspace → *Variables* → *Add variable* → *Environment variable*:
  `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY` (marcar *Sensitive*) y, si son temporales, `AWS_SESSION_TOKEN` (*Sensitive*).
- **B. Credenciales dinámicas OIDC** (recomendado en producción): sin claves estáticas. Ver [Dynamic provider credentials para AWS](https://developer.hashicorp.com/terraform/cloud-docs/workspaces/dynamic-provider-credentials/aws-configuration). Configúralo como *Variable set* para reutilizarlo en muchos workspaces.
- **C. Ejecución local**: Workspace → *Settings* → *General* → *Execution Mode* → **Local**. El estado vive en HCP Terraform pero el plan se ejecuta en tu máquina con tus credenciales.

### 8.3 Demostrar que no hay cambios

Desde la rama migrada:

```bash
git switch hcp-migrate-main
cd ec2
rm -rf .terraform          # elimina la referencia cacheada al backend S3
terraform init
terraform plan
```

Resultado esperado:

```
Running plan in HCP Terraform. Output will stream here.
...
No changes. Your infrastructure matches the configuration.
```

`No changes` + el mismo `instance_id` = **migración correcta**:

```bash
terraform output instance_id     # mismo valor que en el paso 4.2
```

> Este primer `terraform plan` también sube la configuración al workspace. Hasta entonces, *Start new run* en la UI falla con *"configuration version is missing"*: es normal.

### 8.4 (Opcional) Hacer un cambio desde HCP Terraform

En `ec2/main.tf` cambia el tag `ManagedBy = "terraform-s3-backend"` por `ManagedBy = "hcp-terraform"` y ejecuta:

```bash
terraform apply
```

```
Apply complete! Resources: 0 added, 1 changed, 0 destroyed.
```

Cambio *in-place*; el ID de la instancia sigue siendo el mismo. El run queda registrado en la pestaña **Runs** del workspace.

### 8.5 Cerrar la migración

1. Revisa y **mergea el pull request** en GitHub. A partir de ahí, `main` usa el bloque `cloud`.
2. Mantén el objeto de estado en S3 unos días como copia de seguridad. Después puedes borrarlo y, cuando no quede ningún estado, el bucket.
3. Siguiente paso recomendado: conectar el workspace al repositorio (*Settings → Version Control*) para tener planes en cada PR y applies al hacer merge.

---

## 9. Limpieza

1. **Destruir la instancia** (desde `ec2/` en la rama migrada):

   ```bash
   cd ec2
   terraform destroy
   cd ..
   ```

2. **Borrar el workspace**: Workspace → *Settings* → *Destruction and Deletion* → *Delete from HCP Terraform*.
3. **Borrar el proyecto**: Project → *Settings* → *Delete*.
4. **Destruir el bucket**:

   ```bash
   git switch main
   cd s3-backend
   terraform destroy
   ```

5. (Opcional) Cerrar el pull request y borrar la rama `hcp-migrate-main` si no lo mergeaste.

---

## 10. Solución de problemas

| Síntoma | Causa | Solución |
|---|---|---|
| `prepare` falla por cambios pendientes | Hay ficheros modificados o sin seguimiento en git | `git status`; haz commit o añádelos a `.gitignore` |
| `prepare` no encuentra `ec2/` o incluye `s3-backend/` | Se ejecutó fuera de la raíz o sin `-skip-dir` | Ejecuta desde la raíz: `tf-migrate prepare -skip-dir="s3-backend"` |
| Error de GitHub al crear la rama o el PR | `TF_GIT_PAT_TOKEN` no definido o sin scope `repo` | Regenera el token con scope `repo` y vuelve a exportarlo |
| `ParamValidation: Invalid bucket name` | `REPLACE_ME` sin sustituir o espacios en el nombre | Revisa `ec2/backend.tf` |
| `ExpiredToken` en AWS | Credenciales temporales caducadas | Renuévalas; verifica con `aws sts get-caller-identity` |
| `No valid credential sources found` en el plan remoto | El workspace no tiene credenciales de AWS | Paso 8.2 |
| Terraform sigue hablando con S3 tras la migración | Backend cacheado en `.terraform/` | `rm -rf .terraform && terraform init` |
| El plan quiere **crear** la instancia | El estado no llegó al workspace | Revisa *States* en la UI; el estado original sigue en S3 para reintentar |
| `Error acquiring the state lock` | Un run anterior quedó abierto | Workspace → *Runs* → cancelar / descartar |
| `VPCIdNotSpecified` | No hay VPC por defecto en la región | Añade `subnet_id = "subnet-..."` a `aws_instance.demo` |

---

## 11. Resumen de comandos

```bash
# Bucket de estado
cd s3-backend && terraform init && terraform apply && cd ..

# EC2 con backend S3 (tras editar ec2/backend.tf y hacer commit + push)
cd ec2 && terraform init && terraform apply && cd ..

# Autenticación
terraform login
export TF_GIT_PAT_TOKEN=<token>

# Migración
tf-migrate prepare -skip-dir="s3-backend"
tf-migrate execute -dry-run      # opcional
tf-migrate execute

# Verificación
git switch hcp-migrate-main
cd ec2 && rm -rf .terraform && terraform init && terraform plan   # -> No changes
```
