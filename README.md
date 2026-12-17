# SendTrack Portal Infrastructure

Despliegue local de SendTrack en Kubernetes con k3d/K3s, Kustomize, Argo CD y Kong. Los recursos de aplicación son PostgreSQL, Odoo con los módulos SendTrack, Pricing y Kong. Los scripts de Windows y Linux implementan el mismo flujo y utilizan siempre el contexto `k3d-sendtrack`.

## Organización

```text
bootstrap/
  k3d/cluster.yaml            Nodo K3s y publicación de puertos
  argocd/application.yaml     Sincronización de main, directorio k8s/
  argocd/service.yaml         Acceso local al servidor Argo CD
  versions.env               Versiones de k3d, kubectl y Argo CD
images/
  odoo/Dockerfile             Imagen de Odoo con los módulos del proyecto
k8s/
  kustomization.yaml         Composición de la aplicación en sendtrack
  kong/resources.yaml        Deployment y Service NodePort
  kong/routes.yaml           Rutas DB-less de Kong
  odoo/resources.yaml        Deployment, Service y PVC
  postgres/resources.yaml    Deployment, Service y PVC
  pricing/resources.yaml     Deployment y Service
scripts/
  bash/                      Herramientas y despliegue para Linux
  powershell/                Herramientas y despliegue para Windows
  # En ambas carpetas: common, setup, cluster, prepare-secret,
  # build-images y start, con extensión .sh o .ps1
tests/
  bash/test.sh               Pruebas contra el clúster (Linux)
  powershell/test.ps1         Pruebas contra el clúster (Windows)
  fixtures/quote.json        Petición y precio esperado de Pricing
  offline/                   Pruebas de scripts con comandos simulados
docs/
  diagrams/                  Diagrama de los servicios y sus puertos
```

`.tools/` contiene ejecutables descargados y `.local/` contiene archivos temporales de construcción. Ambos directorios están ignorados por Git. No se requieren scripts ni dependencias de Python.

## Dependencias

Se necesitan Docker con motor Linux, Git y los dos repositorios de aplicación como hermanos de este repositorio:

```text
carpeta-de-trabajo/
  SendTrack_Portal_Infraestructure/
  SendTrack-Odoo-Addons/
  SendTrack-Pricing-Service/
```

Los repositorios pertenecen a `PAE-EETAC`. Si falta alguno:

```bash
git clone git@github.com:PAE-EETAC/SendTrack-Odoo-Addons.git
git clone git@github.com:PAE-EETAC/SendTrack-Pricing-Service.git
```

Las etiquetas de imagen en `k8s/odoo/resources.yaml` y `k8s/pricing/resources.yaml` identifican los commits que se empaquetan. Esos commits deben existir en sus respectivos repositorios locales; ejecutar `git fetch origin` allí si faltan. Los scripts validan las fuentes antes de modificar el clúster. La construcción usa archivos del commit mediante `git archive`, no los cambios sin commit del directorio de trabajo.

## Linux: preparación y arranque

Desde la raíz del repositorio:

```bash
bash scripts/bash/setup.sh
bash scripts/bash/start.sh
```

`setup.sh` prepara las herramientas y **no crea el clúster**. Descarga k3d y kubectl si faltan, verifica sus sumas SHA256 y los guarda en `.tools/bin/`. Reutiliza herramientas que ya estén disponibles. En sistemas con apt instala las utilidades que falten (`curl`, `git`, `jq`, `openssl`, `tar`, `coreutils` y certificados). En Ubuntu/Debian también puede instalar Docker mediante `docker.io`. En otras distribuciones debe prepararse Docker con el gestor correspondiente.

La instalación de paquetes puede solicitar sudo. No se debe ejecutar todo el despliegue con sudo. Si el usuario no tiene acceso al daemon Docker, hay que resolver los permisos y volver a iniciar sesión cuando corresponda. El script no modifica grupos; pertenecer al grupo `docker` concede privilegios equivalentes a root. En WSL se utiliza Docker Desktop del anfitrión con la integración WSL habilitada.

Para preparar solo herramientas, sin instalar ni comprobar Docker:

```bash
bash scripts/bash/setup.sh --tools-only
```

Los scripts Linux requieren Bash y admiten binarios x86-64 y ARM64. Las imágenes utilizadas también deben admitir la arquitectura del equipo.

