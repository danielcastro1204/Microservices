# Microservices App — Kubernetes + Helm

Aplicación de microservicios (TODO app) desplegada en un clúster de **Kubernetes local (kubeadm)** mediante **Helm**, con tres estrategias de despliegue simultáneas (Rolling Update, Blue/Green y Canary), autoescalado (HPA + CronJob programado), stack de observabilidad completo (Prometheus + Grafana + Alertmanager + Zipkin), TLS con **cert-manager**, `NetworkPolicies` de segmentación por namespace y pruebas de carga con **k6**.

El código de aplicación es el clásico ["microservice-app-example"](https://github.com/bortizf/microservice-app-example) (arquitectura de referencia de microservicios), y sobre él se construye toda la capa de infraestructura, despliegue y operación de este repositorio.

---

## Tabla de contenidos

- [Arquitectura](#arquitectura)
- [Componentes de la aplicación](#componentes-de-la-aplicación)
- [Estructura del repositorio](#estructura-del-repositorio)
- [Requisitos previos](#requisitos-previos)
- [Despliegue rápido](#despliegue-rápido)
- [Configuración (`values.yaml`)](#configuración-valuesyaml)
- [Estrategias de despliegue](#estrategias-de-despliegue)
  - [Rolling Update](#1-rolling-update--backend)
  - [Blue/Green](#2-bluegreen--frontend)
  - [Canary](#3-canary--auth-api)
- [Autoescalado](#autoescalado)
- [Seguridad de red y TLS](#seguridad-de-red-y-tls)
- [Observabilidad](#observabilidad)
- [Pruebas de carga (k6)](#pruebas-de-carga-k6)
- [Scripts de operación](#scripts-de-operación)
- [Acceso a los servicios](#acceso-a-los-servicios)
- [Troubleshooting](#troubleshooting)
- [Licencia](#licencia)

---

## Arquitectura

El clúster se organiza en tres namespaces, cada uno aislado con `NetworkPolicies` (deny-all por defecto + reglas explícitas de permiso):

| Namespace | Contiene |
|---|---|
| `front` | `frontend` (Vue.js) en modo Blue/Green |
| `back`  | `auth-api` (+ canary), `todos-api`, `users-api`, `log-message-processor`, `zipkin` |
| `db`    | `redis` (cola de eventos + persistencia) |
| `monitoring` | Prometheus, Grafana, Alertmanager, node-exporter, kube-state-metrics |
| `cert-manager` | Gestión de certificados TLS |

Flujo de la aplicación:

1. El usuario se autentica contra **auth-api**, que genera un JWT.
2. El **frontend** consume **auth-api** y **todos-api** usando ese token.
3. **todos-api** gestiona los TODOs y publica eventos de creación/eliminación en una cola **Redis**.
4. **log-message-processor** consume esa cola y registra los eventos.
5. **users-api** expone perfiles de usuario y es consultado por auth-api para validar credenciales.
6. Todos los servicios instrumentan trazas distribuidas hacia **Zipkin**.

## Componentes de la aplicación

| Servicio | Lenguaje / Framework | Puerto | Descripción |
|---|---|---|---|
| [`frontend`](app/frontend) | Vue.js | 80 (nginx) | UI de la aplicación TODO |
| [`auth-api`](app/auth-api) | Go | 8000 | Autenticación y emisión de JWT |
| [`users-api`](app/users-api) | Java / Spring Boot | 8083 | Perfiles de usuario |
| [`todos-api`](app/todos-api) | Node.js | 8082 | CRUD de TODOs, publica eventos en Redis |
| [`log-message-processor`](app/log-message-processor) | Python | — | Worker que consume la cola de Redis |
| `redis` | — | 6379 | Cola de mensajes (`log_channel`) |
| `zipkin` | Java | 9411 | Trazado distribuido |

Cada microservicio tiene su propio Dockerfile en [`dockerfiles/`](dockerfiles) (builds multi-stage optimizados) y su propio README con detalle técnico dentro de [`app/`](app).

## Estructura del repositorio

```
.
├── start.sh                    # Punto de entrada rápido → llama a setup-local.sh
├── setup-local.sh              # Instala el clúster K8s local (kubeadm) y despliega todo
├── app/                        # Código fuente de los 5 microservicios
│   ├── frontend/
│   ├── auth-api/
│   ├── users-api/
│   ├── todos-api/
│   ├── log-message-processor/
│   └── arch-img/Microservices.png
├── dockerfiles/                # Dockerfile por servicio (build multi-stage)
│   ├── frontend/                (incluye nginx-seguridad.conf)
│   ├── auth-api/
│   ├── users-api/
│   ├── todos-api/
│   └── log-message-processor/
├── helm/
│   ├── microservices-app/      # Chart principal de la aplicación
│   │   ├── Chart.yaml
│   │   ├── values.yaml         # ÚNICA fuente de configuración
│   │   └── templates/
│   │       ├── namespaces.yaml
│   │       ├── frontend/        (Blue/Green, Service, Ingress)
│   │       ├── backend/         (auth-api + canary, todos-api, users-api, zipkin, HPA, CronJob)
│   │       ├── db/               (Redis + PVC)
│   │       ├── autoscaling/      (HorizontalPodAutoscaler)
│   │       ├── cert-manager/     (ClusterIssuer)
│   │       └── network-policies/
│   └── monitoring/             # Chart de observabilidad
│       ├── Chart.yaml
│       ├── values.yaml
│       └── templates/           (Prometheus, Grafana, Alertmanager, RBAC)
├── scripts/                     # Scripts de operación día a día
│   ├── deploy.sh
│   ├── blue-green-switch.sh
│   ├── canary-promote.sh
│   ├── canary-rollback.sh
│   ├── install-cert-manager.sh
│   ├── install-metrics-server.sh
│   └── run-k6.sh
└── k6/
    └── todo-load.js             # Test de carga (login + CRUD de TODOs)
```

## Requisitos previos

- Ubuntu 20.04/22.04 (VM o bare-metal), acceso `sudo`.
- Mínimo recomendado: 2 vCPU / 4 GB RAM (más si se despliega el stack de monitoreo).
- Conectividad a internet (para instalar containerd, Docker, kubeadm, Helm y descargar imágenes base).
- Puertos libres: `5000` (registry local), `6443` (API server), `30000-30100` (NodePorts).

`setup-local.sh` instala automáticamente todo lo necesario: `containerd`, `docker`, `kubeadm`/`kubelet`/`kubectl`, `helm`, el CNI **Flannel**, un **registry Docker local**, el `StorageClass` **local-path**, **cert-manager** y **metrics-server**.

## Despliegue rápido

### Primera vez (crea el clúster y despliega todo)

```bash
sudo bash setup-local.sh
```

Opciones disponibles:

| Opción | Descripción |
|---|---|
| `--skip-monitoring` | Omite Prometheus/Grafana/Alertmanager |
| `--helm-only` | Solo ejecuta Helm (asume que el clúster ya existe) |
| `--reset` | Destruye el clúster (`kubeadm reset`) y limpia todo para empezar de cero |

También puedes lanzarlo con:

```bash
bash start.sh
```

El script realiza, en orden, 16 pasos: verifica el código fuente en `app/` (lo clona si falta), configura `/etc/hosts`, deshabilita swap, prepara el kernel, instala containerd y Docker, levanta un registry local en `<IP-del-nodo>:5000`, instala las herramientas de Kubernetes y Helm, inicializa el clúster con `kubeadm init`, instala Flannel, quita el taint del nodo master, **construye y publica las 5 imágenes Docker** en el registry local, instala el `StorageClass`, `cert-manager` y `metrics-server`, y finalmente ejecuta `helm upgrade --install` sobre los dos charts (`microservices-app` y `monitoring`).

### Re-despliegue sobre un clúster ya existente

```bash
bash scripts/deploy.sh
```

| Opción | Descripción |
|---|---|
| `--skip-monitoring` | Omite el stack de monitoreo |
| `--dry-run` | Simula el despliegue (`helm upgrade --dry-run`) sin aplicar cambios |
| `--uninstall` | Elimina los releases Helm (`microservices-app` y `monitoring`) |

Este script valida los charts con `helm lint`, verifica/instala `cert-manager` y `metrics-server` si faltan, despliega ambos charts y muestra al final el estado de los pods y las URLs de acceso.

## Configuración (`values.yaml`)

Toda la configuración vive en **[`helm/microservices-app/values.yaml`](helm/microservices-app/values.yaml)** — es el único fichero que necesitas editar antes de desplegar. No hay archivos de entorno separados (dev/prod).

Parámetros más relevantes:

| Parámetro | Descripción |
|---|---|
| `registry.url` | URL del registry Docker (se reescribe automáticamente con la IP real del nodo al ejecutar `setup-local.sh`) |
| `images.*` | Repositorio, tag y `pullPolicy` de cada imagen |
| `rollingUpdate.maxSurge` / `maxUnavailable` | Parámetros de la estrategia Rolling Update |
| `blueGreen.activeVersion` | Versión activa del frontend (`blue` o `green`) |
| `canary.stableReplicas` / `canary.canaryReplicas` | Proporción de tráfico hacia el canary de `auth-api` |
| `autoscaling.enabled` | Activa/desactiva HPA en `auth-api`, `todos-api` y `frontend` |
| `cronScaling.enabled` | Activa el escalado programado por horario laboral |
| `certManager.issuerType` | `selfsigned` (entorno local) o `letsencrypt` (producción) |
| `ingress.host` | Dominio del frontend (por defecto `frontend.local`) |
| `networkPolicies.enabled` | Activa la segmentación de red entre namespaces |
| `secrets.jwtSecret` | Secreto usado para firmar los JWT (**cambiar en producción**) |

> ⚠️ `secrets.jwtSecret` se guarda en texto plano en `values.yaml` solo para fines de entorno local/formativo. En producción usa **Sealed Secrets**, **Vault** o **External Secrets Operator**.

## Estrategias de despliegue

El chart implementa tres estrategias distintas, cada una aplicada al servicio donde tiene más sentido:

### 1. Rolling Update — Backend

Aplicada a `users-api`, `todos-api` y a la versión estable de `auth-api`. Configurado con `maxSurge: 1` y `maxUnavailable: 0`, garantizando **cero downtime** durante cada actualización: nunca hay menos pods disponibles que el número de réplicas actual, y como máximo un pod extra se crea antes de retirar uno viejo.

### 2. Blue/Green — Frontend

Se despliegan **dos `Deployments` independientes** (`frontend-blue` y `frontend-green`), cada uno con su propio tag de imagen (`registry/frontend:blue` y `registry/frontend:latest` respectivamente). Un único `Service` enruta el tráfico según el label `version`, que apunta solo a la versión activa (`blueGreen.activeVersion`).

Cambiar de versión activa (sin downtime, revertible al instante):

```bash
bash scripts/blue-green-switch.sh green   # activar green
bash scripts/blue-green-switch.sh blue    # activar blue
bash scripts/blue-green-switch.sh status  # ver estado actual y pods listos
```

Internamente, el script valida que el deployment destino tenga todos sus pods `Ready` y luego hace `helm upgrade --reuse-values --set blueGreen.activeVersion=<color>`.

### 3. Canary — auth-api

`auth-api` (estable) y `auth-api-canary` **comparten el mismo `Service`** (mismo selector `app: auth-api`), por lo que el peso del tráfico es proporcional al número de réplicas de cada uno — sin necesidad de un service mesh tipo Istio:

```
peso_canary ≈ canaryReplicas / (stableReplicas + canaryReplicas)
```

Con los valores por defecto (`stableReplicas: 4`, `canaryReplicas: 1`) el canary recibe ~20% del tráfico.

```bash
# Promover el canary a estable (reemplaza la imagen estable por la del canary y escala el canary a 0)
bash scripts/canary-promote.sh --replicas 4 [--dry-run]

# Revertir el canary (lo escala a 0, deja la versión estable intacta)
bash scripts/canary-rollback.sh [--dry-run]
```

## Autoescalado

Dos mecanismos combinados, diseñados para no pelear entre sí:

- **HPA (`HorizontalPodAutoscaler`)**: activo en `auth-api`, `todos-api` y `frontend` cuando `autoscaling.enabled: true`. Escala por umbrales de CPU y memoria configurables (`cpuThreshold`, `memoryThreshold`) entre `minReplicas` y `maxReplicas`. Requiere **metrics-server** (instalado automáticamente).
- **CronJob de escalado programado**: dos `CronJobs` (`scaleUp` a las 08:00 lun–vie, `scaleDown` a las 22:00 todos los días) que **parchean el `minReplicas` del HPA** en lugar de escalar los `Deployments` directamente — así el HPA no revierte el cambio en el siguiente ciclo de reconciliación.

Cuando el autoescalado está activo, los `Deployments` correspondientes **no fijan `spec.replicas`**, para evitar que cada `helm upgrade` compita con las decisiones del HPA.

## Seguridad de red y TLS

- **NetworkPolicies**: política `default-deny-all` en cada namespace (`front`, `back`, `db`), con reglas explícitas de permiso solo para los flujos necesarios (p. ej. `frontend` → `auth-api`/`todos-api`, `todos-api`/`log-message-processor` → `redis`).
- **cert-manager**: gestiona el ciclo de vida de los certificados TLS. Soporta dos `ClusterIssuer`:
  - `selfsigned` (por defecto, para desarrollo local).
  - `letsencrypt` (para producción, requiere un dominio público y `certManager.letsencrypt.email`).
- **Ingress NGINX**: expone el frontend en `ingress.host` (por defecto `frontend.local`) con `ssl-redirect` forzado y `proxy-body-size` de 10m.
- **nginx-seguridad.conf**: configuración de nginx endurecida usada dentro del contenedor del frontend (ver [`dockerfiles/frontend/nginx-seguridad.conf`](dockerfiles/frontend/nginx-seguridad.conf)).

## Observabilidad

El chart `helm/monitoring` despliega un stack completo en el namespace `monitoring`:

| Componente | Imagen | Función |
|---|---|---|
| Prometheus | `prom/prometheus:v2.51.0` | Scraping de métricas (`front`, `back`, `db`) cada 15s, retención 7 días |
| Grafana | `grafana/grafana:10.4.0` | Dashboards (usuario/clave por defecto: `admin`/`admin`) |
| Alertmanager | `prom/alertmanager:v0.27.0` | Enrutamiento de alertas |
| node-exporter | `prom/node-exporter:v1.7.0` | Métricas de nodo |
| kube-state-metrics | `registry.k8s.io/kube-state-metrics` | Métricas del estado de objetos K8s |

Además, **Zipkin** (`openzipkin/zipkin:2.24`) recibe las trazas distribuidas de todos los microservicios instrumentados, disponible en el NodePort `30411`.

## Pruebas de carga (k6)

[`k6/todo-load.js`](k6/todo-load.js) simula un flujo completo de usuario: login → listar TODOs → crear TODO → borrar TODO, con umbrales de aceptación (`http_req_failed < 5%`, `p95 < 1200ms`).

```bash
bash scripts/run-k6.sh
# o personalizando parámetros:
BASE_URL=http://localhost:30080 VUS=30 DURATION=3m USERNAME=admin PASSWORD=admin \
  bash scripts/run-k6.sh
```

Se ejecuta mediante el contenedor oficial `grafana/k6:0.52.0`, sin necesidad de instalar k6 localmente.

## Scripts de operación

| Script | Propósito |
|---|---|
| `setup-local.sh` | Instalación completa del clúster + despliegue (primera vez) |
| `scripts/deploy.sh` | Re-despliegue / actualización de los charts Helm |
| `scripts/blue-green-switch.sh` | Cambiar la versión activa del frontend |
| `scripts/canary-promote.sh` | Promover el canary de `auth-api` a estable |
| `scripts/canary-rollback.sh` | Revertir el canary de `auth-api` |
| `scripts/install-cert-manager.sh` | Instalar cert-manager de forma idempotente |
| `scripts/install-metrics-server.sh` | Instalar metrics-server con el parche necesario para clústeres kubeadm locales |
| `scripts/run-k6.sh` | Ejecutar la prueba de carga k6 |

## Acceso a los servicios

Los NodePorts son fijos y se muestran con la IP real del nodo al final del despliegue:

| Servicio | URL |
|---|---|
| Aplicación (frontend) | `http://<IP-del-nodo>:30080` |
| Zipkin | `http://<IP-del-nodo>:30411` |
| Prometheus | `http://<IP-del-nodo>:30090` |
| Grafana | `http://<IP-del-nodo>:30030` (usuario: `admin`, clave: `admin`) |
| Alertmanager | `http://<IP-del-nodo>:30093` |

Si usas Ingress con TLS, la aplicación también estará disponible en `https://frontend.local` (añade la entrada correspondiente a tu `/etc/hosts` local si accedes desde fuera del nodo).

## Troubleshooting

- **Los pods no consiguen descargar las imágenes**: verifica que `registry.url` en `values.yaml` coincida con la IP real del nodo (`hostname -I`) y que containerd tenga configurado el `hosts.toml` correspondiente en `/etc/containerd/certs.d/`.
- **El HPA no escala**: confirma que `metrics-server` está `Running` (`kubectl -n kube-system get deploy metrics-server`) y que `kubectl top pods` devuelve datos.
- **Blue/Green no cambia el tráfico**: revisa que el deployment destino tenga `readyReplicas == replicas` (`bash scripts/blue-green-switch.sh status`).
- **Certificados no emitidos**: revisa los eventos del `Certificate` (`kubectl describe certificate frontend-tls -n front`) y que el `ClusterIssuer` correspondiente esté `Ready`.
- **Reiniciar todo desde cero**: `sudo bash setup-local.sh --reset`.

## Licencia

Este proyecto está bajo licencia **MIT** — ver [LICENSE](LICENSE) para detalles.

El código de los microservicios en [`app/`](app) mantiene su licencia original — ver [`app/LICENSE`](app/LICENSE).

La infraestructura de Kubernetes, Helm charts, scripts y configuración se distribuyen bajo licencia MIT.

## Contribuciones

¡Las contribuciones son bienvenidas! Por favor, consulta [CONTRIBUTING.md](CONTRIBUTING.md) para:
- Cómo reportar bugs
- Cómo proponer features
- Proceso de Pull Requests
- Estándares de código

Para reportar vulnerabilidades de seguridad, consulta [SECURITY.md](SECURITY.md).