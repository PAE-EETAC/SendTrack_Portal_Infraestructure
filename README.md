# SendTrack Portal Infrastructure

Infraestructura declarativa para desplegar el portal SendTrack en un clúster Kubernetes local. Utiliza **k3d** para ejecutar **K3s** sobre Docker, **Kustomize** para componer los recursos y **Argo CD** para sincronizar el despliegue desde Git.

El repositorio contiene la configuración de infraestructura y la receta de construcción de la imagen de Odoo. El código de las aplicaciones se mantiene en repositorios independientes. La creación del clúster, la preparación de imágenes y credenciales y el despliegue son etapas separadas.

## 1. Conceptos básicos

| Concepto | Explicación |
| --- | --- |
| Imagen | Paquete con el programa y sus dependencias, por ejemplo `postgres:15`. |
| Contenedor | Ejecución de una imagen. |
| Pod | Unidad que Kubernetes programa en un nodo. Contiene uno o varios contenedores que comparten red y pueden compartir volúmenes. |
| Nodo | Máquina que ejecuta los pods. Aquí es un contenedor Docker que ejecuta K3s. |
| Clúster | Conjunto de nodos y componentes que gestionan Kubernetes. |
| Deployment | Declara una aplicación y cuántas réplicas queremos. Gestiona ReplicaSets, que crean y reemplazan pods. |
| Service | Dirección estable para acceder a pods seleccionados por etiquetas. No es un contenedor ni un microservicio de negocio. |
| Namespace | Separación lógica de recursos dentro de un clúster. La aplicación usa `sendtrack`; Argo CD usa `argocd`. |
| ConfigMap | Configuración no secreta, como las rutas de Kong. |
| Secret | Objeto para credenciales y configuración sensible. No hay que subir sus valores a Git. |
| PVC | Petición de almacenamiento persistente, para que los datos no dependan de la vida del pod. |
| Kustomize | Compone manifiestos y genera configuración a partir de `kustomization.yaml`. |
| Argo CD | Controlador que compara Git con el clúster y aplica el estado declarado. |

Un microservicio es una aplicación con una responsabilidad concreta y desplegable de forma independiente, como calcular precios. El contenedor ejecuta ese software; el pod aloja el contenedor. Un mismo microservicio puede tener tres réplicas en tres pods. Un pod también puede tener un contenedor principal y otro auxiliar, pero agrupar varios microservicios independientes en un pod los obliga a desplegarse y escalar juntos.

En este repositorio cada Deployment declara un único contenedor por pod y `replicas: 1`. Los módulos `sendtrack_api` y `logistics_companies` se copian dentro de la misma imagen de Odoo: no tienen pods propios ni se despliegan de forma independiente.

## 2. Arquitectura

```text
Ordenador
└── Docker
    └── Clúster k3d «sendtrack» (K3s)
        └── 1 nodo servidor, 0 nodos agentes
            ├── namespace sendtrack
            │   ├── Deployment kong     → ReplicaSet → Pod [contenedor Kong]
            │   ├── Deployment odoo     → ReplicaSet → Pod [contenedor Odoo + módulos]
            │   ├── Deployment pricing  → ReplicaSet → Pod [contenedor pricing]
            │   └── Deployment postgres → ReplicaSet → Pod [contenedor PostgreSQL]
            ├── namespace argocd → componentes de Argo CD, si se instalan
            └── otros componentes internos de Kubernetes
```

El nodo servidor también puede ejecutar las aplicaciones; `agents: 0` no implica cero pods. En Docker Desktop o `docker ps` se ven principalmente los contenedores de infraestructura de k3d. Los pods se consultan mediante la API de Kubernetes con `kubectl`.

Se esperan **cuatro pods de aplicación en estado estable**, si todos los requisitos están preparados. No son cuatro pods totales del clúster: habrá componentes internos y, si está instalado, Argo CD. Durante actualizaciones o fallos el número puede variar. Los nombres incluirán sufijos, por ejemplo `pricing-<replicaset>-<pod>`.

Flujo de peticiones:

```text
Cliente → http://127.0.0.1:8080
        → mapeo de k3d → NodePort 30080 → Service kong:8000 → Pod Kong
            ├── /api/auth, /api/shipments, /api/invoices,
            │   /api/tickets, /api/docs, /api/openapi.json
            │       → Service odoo:8069 → Pod Odoo → Service postgres:5432 → Pod PostgreSQL
            └── /pricing → Service pricing:8000 → Pod pricing
```