## Windows: preparación y arranque

Desde PowerShell, en la raíz del repositorio:

```powershell
.\scripts\powershell\setup.ps1
.\scripts\powershell\start.ps1
```

`setup.ps1` descarga los binarios Windows x86-64 de k3d y kubectl si faltan y verifica SHA256. Si Docker no está disponible, utiliza `winget` para instalar Docker Desktop. Debe completarse su primer arranque con contenedores Linux; puede requerir WSL 2 y un reinicio. Git y PowerShell deben estar disponibles previamente. Después de instalar Docker, abrir otra terminal y repetir setup si es necesario.

Si la política de ejecución bloquea scripts, puede habilitarse temporalmente en la terminal actual según las políticas del equipo:

```powershell
Set-ExecutionPolicy -Scope Process -ExecutionPolicy RemoteSigned
```

Para preparar solo k3d y kubectl:

```powershell
.\scripts\powershell\setup.ps1 -ToolsOnly
```

## Flujo de despliegue

`start.sh` y `start.ps1` realizan las mismas operaciones:

1. Verifican herramientas, Docker, repositorios y commits de las imágenes.
2. Crean o arrancan el clúster desde `bootstrap/k3d/cluster.yaml` y esperan al nodo Ready.
3. Crean los namespaces `sendtrack` y `argocd` si faltan y preparan el Secret `odoo-local`.
4. Instalan Argo CD con la versión de `bootstrap/versions.env`, exponen su Service y esperan sus controladores.
5. Construyen las imágenes de Odoo y Pricing y las importan en k3d.
6. Aplican la Application y esperan a que Argo CD informe `Synced` y `Healthy`.
7. Ejecutan el script de pruebas del sistema operativo correspondiente.

Las imágenes locales mantienen `imagePullPolicy: Never`. El proceso requiere acceso de red para descargar herramientas, imágenes base e instalación de Argo CD. Si el repositorio de infraestructura es privado, Argo CD necesita sus propias credenciales de lectura de Git; el acceso SSH del usuario no se transfiere automáticamente.

Argo CD sigue `main` y `k8s/` del repositorio remoto. Los cambios de manifiestos hechos solo en local no se despliegan con este flujo hasta publicarlos en esa rama. Los scripts no aplican `k8s/` manualmente en paralelo a Argo CD.

## Gestionar solo el clúster

Estos comandos no construyen imágenes ni despliegan aplicaciones:

| Operación | Bash | PowerShell |
| --- | --- | --- |
| Crear o arrancar | `bash scripts/bash/cluster.sh up` | `.\scripts\powershell\cluster.ps1 -Action up` |
| Consultar estado | `bash scripts/bash/cluster.sh status` | `.\scripts\powershell\cluster.ps1 -Action status` |
| Parar conservando volúmenes | `bash scripts/bash/cluster.sh stop` | `.\scripts\powershell\cluster.ps1 -Action stop` |

Al arrancar un clúster existente se reanudan sus workloads. No se incluye un comando de borrado ni de reinicialización de credenciales.

## Recursos y red

| Componente | Imagen | DNS interno y puerto | Persistencia |
| --- | --- | --- | --- |
| Kong | `kong/kong-gateway:3.14.0.0` | `kong.sendtrack.svc.cluster.local:8000` | ConfigMap de rutas |
| Odoo | `sendtrack-odoo:3436882` | `odoo.sendtrack.svc.cluster.local:8069` | PVC `odoo-data`, 1 Gi |
| Pricing | `sendtrack-pricing:0a5b612` | `pricing.sendtrack.svc.cluster.local:8000` | — |
| PostgreSQL | `postgres:15` | `postgres.sendtrack.svc.cluster.local:5432` | PVC `postgres-data`, 2 Gi |

Los cuatro Deployments solicitan una réplica y un contenedor por pod. Odoo y PostgreSQL utilizan la estrategia `Recreate`. Las readinessProbes comprueban `/api/openapi.json`, `/health`, `/status/ready` y `pg_isready`, según el componente. Las IP de los Services y pods las asigna Kubernetes; no están fijadas en los YAML.

Kustomize genera la configuración DB-less de Kong y actualiza la referencia del ConfigMap con su hash. Kong conserva `/api` al enviar las rutas configuradas a Odoo y elimina `/pricing` al enviar peticiones a Pricing. No se publica toda la interfaz de Odoo. Las rutas de Odoo permiten CORS desde `http://localhost:5000` y `http://127.0.0.1:5000`.

