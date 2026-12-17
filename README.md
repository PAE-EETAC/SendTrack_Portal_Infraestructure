# SendTrack Portal Infrastructure

Este repositorio contiene el despliegue local de SendTrack sobre Kubernetes. El flujo usa k3d con K3s, Argo CD como reconciliador GitOps y Kong como entrada HTTP. Los servicios desplegados son PostgreSQL, Odoo con los módulos SendTrack, Pricing y Kong.

## Arquitectura local

```text
navegador o frontend
        |
        | http://127.0.0.1:8080
        v
      Kong
      |  \
      |   \-- /pricing/* -> Pricing :8000
      \------ /api/* ----> Odoo :8069 -> PostgreSQL :5432
```

El clúster `sendtrack` tiene un servidor K3s y usa el almacenamiento `local-path` para los volúmenes de PostgreSQL y Odoo. Kong publica el NodePort 30080, expuesto por k3d como `127.0.0.1:8080`. Argo CD se expone en `127.0.0.1:8443` mediante el NodePort 30443.

El repositorio de infraestructura solo contiene manifiestos y scripts. La imagen de Odoo se construye con el repositorio `PAE-EETAC/SendTrack-Odoo-Addons`. La imagen de Pricing se construye con `PAE-EETAC/SendTrack-Pricing-Service`. Las etiquetas de imagen incluyen el commit que se empaqueta. Odoo y Pricing usan `imagePullPolicy: Never`, por lo que las imágenes se importan en el nodo k3d antes de sincronizar Argo CD.

## Arranque completo en Windows

Requisitos previos

- Docker Desktop con el motor Linux activo.
- Git y PowerShell.
- Los repositorios de Pricing, Odoo y este repositorio dentro de la misma carpeta `PAE`.

Desde la raíz de este repositorio ejecuta

```powershell
.\start.ps1
```

El script descarga `k3d.exe` v5.9.0 si falta y verifica su SHA-256, crea o arranca el clúster, prepara el namespace `sendtrack`, conserva el Secret `odoo-local` si ya existe, instala Argo CD v3.6.7, construye las imágenes desde los commits indicados en los YAML, las importa en k3d, aplica la Application de Argo CD y espera a que quede `Synced` y `Healthy`. Al final ejecuta las pruebas HTTP.

El script deja el clúster y los servicios arrancados. Para detener el clúster conservando sus volúmenes usa `k3d cluster stop sendtrack`. Para volver a arrancarlo usa `k3d cluster start sendtrack` y ejecuta `.\start.ps1`.

## Verificación manual

```powershell
kubectl --context k3d-sendtrack get pods -n sendtrack
kubectl --context k3d-sendtrack -n argocd get application sendtrack
.\test.ps1
```

Las rutas de prueba son `GET /pricing/health`, `POST /pricing/shipment-prices/quotes` y `GET /api/openapi.json`, todas a través de `http://127.0.0.1:8080`.

La interfaz de Argo CD está en `https://127.0.0.1:8443`. La instalación local utiliza el certificado interno de Argo CD, por lo que el navegador mostrará un aviso de certificado. La contraseña inicial se obtiene con

```powershell
kubectl --context k3d-sendtrack -n argocd get secret argocd-initial-admin-secret -o jsonpath="{.data.password}" | %{ [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($_)) }
```

El usuario es `admin`.

## Estructura

- `bootstrap/cluster.yaml` define el clúster k3d.
- `bootstrap/application.yaml` registra la Application de Argo CD.
- `bootstrap/argocd-web.yaml` publica el panel de Argo CD.
- `k8s/` contiene los Deployments, Services, PVC y la configuración declarativa de Kong.
- `images/odoo.Dockerfile` empaqueta los módulos de Odoo.
- `scripts/prepare-secret.ps1` crea las credenciales locales de Odoo una sola vez.
- `scripts/build-images.ps1` empaqueta e importa las imágenes locales.
- `start.ps1` coordina el arranque completo.
- `test.ps1` prueba las rutas públicas de Kong.

## Persistencia y credenciales

Los datos de PostgreSQL y Odoo se guardan en PVC locales. Argo CD tiene configurado `Prune=false,Delete=false` para esos PVC. El Secret `odoo-local` se crea en el clúster y no se guarda en Git. El script de preparación conserva el Secret cuando ya existe.

El repositorio de backend legado no forma parte de este despliegue. El frontend se conecta al punto de entrada de Kong mediante `API_URL`, y Pricing se consume bajo el prefijo `/pricing`.
