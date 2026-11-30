# Migrar el estado de Terraform de S3 a HCP Terraform con `tfm`

Este repositorio es un ejemplo mínimo: **una instancia EC2** cuyo estado de Terraform se guarda en un **bucket S3**. El tutorial explica cómo mover ese estado a un **workspace de HCP Terraform** con [`tfm`](https://hashicorp-services.github.io/tfm/), la herramienta de migración de HashiCorp Services, **sin destruir ni recrear la instancia**.

> **Aviso:** la documentación de `tfm` indica que su migración de Terraform Community Edition a HCP Terraform (`tfm core …`) está **deprecada** en favor de [`tf-migrate`](https://developer.hashicorp.com/terraform/cloud-docs/migrate/tf-migrate). Sigue funcionando, pero no recibe nuevas funcionalidades. Este tutorial está escrito para **tfm v0.17.0**.

```
ANTES                                           DESPUÉS
─────                                           ───────
repo (raíz) ──backend "s3"──► s3://<bucket>     repo (raíz) ──VCS──► HCP Terraform
                                                                     └─ workspace "tf-migrate-example"
aws_instance.demo  (i-0abc...)                  aws_instance.demo  (i-0abc...)  ← mismo ID
```

## Cómo funciona `tfm`

`tfm` no modifica tu copia local del repositorio. Trabaja sobre **clones** que descarga en una carpeta de trabajo, y cada paso es un comando:

| # | Comando | Qué hace |
|---|---|---|
| 1 | `tfm core clone` | Clona los repos de `repos_to_clone` desde la organización de GitHub a `clone_repos_path`. |
| 2 | `tfm core init-repos` | Busca directorios con un bloque `backend {}` y genera `terraform_config_metadata.json`. |
| 3 | `tfm core getstate` | En cada directorio detectado ejecuta `terraform init` y `terraform state pull > .terraform/pulled_terraform.tfstate`. |
| 4 | `tfm core create-workspaces` | Crea un workspace en HCP Terraform por cada configuración (nombre = repo + ruta). |
| 5 | `tfm core upload-state` | Sube el `pulled_terraform.tfstate` al workspace correspondiente. |
| 6 | `tfm core link-vcs` | Conecta cada workspace a su repositorio de GitHub (workspace VCS-driven). |
| 7 | `tfm core remove-backend` | Elimina el bloque `backend` en una rama nueva `update-backend-AAAAMMDD` y la sube a GitHub (no abre PR). |
| 8 | `tfm core cleanup` | Borra los clones locales. |

`tfm core migrate --include remove-backend` ejecuta los pasos 1–7 de una vez. En este tutorial los ejecutamos uno a uno para ver qué hace cada uno.

## Estructura del repositorio

| Ruta | Qué contiene |
|---|---|
| `backend.tf` | Bloque `backend "s3"`. Debe estar en la **raíz**: `tfm core remove-backend` solo crea su rama si encuentra el backend en un `.tf` de la raíz. |
| `versions.tf` | Versiones de Terraform y del provider AWS. |
| `main.tf` | Provider, AMI de Amazon Linux 2023 y la instancia `aws_instance.demo`. |
| `variables.tf` | Región, tipo de instancia y tags (todas con valor por defecto). |
| `outputs.tf` | `instance_id` — la prueba de que la instancia no cambia. |
| `s3-backend/` | *Bootstrap*: crea el bucket S3 del estado. Usa estado **local** y no tiene bloque `backend`, así que `tfm` lo ignora. |
| `tfm.hcl.example` | Plantilla del fichero de configuración de `tfm`. |

---

## 1. Requisitos previos

### 1.1 Cuentas y permisos

| Requisito | Notas |
|---|---|
| **HCP Terraform**: una organización y un **token de usuario o de equipo** con permiso para crear workspaces | `tfm` desaconseja los tokens de organización. User Settings → Tokens. |
| **Conexión VCS de GitHub** configurada en HCP Terraform **con acceso al repositorio** | Organization Settings → Version Control → Providers. Anota su **OAuth Token ID** (`ot-…`). |
| **Una organización de GitHub** que contenga el repositorio | `tfm core clone` lista los repos con la API de *organizaciones*: **no funciona con repos de una cuenta personal**. |
| **Personal Access Token de GitHub** con scope `repo` | Lectura para clonar; escritura para `remove-backend`. |
| **AWS**: permisos de S3 y EC2 y una **VPC por defecto** en la región | `aws sts get-caller-identity` |

### 1.2 Herramientas

| Herramienta | Versión | Comprobación |
|---|---|---|
| Terraform CLI | **1.10+** (por `use_lockfile` en el backend S3) | `terraform version` |
| `tfm` | 0.17.0 | `./tfm -v` |
| AWS CLI | v2 | `aws --version` |
| git | reciente | `git --version` |

### 1.3 Coste

Una `t3.micro` y un bucket S3 casi vacío durante el tutorial: céntimos. La sección 9 lo elimina todo.

---

## 2. Preparar el repositorio en una organización de GitHub

Haz un *fork* (o copia) de [este repositorio](https://github.com/Luis-Demos/tf-migrate-example) **dentro de una organización de GitHub de tu empresa** y clónalo:

```bash
git clone https://github.com/<ORG_GITHUB>/tf-migrate-example.git
cd tf-migrate-example
```

Comprueba que la conexión VCS de HCP Terraform puede ver ese repositorio: si la conexión es un OAuth App, la organización de GitHub debe haberla autorizado (*Settings → Third-party access*).

Carga tus credenciales de AWS y verifica:

```bash
aws sts get-caller-identity
```

> Con credenciales temporales (SSO / *assumed role*) necesitas también `AWS_SESSION_TOKEN`, y caducan. Renuévalas antes de empezar.

---

## 3. Crear el bucket S3 para el estado

```bash
cd s3-backend
terraform init
terraform apply
cd ..
```

Anota la salida `bucket_name`, por ejemplo `tf-migrate-example-state-happy-otter`.

> El estado de este directorio queda en local (`s3-backend/terraform.tfstate`, ignorado por git). **No lo borres**: lo necesitarás para destruir el bucket al final.

---

## 4. Desplegar la EC2 con el backend S3 (situación "antes")

### 4.1 Configurar el backend

Edita `backend.tf`, sustituye `REPLACE_ME` por tu `bucket_name` (y ajusta la región, si la cambiaste):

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

Haz commit y **push**: `tfm` clona el repositorio desde GitHub, no usa tu copia local.

```bash
git add backend.tf
git commit -m "Configurar backend S3"
git push origin main
```

### 4.2 Crear la instancia

```bash
terraform init
terraform apply
```

```
Apply complete! Resources: 1 added, 0 changed, 0 destroyed.

Outputs:

instance_id         = "i-0b39706815d75603d"
instance_private_ip = "172.31.20.15"
```

**Anota el `instance_id`**: es la prueba de que la migración no toca la instancia.

```bash
aws s3 ls s3://<bucket_name>/tf-migrate-example/ec2/
terraform state list        # -> data.aws_ami.al2023, aws_instance.demo
```

---

## 5. Instalar y configurar `tfm`

Trabaja en una carpeta **fuera** de este repositorio: `tfm` escribe ahí `terraform_config_metadata.json` y los clones, y el fichero de configuración contiene tokens.

```bash
mkdir -p ~/tfm-work && cd ~/tfm-work
```

### 5.1 Descargar el binario

macOS (Apple Silicon):

```bash
version="v0.17.0"
curl -L -o tfm "https://github.com/hashicorp-services/tfm/releases/download/${version}/tfm_darwin_arm64"
chmod +x tfm
xattr -d com.apple.quarantine tfm   # el binario no está firmado; sin esto macOS lo bloquea
./tfm -v
```

Otros sistemas: usa `tfm_darwin_x86_64`, `tfm_linux_x86_64`, `tfm_linux_arm64` o `tfm_windows_x86_64.exe` de la [página de releases](https://github.com/hashicorp-services/tfm/releases).

### 5.2 Fichero de configuración

Copia la plantilla del repositorio como `.tfm.hcl` en la carpeta de trabajo y rellénala:

```bash
cp /ruta/a/tf-migrate-example/tfm.hcl.example ~/tfm-work/.tfm.hcl
```

```hcl
dst_tfc_hostname = "app.terraform.io"
dst_tfc_org      = "<tu-organizacion-hcp>"
dst_tfc_token    = "<token-hcp>"

vcs_type            = "github"
github_token        = "<github-pat>"
github_organization = "<ORG_GITHUB>"
github_username     = "<tu-usuario-github>"

clone_repos_path = "/Users/<tu-usuario>/tfm-work/repos"
repos_to_clone   = ["tf-migrate-example"]

vcs_provider_id = "ot-XXXXXXXXXXXXXXXX"

commit_message      = "Eliminar el backend S3 tras migrar a HCP Terraform"
commit_author_name  = "<tu-nombre>"
commit_author_email = "<tu-email>"
```

Sin `--config`, `tfm` busca `.tfm.hcl` primero en tu `$HOME` y después en la carpeta actual. Para no usar por error un `~/.tfm.hcl` antiguo, los ejemplos pasan siempre `--config .tfm.hcl`.

> Alternativa a guardar tokens en el fichero: cualquier ajuste puede definirse como variable de entorno con el mismo nombre (`export dst_tfc_token=...`, `export github_token=...`).

---

## 6. Migrar paso a paso

Todos los comandos se ejecutan desde `~/tfm-work`, con las credenciales de AWS cargadas (las necesita `getstate` para leer el bucket).

### 6.1 Clonar el repositorio

```bash
./tfm core clone --config .tfm.hcl
```

Resultado: `~/tfm-work/repos/tf-migrate-example/`.

### 6.2 Detectar configuraciones

```bash
./tfm core init-repos --config .tfm.hcl
cat terraform_config_metadata.json
```

```json
[
  {
    "repo_name": "tf-migrate-example",
    "config_paths": [
      {
        "path": "tf-migrate-example",
        "workspace_info": {
          "uses_workspaces": false,
          "workspace_names": ["default"]
        }
      }
    ]
  }
]
```

Solo aparece la raíz: `s3-backend/` no tiene bloque `backend`, así que se ignora.

### 6.3 Descargar el estado de S3

```bash
./tfm core getstate --config .tfm.hcl
ls repos/tf-migrate-example/.terraform/pulled_terraform.tfstate
```

`tfm` ha ejecutado `terraform init` y `terraform state pull` en el clone. **Este fichero contiene el estado completo, incluidos posibles secretos**: se borra en el paso 6.8.

### 6.4 Crear el workspace

```bash
./tfm core create-workspaces --config .tfm.hcl
```

Crea el workspace **`tf-migrate-example`**. Por ser la raíz del repo, el nombre es solo el del repositorio; un subdirectorio `infra/dev` daría `tf-migrate-example-infra-dev`. El workspace se crea en el **Default Project**, con la etiqueta `tfm` y ejecución remota.

### 6.5 Subir el estado

```bash
./tfm core upload-state --config .tfm.hcl
```

> Ejecútalo **una sola vez**: cada ejecución sube otra versión del mismo estado.

### 6.6 Conectar el workspace a GitHub

```bash
./tfm core link-vcs --config .tfm.hcl
```

`tfm` conecta el workspace `tf-migrate-example` al repositorio `<ORG_GITHUB>/tf-migrate-example` usando `vcs_provider_id`, sin *working directory* porque la configuración está en la raíz. El workspace pasa a ser **VCS-driven**: los runs se lanzan desde GitHub (rama por defecto) y desde la UI.

### 6.7 Quitar el bloque `backend`

```bash
./tfm core remove-backend --config .tfm.hcl
```

`tfm` elimina el bloque `backend "s3"` de `backend.tf` en el clone, crea la rama **`update-backend-AAAAMMDD`**, hace commit y push. **No abre el pull request**: créalo tú en GitHub (`update-backend-AAAAMMDD` → `main`).

> Usa `--comment` si prefieres que el bloque quede comentado en vez de borrado.

### 6.8 Limpiar los clones

```bash
./tfm core cleanup --config .tfm.hcl
```

Borra `~/tfm-work/repos/`, incluido el `pulled_terraform.tfstate`.

> **Todo en un comando:** `./tfm core migrate --include remove-backend --config .tfm.hcl` ejecuta los pasos 6.1–6.7.

> **La instancia EC2 no se ha tocado.** Solo se ha copiado el estado. El objeto en S3 sigue ahí como copia de seguridad.

---

## 7. Verificar la migración

### 7.1 En la interfaz de HCP Terraform

Workspace **`tf-migrate-example`**:

| Dónde | Qué comprobar |
|---|---|
| **Overview** | *Resources*: 2 (`data.aws_ami.al2023` y `aws_instance.demo`) |
| **States** | Una versión de estado con el mismo `id` de instancia que anotaste |
| **Settings → Version Control** | Repositorio `<ORG_GITHUB>/tf-migrate-example` conectado |

### 7.2 Dar credenciales de AWS al workspace

La ejecución es remota, así que el **workspace** necesita credenciales de AWS. Elige una opción:

- **Variables de entorno**: Workspace → *Variables* → *Add variable* → *Environment variable*: `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY` (*Sensitive*) y, si son temporales, `AWS_SESSION_TOKEN` (*Sensitive*).
- **Credenciales dinámicas OIDC** (recomendado en producción, sin claves estáticas): [Dynamic provider credentials para AWS](https://developer.hashicorp.com/terraform/cloud-docs/workspaces/dynamic-provider-credentials/aws-configuration), idealmente como *Variable set*.

> `tfm` **no migra variables**. En este ejemplo no hace falta (todas tienen valor por defecto). En proyectos reales, crea las variables de los `.tfvars` en el workspace o en un *Variable set*.

### 7.3 Mergear el cambio de backend

Revisa y **mergea el PR** `update-backend-AAAAMMDD` → `main`. El workspace sigue la rama `main`, así que el merge lanza automáticamente un plan.

### 7.4 Demostrar que no hay cambios

En el run que lanza el merge (o en *Actions → Start new run → Plan only*):

```
No changes. Your infrastructure matches the configuration.
```

`No changes` + el mismo `instance_id` en *States* = **migración correcta**.

### 7.5 (Opcional) Usar también el CLI

Para lanzar planes desde tu terminal, añade un bloque `cloud` en `backend.tf`:

```hcl
terraform {
  cloud {
    organization = "<tu-organizacion-hcp>"

    workspaces {
      name = "tf-migrate-example"
    }
  }
}
```

```bash
git pull
rm -rf .terraform          # elimina la referencia cacheada al backend S3
terraform login
terraform init
terraform plan             # -> No changes
```

Con un workspace VCS-driven, el CLI permite `plan` (especulativo) pero no `apply`: los cambios se aplican mergeando en `main`.

### 7.6 Cerrar la migración

1. Mantén el objeto de estado en S3 unos días como copia de seguridad; después bórralo.
2. Mueve el workspace del *Default Project* a un proyecto propio (*Settings → General → Project*).

---

## 8. Seguridad

- **`.tfm.hcl` contiene tokens de HCP Terraform y de GitHub.** Mantenlo fuera del repositorio (este `.gitignore` lo excluye por si acaso) y revoca los tokens al terminar.
- **`pulled_terraform.tfstate` contiene el estado completo**, en texto plano. Ejecuta `tfm core cleanup` al terminar.
- Si algún secreto llegó a un commit, **rótalo**: borrar el fichero no lo elimina del historial de git.

---

## 9. Limpieza

1. **Destruir la instancia** (workspace VCS-driven, se hace desde la UI): Workspace → *Settings → Destruction and Deletion* → *Queue destroy plan* → confirma el apply.
2. **Borrar el workspace**: misma pantalla → *Delete from HCP Terraform*.
3. **Destruir el bucket**:

   ```bash
   cd s3-backend
   terraform destroy
   ```

4. Borra la carpeta `~/tfm-work` y la rama `update-backend-AAAAMMDD` si sigue existiendo.

---

## 10. Solución de problemas

| Síntoma | Causa | Solución |
|---|---|---|
| macOS: *"tfm" cannot be opened* | Binario no firmado | `xattr -d com.apple.quarantine tfm` |
| `clone`: 404 / no encuentra el repositorio | `github_organization` es un usuario, no una organización | Mueve el repo a una organización de GitHub |
| `clone`: `Directory … already exists, skipping clone` | Quedan clones de una ejecución anterior | `./tfm core cleanup` y vuelve a clonar |
| `getstate`: falla `terraform init` | Sin credenciales de AWS, o `backend.tf` sigue con `REPLACE_ME` / bucket incorrecto | `aws sts get-caller-identity`; revisa que `backend.tf` esté pusheado con el bucket correcto |
| `create-workspaces`: `Failed to create workspace tf-migrate-example` | Ya existe un workspace con ese nombre (p. ej. de una prueba anterior) | Bórralo en HCP Terraform o úsalo, y continúa con `upload-state` |
| `link-vcs`: `Repository doesn't exist or isn't accessible` | La conexión VCS (`vcs_provider_id`) no tiene acceso al repo: autorización revocada o la organización de GitHub no ha aprobado la OAuth App | Reconecta el provider en *Settings → Version Control → Providers* o usa otra conexión con acceso |
| `remove-backend`: `No new branches were created` | El backend no está en un `.tf` de la raíz del repo | Mantén `backend.tf` en la raíz |
| `remove-backend`: `Branch 'update-backend-…' already exists` | Ya se ejecutó hoy | Borra la rama local/remota o espera al día siguiente |
| Plan: `No valid credential sources found` | El workspace no tiene credenciales de AWS | Paso 7.2 |
| El plan quiere **crear** la instancia | El estado no se subió | Revisa *States* en la UI; repite `getstate` + `upload-state` |
| El plan quiere **reemplazar** la instancia | Cambio de AMI | La instancia ya ignora cambios de `ami` (`lifecycle.ignore_changes`) |
| `VPCIdNotSpecified` | No hay VPC por defecto en la región | Añade `subnet_id = "subnet-..."` a `aws_instance.demo` |

---

## 11. Resumen de comandos

```bash
# Bucket de estado
cd s3-backend && terraform init && terraform apply && cd ..

# EC2 con backend S3 (tras editar backend.tf y hacer commit + push)
terraform init && terraform apply

# tfm (desde ~/tfm-work, con .tfm.hcl y credenciales de AWS)
./tfm core clone             --config .tfm.hcl
./tfm core init-repos        --config .tfm.hcl
./tfm core getstate          --config .tfm.hcl
./tfm core create-workspaces --config .tfm.hcl
./tfm core upload-state      --config .tfm.hcl
./tfm core link-vcs          --config .tfm.hcl
./tfm core remove-backend    --config .tfm.hcl
./tfm core cleanup           --config .tfm.hcl

# Verificación: credenciales AWS en el workspace, mergear PR update-backend-*, plan -> No changes
```