| Entrada local | Destino |
| --- | --- |
| `http://127.0.0.1:8080` | Kong, NodePort 30080 → puerto 8000 |
| `https://127.0.0.1:8443` | Argo CD, NodePort 30443 → servidor 8080 |
| `127.0.0.1:6550` | API Kubernetes |

El clúster tiene un único servidor K3s y desactiva Traefik, ServiceLB y metrics-server. No cambia automáticamente el contexto activo de kubectl. Los scripts pasan `--context k3d-sendtrack` explícitamente.

## Secret y datos persistentes

Los scripts `prepare-secret` conservan `odoo-local` si existe. En la primera ejecución generan tres valores aleatorios independientes de 32 bytes: contraseña de PostgreSQL, contraseña de administración de Odoo y secreto JWT. El Secret contiene las claves `db-password` y `odoo.conf`. No se guarda en Git ni se imprimen las credenciales.

El Dockerfile de Odoo copia `sendtrack_api` y `logistics_companies` desde su repositorio. Odoo inicializa ambos módulos en la base `odoo` y comparte la contraseña de conexión con PostgreSQL. Los datos se guardan en PVC locales; las opciones `Prune=false,Delete=false` evitan su eliminación por las operaciones correspondientes de Argo CD. Esto no sustituye una copia de seguridad ni protege frente al borrado del clúster.

## Pruebas del despliegue

```bash
bash tests/bash/test.sh
```

```powershell
.\tests\powershell\test.ps1
```

Ambos scripts comprueban:

- Nodo Ready, cuatro Deployments disponibles y sus pods preparados.
- EndpointSlices con destinos preparados para cada Service.
- Los dos PVC enlazados (`Bound`) y la Application de Argo CD `Synced` y `Healthy`.
- Resolución del Service PostgreSQL, conexión TCP y consulta autenticada `SELECT 1` desde el contenedor PostgreSQL.
- Peticiones desde el equipo a Kong y su reenvío interno a Pricing y Odoo: salud, cálculo de un precio y documento OpenAPI válido.

La petición y el precio esperado se comparten en `tests/fixtures/quote.json`. Ante un fallo los scripts terminan con código distinto de cero y muestran recursos y eventos, sin leer Secrets. No crean pods de diagnóstico ni modifican recursos; ejecutan una consulta SQL de lectura y una petición de cálculo de precio. No comprueban todos los procesos de negocio ni la interfaz web de Argo CD.

Para otro punto de entrada:

```bash
bash tests/bash/test.sh http://127.0.0.1:8080
```

```powershell
.\tests\powershell\test.ps1 -BaseUrl http://127.0.0.1:8080 -TimeoutSeconds 180
```

## Validación sin infraestructura

`tests/offline/` ejecuta los scripts contra comandos simulados en una copia temporal. Comprueba arranque, parada, construcción, conservación de credenciales, pruebas positivas y errores de conectividad. No utiliza el Docker ni el Kubernetes reales. Requiere Bash, jq, OpenSSL, tar, zip y las utilidades GNU habituales; si dispone de `pwsh`, comprueba también PowerShell.

```bash
bash tests/offline/check.sh
```

Para validar solo la composición de recursos, sin contactar con el clúster:

```bash
kubectl kustomize k8s/
```

## Diagrama

![Servicios SendTrack en Kubernetes](docs/diagrams/servicios.png)

[SVG editable](docs/diagrams/servicios.svg) · [Fuente Mermaid](docs/diagrams/servicios.mmd).

El diagrama representa el despliegue previsto. Las IP internas de aplicación se indican como pendientes cuando los recursos aún no existen. El DNS de cada Service es la referencia utilizada por las aplicaciones; sus IP y las de los pods pueden cambiar entre despliegues. No incluye Argo CD ni componentes internos de Kubernetes.

## Alcance

Entorno local de un único nodo, sin alta disponibilidad ni copias de seguridad automatizadas. El frontend, Kafka y el backend Receiver no forman parte de esta composición. Las imágenes se construyen localmente; no hay publicación en un registro remoto ni pipeline de GitHub Actions. Los manifiestos no establecen reservas o límites de CPU/memoria.
