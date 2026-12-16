# SendTrack Portal Infrastructure

Configuración del despliegue local del portal SendTrack sobre K3s mediante k3d. El repositorio reúne los manifiestos de PostgreSQL, Odoo, pricing y Kong, su composición con Kustomize y la configuración de sincronización con Argo CD.

## Estructura

```text
bootstrap/
  cluster.yaml          Configuración del clúster k3d
  application.yaml      Application de Argo CD
  argocd-web.yaml        Service NodePort para Argo CD
images/
  odoo.Dockerfile        Imagen de Odoo con los módulos de SendTrack
k8s/
  kustomization.yaml    Composición de recursos y generación de configuración
  postgres.yaml         PostgreSQL: Deployment, Service y PVC
  odoo.yaml             Odoo: Deployment, Service y PVC
  pricing.yaml          Pricing: Deployment y Service
  kong.yaml             Kong: Deployment y Service NodePort
  kong-routes.yaml      Configuración declarativa de rutas de Kong
scripts/
  prepare-secret.py     Creación del Secret local de Odoo y PostgreSQL
```

## Clúster local

`bootstrap/cluster.yaml` define el clúster `sendtrack` con un nodo servidor y sin nodos agentes, utilizando la imagen `rancher/k3s:v1.36.6-k3s1`. Desactiva Traefik, ServiceLB y metrics-server.

| Acceso en el equipo anfitrión | Destino |
| --- | --- |
| `127.0.0.1:6550` | API de Kubernetes |
| `127.0.0.1:8080` | NodePort `30080` de Kong, a través del balanceador de k3d |
| `127.0.0.1:8443` | NodePort `30443` de Argo CD, a través del balanceador de k3d |

La configuración actualiza el kubeconfig, pero no cambia el contexto activo (`switchCurrentContext: false`). Las operaciones sobre este entorno deben utilizar el contexto `k3d-sendtrack`.

## Recursos de aplicación

`k8s/kustomization.yaml` compone los recursos en el namespace `sendtrack`. Cada Deployment declara una réplica y un contenedor por pod.

| Componente | Imagen | Service / puerto | Persistencia | Readiness |
| --- | --- | --- | --- | --- |
| PostgreSQL | `postgres:15` | `postgres:5432` | PVC `postgres-data`, 2 Gi | `pg_isready` |
| Odoo | `sendtrack-odoo:2c0c20a` | `odoo:8069` | PVC `odoo-data`, 1 Gi | `/api/openapi.json` |
| Pricing | `sendtrack-pricing:0a5b612` | `pricing:8000` | — | `/health` |
| Kong | `kong/kong-gateway:3.14.0.0` | `kong:8000`, NodePort `30080` | — | `/status/ready` en `8100` |

Los Services de PostgreSQL, Odoo y pricing son internos. Kong constituye la entrada HTTP del despliegue. Odoo y PostgreSQL usan la estrategia `Recreate`; sus actualizaciones pueden interrumpir el servicio. Los PVC incluyen las opciones de Argo CD `Prune=false,Delete=false` para conservarlos durante operaciones de poda o eliminación gestionadas por Argo CD.

### Odoo y PostgreSQL

`images/odoo.Dockerfile` parte de `odoo:19.0`, instala las dependencias de `requirements.txt` y copia los módulos `sendtrack_api` y `logistics_companies` a `/mnt/extra-addons`. Su contexto de construcción debe ser el repositorio `SendTrack-Odoo-Addons`.

El Deployment de Odoo inicializa ambos módulos en la base `odoo`, utiliza `postgres` como host y `odoo` como usuario. La contraseña compartida se obtiene del Secret `odoo-local`. La configuración de Odoo se monta desde ese mismo Secret en `/etc/odoo/odoo.conf`.

Los datos de Odoo se montan en `/var/lib/odoo`. PostgreSQL monta su volumen en `/var/lib/postgresql/data` y utiliza el subdirectorio `pgdata` como `PGDATA`.

### Kong y rutas

Kong funciona en modo DB-less, con las interfaces de administración desactivadas. Kustomize genera el ConfigMap `kong-routes` a partir de `k8s/kong-routes.yaml`, añade el hash de contenido al nombre y actualiza la referencia del Deployment. El archivo se monta como `/config/kong.yaml`.

| Ruta de entrada | Destino | Tratamiento del prefijo |
| --- | --- | --- |
| `/api/auth`, `/api/shipments`, `/api/invoices`, `/api/tickets`, `/api/docs`, `/api/openapi.json` | `odoo.sendtrack.svc.cluster.local:8069` | Conserva `/api` |
| `/pricing` | `pricing.sendtrack.svc.cluster.local:8000` | Elimina `/pricing` |

La ruta de Odoo incluye CORS para `http://localhost:5000` y `http://127.0.0.1:5000`. La configuración no expone toda la interfaz web de Odoo.