Kong conserva el prefijo `/api` para Odoo y elimina `/pricing` al reenviar a pricing. No publica toda la interfaz web de Odoo. El puerto `8443` se mapea al NodePort `30443` del Service de Argo CD; ese Service requiere que Argo CD ya esté instalado. Estos mapeos no prueban por sí solos que los destinos estén disponibles.

## 3. Organización del repositorio

| Archivo | Función |
| --- | --- |
| `bootstrap/cluster.yaml` | Configuración de k3d: un servidor K3s, API local en 6550, puertos y contexto. No es un manifiesto que se aplique con `kubectl apply`. |
| `bootstrap/application.yaml` | Application de Argo CD: sigue `main`, procesa `k8s/` y despliega en `sendtrack`. Requiere Argo CD y su CRD. |
| `bootstrap/argocd-web.yaml` | Expone el servidor existente de Argo CD. No instala Argo CD. |
| `k8s/kustomization.yaml` | Agrupa los cuatro componentes, asigna namespace y genera el ConfigMap de Kong. |
| `k8s/kong-routes.yaml` | Configuración declarativa de Kong; no es un objeto Kubernetes independiente. |
| `k8s/kong.yaml` | Deployment y Service NodePort de Kong. |
| `k8s/odoo.yaml` | Deployment, Service y PVC de Odoo. |
| `k8s/postgres.yaml` | Deployment, Service y PVC de PostgreSQL. |
| `k8s/pricing.yaml` | Deployment y Service de pricing. |
| `images/odoo.Dockerfile` | Construye Odoo con los módulos; el contexto de construcción debe ser el repositorio `SendTrack-Odoo-Addons`. |
| `scripts/prepare-secret.py` | Script Python 3 que crea `odoo-local` si no existe, usando explícitamente `k3d-sendtrack`. No crea el namespace ni el clúster. |

Este despliegue no incluye manifiestos para el frontend, Kafka, Receiver ni el planificador de rutas. No debe confundirse con los despliegues Docker Compose de otros repositorios del proyecto: ejecutar Compose crea contenedores Docker, pero no crea pods Kubernetes.

### Lectura de los manifiestos

Los archivos YAML describen el estado que Kubernetes debe mantener. `apiVersion` identifica la API del recurso, `kind` su tipo, `metadata` su nombre y etiquetas, y `spec` su configuración. El separador `---` permite declarar varios recursos en un mismo archivo.

En cada Deployment, `spec.replicas: 1` solicita una instancia. `selector.matchLabels` identifica los pods gestionados y coincide con las etiquetas de `template.metadata.labels`. La sección `template.spec.containers` define la imagen, puertos, variables de entorno y comprobaciones del contenedor. Kubernetes crea los pods a partir de esa plantilla y los reemplaza cuando es necesario.

Los Services seleccionan pods mediante las etiquetas `app`. Odoo, pricing y PostgreSQL usan Services internos de tipo ClusterIP por defecto. Kong utiliza NodePort para recibir tráfico a través del puerto publicado por k3d. Declarar `containerPort` documenta el puerto del contenedor; no lo publica por sí solo en el equipo anfitrión.

Kustomize añade el namespace `sendtrack` y genera el ConfigMap de rutas a partir de `kong-routes.yaml`. Por defecto, su nombre incorpora un hash del contenido y las referencias se actualizan en los recursos compuestos. Kong monta ese ConfigMap en `/config` y carga `/config/kong.yaml`. Funciona sin base de datos propia y mantiene desactivadas sus interfaces de administración.

Odoo obtiene la contraseña de PostgreSQL de la clave `db-password` del Secret `odoo-local`; PostgreSQL utiliza la misma clave. El archivo `odoo.conf` del Secret se monta en `/etc/odoo/odoo.conf`. El script Python genera contraseñas aleatorias y configura el directorio de módulos, la base de datos permitida y el secreto JWT. Odoo arranca con argumentos para inicializar `sendtrack_api` y `logistics_companies` en la base `odoo`.

Los PVC se montan en `/var/lib/odoo` y `/var/lib/postgresql/data`. Ambos Deployments utilizan la estrategia `Recreate`: al actualizarse, se retiran los pods anteriores antes de crear los nuevos, lo que puede provocar una interrupción del servicio. Kong y pricing utilizan la estrategia predeterminada de actualización progresiva.

Cada aplicación define una readinessProbe: PostgreSQL utiliza `pg_isready`; Odoo consulta `/api/openapi.json`; pricing consulta `/health`; y Kong consulta `/status/ready` en su puerto interno 8100. Estas comprobaciones determinan cuándo un pod puede recibir tráfico a través de su Service.

## 4. Configuración y dependencias del despliegue

### Contexto y namespace

La configuración de kubeconfig en `bootstrap/cluster.yaml` es:

```yaml
kubeconfig:
  updateDefaultKubeconfig: true
  switchCurrentContext: false
```

k3d se configura para actualizar el kubeconfig **sin seleccionar automáticamente ese clúster**. Un `kubectl get pods` puede consultar otro clúster. Además, sin `-n sendtrack`, consulta el namespace del contexto, normalmente `default`.

Para consultar el contexto y los recursos de un clúster existente:

```bash
kubectl config current-context
kubectl config get-contexts
kubectl --context k3d-sendtrack get namespaces
kubectl --context k3d-sendtrack get pods -A
kubectl --context k3d-sendtrack -n sendtrack get deployments,replicasets,pods,services,pvc
```

Si no existe el contexto, falta crear/configurar el clúster o usar el kubeconfig adecuado. Si hay error de conexión, no significa que haya cero pods: significa que no se ha podido consultar el servidor.

### Controlador de despliegue y acceso a Git

Crear el clúster proporciona Kubernetes. No crea automáticamente los cuatro Deployments. Tampoco basta con crear el Service `argocd-local`: un Service no instala el servidor ni genera pods.

Argo CD debe estar instalado, poder leer el repositorio y tener creada la Application `sendtrack`. Si el repositorio es privado, el acceso SSH del equipo anfitrión no da acceso automáticamente a Argo CD, cuya Application usa una URL HTTPS.

### Creación del namespace

No hay un objeto `Namespace` en los manifiestos y la Application no configura `CreateNamespace=true`. `namespace: sendtrack` en Kustomize asigna el destino, pero no crea el namespace. Debe existir antes de crear el Secret y desplegar los recursos; de lo contrario, la sincronización puede fallar sin crear los pods de aplicación.

### Imágenes, credenciales y almacenamiento

| Síntoma | Qué revisar en este repositorio |
| --- | --- |
| `ErrImageNeverPull` | Odoo y pricing usan `imagePullPolicy: Never`: las imágenes exactas deben estar cargadas en el nodo de k3d. Tenerlas solo en Docker del ordenador no basta. |
| `ErrImagePull` / `ImagePullBackOff` | Acceso al registro y existencia de la etiqueta, para imágenes que sí se descargan. |
| `CreateContainerConfigError` o errores de montaje | Puede faltar `odoo-local`, alguna clave del Secret o su volumen. |
| `Pending` | Recursos del nodo, eventos y PVC sin enlazar; hace falta almacenamiento disponible. |
| `CrashLoopBackOff` | Logs del contenedor: configuración, dependencias, módulos o conexión de Odoo a PostgreSQL. |
| `Running` con `READY 0/1` | El contenedor se ejecuta pero no supera su readinessProbe. No equivale a estar disponible. |

Las imágenes locales exigidas son `sendtrack-odoo:2c0c20a` y `sendtrack-pricing:0a5b612`. El repositorio incluye el Dockerfile de Odoo, pero no el código ni el Dockerfile de pricing, ni un proceso que construya o importe ambas automáticamente.

La imagen del nodo está fijada a `rancher/k3s:v1.36.6-k3s1`. La etiqueta debe estar disponible en el registro y ser compatible con la versión de k3d utilizada. Si no se puede descargar esa etiqueta, falla la creación del clúster antes del despliegue de aplicaciones; no hay que atribuir ese fallo al namespace.

## 5. Operación y diagnóstico

Los siguientes comandos consultan nodos, sincronización, pods, eventos y almacenamiento de un clúster existente:

```bash
kubectl --context k3d-sendtrack get nodes
kubectl --context k3d-sendtrack -n argocd get application sendtrack
kubectl --context k3d-sendtrack -n argocd describe application sendtrack
kubectl --context k3d-sendtrack -n sendtrack get pods -o wide
kubectl --context k3d-sendtrack -n sendtrack get events --sort-by=.metadata.creationTimestamp
kubectl --context k3d-sendtrack -n sendtrack get pvc
```