## Secret local

`scripts/prepare-secret.py` requiere Python 3 y `kubectl` disponible en el PATH, sin dependencias Python adicionales. Opera sobre el contexto `k3d-sendtrack`, el namespace `sendtrack` y el Secret `odoo-local`.

Si el Secret ya existe, lo conserva sin modificaciones. En caso contrario, genera tres valores aleatorios independientes de 32 bytes codificados en Base64 y crea:

- `db-password`: contraseña compartida por Odoo y PostgreSQL.
- `odoo.conf`: configuración con `addons_path`, `data_dir`, filtro de base `^odoo$`, listado de bases desactivado, contraseña de administración y secreto JWT.

El objeto se envía como JSON a `kubectl create -f -` por la entrada estándar. Las credenciales no se imprimen ni se guardan en archivos locales. El script requiere que el clúster y el namespace existan; no valida ni completa un Secret previo.

Desde la raíz del repositorio:

```bash
python3 scripts/prepare-secret.py
```

En Windows puede utilizarse `py -3 scripts/prepare-secret.py`.

## Sincronización con Argo CD

`bootstrap/application.yaml` declara la Application `sendtrack` en el namespace `argocd`. Lee la rama `main` de este repositorio, procesa el directorio `k8s/` y despliega en el namespace `sendtrack` del mismo clúster.

La sincronización automática habilita:

- `prune: true`: elimina recursos gestionados retirados de Git, salvo las excepciones configuradas.
- `selfHeal: true`: reconcilia cambios del clúster que diverjan del estado declarado.
- Hasta cinco reintentos de sincronización fallida.

Argo CD debe estar instalado previamente y disponer de acceso al repositorio HTTPS. `bootstrap/argocd-web.yaml` solo expone su servidor existente mediante NodePort; no instala Argo CD. El namespace `sendtrack` también debe crearse previamente: la Application no configura `CreateNamespace=true` y Kustomize no incluye un recurso Namespace.

Los cambios locales deben publicarse en `main` para que Argo CD los sincronice.

## Preparación del entorno

El repositorio no incluye un instalador completo. El orden de preparación es:

1. Disponer de Docker, k3d, kubectl y Python 3. La etiqueta de K3s configurada debe estar disponible y ser compatible con k3d.
2. Crear el clúster utilizando `bootstrap/cluster.yaml` como configuración de k3d.
3. Crear el namespace `sendtrack` y ejecutar `scripts/prepare-secret.py`.
4. Construir e importar en k3d las imágenes `sendtrack-odoo:2c0c20a` y `sendtrack-pricing:0a5b612`. Ambos Deployments utilizan `imagePullPolicy: Never`, por lo que las imágenes deben existir en el nodo. El código y la receta de construcción de pricing se obtienen fuera de este repositorio.
5. Instalar Argo CD, configurar su acceso a Git y aplicar su Application y el Service de acceso web. Como alternativa sin Argo CD, aplicar la composición con `kubectl --context k3d-sendtrack apply -k k8s/`.
6. Comprobar la disponibilidad de los cuatro Deployments, el enlace de los PVC y las rutas de Kong.

`bootstrap/cluster.yaml` es configuración de k3d. `k8s/kong-routes.yaml` es configuración de Kong. No deben aplicarse como recursos Kubernetes individuales. El punto de entrada para los recursos de aplicación es la composición Kustomize de `k8s/`.

## Operación

```bash
kubectl --context k3d-sendtrack -n sendtrack get deployments,pods,services,pvc
kubectl --context k3d-sendtrack -n sendtrack get events --sort-by=.metadata.creationTimestamp
kubectl --context k3d-sendtrack -n argocd get application sendtrack
kubectl --context k3d-sendtrack -n argocd describe application sendtrack
```

Para inspeccionar un pod, sustituir `NOMBRE_DEL_POD` por su nombre:

```bash
kubectl --context k3d-sendtrack -n sendtrack describe pod NOMBRE_DEL_POD
kubectl --context k3d-sendtrack -n sendtrack logs NOMBRE_DEL_POD --tail=100
```

Los fallos de arranque más relacionados con esta configuración son imágenes locales ausentes (`ErrImageNeverPull`), el Secret `odoo-local` ausente o incompleto y PVC pendientes de almacenamiento. Un pod `Running` con `READY 0/1` todavía no supera su comprobación de disponibilidad.

## Alcance

El despliegue cubre PostgreSQL, Odoo, pricing y Kong en un entorno local de un único nodo. No incluye frontend, Kafka, Receiver ni planificador de rutas. Tampoco incorpora construcción automática de imágenes, instalación de Argo CD, copias de seguridad ni alta disponibilidad. Los manifiestos no establecen reservas o límites de CPU y memoria.