Para un pod concreto, sustituir `NOMBRE_DEL_POD` por el nombre devuelto:

```bash
kubectl --context k3d-sendtrack -n sendtrack describe pod NOMBRE_DEL_POD
kubectl --context k3d-sendtrack -n sendtrack logs NOMBRE_DEL_POD --tail=100
kubectl --context k3d-sendtrack -n sendtrack logs NOMBRE_DEL_POD --previous --tail=100
```

`--previous` sirve si hubo una ejecución anterior del contenedor. No mostrar ni publicar el contenido del Secret para diagnosticar estos problemas.

Interpretación: sin Deployments hay que revisar el despliegue/sincronización; con Deployments pero sin pods, revisar ReplicaSets y eventos; con pods fallidos, revisar el estado concreto. Si solo aparecen pods de `kube-system` o `argocd`, Kubernetes existe pero la aplicación puede no estar desplegada.

## 6. Preparación y despliegue

El despliegue requiere preparar los siguientes componentes en orden. El repositorio no incluye un instalador que automatice todo el proceso:

1. Disponer de Docker, k3d y kubectl compatibles; Python 3 si se utiliza el script del Secret (sin paquetes adicionales). Comprobar la etiqueta de K3s configurada.
2. Crear el clúster con la configuración de `bootstrap/cluster.yaml`, mediante k3d, y seleccionar explícitamente el contexto correcto en las operaciones.
3. Crear el namespace `sendtrack` y preparar `odoo-local` con el script. Requiere que la API del clúster esté accesible. El script conserva un Secret existente; no repara claves que falten.
   Desde la raíz del repositorio, ejecutar:

   ```bash
   python3 scripts/prepare-secret.py
   ```

   En Windows puede utilizarse `py -3 scripts/prepare-secret.py`. El script requiere `kubectl` en el PATH y utiliza el contexto `k3d-sendtrack` y el namespace `sendtrack`. No muestra los valores generados ni guarda credenciales en archivos locales.

4. Construir las imágenes de Odoo y pricing desde sus repositorios y versiones correspondientes e importarlas al clúster k3d con las etiquetas exactas de los Deployments. Para pricing hace falta obtener su fuente y receta de construcción fuera de este repositorio.
5. Elegir un método: instalar y configurar Argo CD y crear su Application, o aplicar manualmente la composición Kustomize de `k8s/`. La aplicación manual no necesita Argo CD. No usar `kubectl apply -f k8s/` como sustituto de Kustomize: allí hay archivos de configuración que no son recursos Kubernetes.
6. Consultar los pods en `sendtrack` y comprobar readiness y rutas HTTP. Argo CD expone su interfaz mediante el Service de bootstrap solo si está instalado.

En el método GitOps, Argo CD procesa `k8s/` desde `main`. Una modificación local no llega al clúster hasta estar en esa revisión remota y sincronizarse. `selfHeal: true` puede revertir cambios manuales divergentes, y `prune: true` elimina recursos gestionados retirados de Git. Los PVC llevan anotaciones para evitar su poda/eliminación por Argo CD; eso no sustituye una copia de seguridad.

## 7. Alcance y límites

Es un entorno local de un solo nodo. No proporciona alta disponibilidad. PostgreSQL y Odoo tienen almacenamiento solicitado de 2 Gi y 1 Gi; no es RAM reservada. Los manifiestos no establecen requests/limits de CPU y memoria, por lo que este repositorio no garantiza un consumo acotado del ordenador. Las readinessProbes comprueban disponibilidad; no son livenessProbes que reinicien el proceso si deja de responder.

Usar Kubernetes tampoco convierte automáticamente todo el software en microservicios: aquí se separan gateway, Odoo, pricing y base de datos en workloads distintos, mientras los módulos de Odoo siguen formando parte de una misma aplicación.

## Documentación oficial

- [Pods](https://kubernetes.io/docs/concepts/workloads/pods/)
- [Deployments](https://kubernetes.io/docs/concepts/workloads/controllers/deployment/)
- [Namespaces](https://kubernetes.io/docs/concepts/overview/working-with-objects/namespaces/)
- [Importar imágenes en k3d](https://k3d.io/stable/usage/commands/k3d_image_import/)
- [Opciones de sincronización de Argo CD y creación de namespaces](https://argo-cd.readthedocs.io/en/stable/user-guide/sync-options/)
