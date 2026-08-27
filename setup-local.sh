#!/bin/bash
# =============================================================================
# setup-local.sh — Instalación del cluster K8s local + despliegue completo
#
# Uso:
#   sudo bash setup-local.sh                  # instalación + despliegue completo
#   sudo bash setup-local.sh --skip-monitoring  # sin Prometheus/Grafana/Alertmanager
#   sudo bash setup-local.sh --helm-only        # solo (re)despliega los charts Helm
#   sudo bash setup-local.sh --reset            # destruye el cluster y vuelve a empezar
# =============================================================================
set -euo pipefail

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
BLUE='\033[0;34m'; CYAN='\033[0;36m'; NC='\033[0m'
info()    { echo -e "${BLUE}[INFO]${NC}   $*"; }
success() { echo -e "${GREEN}[OK]${NC}     $*"; }
warn()    { echo -e "${YELLOW}[WARN]${NC}   $*"; }
error()   { echo -e "${RED}[ERROR]${NC}  $*"; exit 1; }
step()    {
  echo ""
  echo -e "${CYAN}══════════════════════════════════════════════════════${NC}"
  echo -e "${CYAN}  ▶  $*${NC}"
  echo -e "${CYAN}══════════════════════════════════════════════════════${NC}"
}

SKIP_MONITORING="false"; RESET="false"; HELM_ONLY="false"
for arg in "$@"; do
  case "$arg" in
    --skip-monitoring) SKIP_MONITORING="true" ;;
    --reset)           RESET="true" ;;
    --helm-only)       HELM_ONLY="true" ;;
    --help|-h)
      echo "Uso: sudo bash setup-local.sh [--skip-monitoring] [--reset] [--helm-only]"
      exit 0 ;;
    *) error "Argumento no reconocido: $arg. Usa --help." ;;
  esac
done

[ "$EUID" -ne 0 ] && error "Ejecuta con sudo:\n  sudo bash $0 $*"

KUBE_VERSION="1.28"
NODE_IP=$(hostname -I | awk '{print $1}')
REGISTRY="${NODE_IP}:5000"
POD_CIDR="10.244.0.0/16"
REAL_USER="${SUDO_USER:-$USER}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_SRC="${SCRIPT_DIR}/app"
DOCKERFILES="${SCRIPT_DIR}/dockerfiles"
HELM_APP="${SCRIPT_DIR}/helm/microservices-app"
HELM_MON="${SCRIPT_DIR}/helm/monitoring"
HELM_VALUES="${HELM_APP}/values.yaml"
export KUBECONFIG=/etc/kubernetes/admin.conf

echo ""
echo "╔══════════════════════════════════════════════════════════════╗"
echo "║      Microservices App — Setup K8s local con Helm            ║"
echo "╠══════════════════════════════════════════════════════════════╣"
printf "║  IP nodo:     %-47s║\n" "$NODE_IP"
printf "║  Registry:    %-47s║\n" "$REGISTRY"
printf "║  Monitoreo:   %-47s║\n" "$([ "$SKIP_MONITORING" = "true" ] && echo "desactivado" || echo "Prometheus + Grafana + Alertmanager")"
echo "╚══════════════════════════════════════════════════════════════╝"
echo ""

# ── RESET ────────────────────────────────────────────────────────────────────
if [ "$RESET" = "true" ]; then
  step "RESET — Destruyendo cluster existente"
  warn "Esto eliminará el cluster Kubernetes y todos sus datos."
  read -rp "¿Confirmar reset? [s/N] " CONFIRM
  [[ "$CONFIRM" =~ ^[sS]$ ]] || error "Reset cancelado."
  command -v helm >/dev/null 2>&1 && {
    helm uninstall microservices-app 2>/dev/null || true
    helm uninstall monitoring        2>/dev/null || true
    helm uninstall cert-manager -n cert-manager 2>/dev/null || true
  }
  kubeadm reset -f || true
  rm -rf /etc/cni/net.d /root/.kube
  [ "$REAL_USER" != "root" ] && rm -rf "$(getent passwd "$REAL_USER" | cut -d: -f6)/.kube"
  docker stop registry 2>/dev/null || true; docker rm registry 2>/dev/null || true
  iptables -F && iptables -t nat -F && iptables -t mangle -F && iptables -X || true
  success "Reset completado. Vuelve a ejecutar sin --reset."
  exit 0
fi

# ── Actualizar registry en values.yaml con la IP real del nodo ───────────────
# (El values.yaml usa 192.168.56.10 como placeholder; aquí lo sustituimos
#  por la IP real para que las imágenes empujen y se descarguen correctamente)
sed -i "s|192\.168\.56\.10:5000|${REGISTRY}|g" "$HELM_VALUES"
success "Registry actualizado a ${REGISTRY} en values.yaml"

# ── HELM-ONLY ────────────────────────────────────────────────────────────────
if [ "$HELM_ONLY" = "true" ]; then
  step "Modo --helm-only: solo despliegue Helm (cluster ya existente)"
  bash "${SCRIPT_DIR}/scripts/install-cert-manager.sh"
  bash "${SCRIPT_DIR}/scripts/install-metrics-server.sh"
  helm upgrade --install microservices-app "$HELM_APP" \
    -f "$HELM_VALUES" --create-namespace --wait --timeout 10m
  if [ "$SKIP_MONITORING" = "false" ]; then
    helm upgrade --install monitoring "$HELM_MON" \
      -f "${HELM_MON}/values.yaml" --create-namespace --wait --timeout 10m
  fi
  success "Despliegue Helm completado."; helm list --all-namespaces
  _print_banner; exit 0
fi

# ── PASOS DE INFRAESTRUCTURA ──────────────────────────────────────────────────

step "1/16 — Verificando código fuente"
if [ ! -d "${APP_SRC}" ]; then
  read -rp "¿Clonar desde GitHub ahora? [s/N] " CLONE
  [[ "$CLONE" =~ ^[sS]$ ]] || error "Crea app/ con el código fuente y vuelve a ejecutar."
  command -v git >/dev/null 2>&1 || apt-get install -y -qq git
  git clone https://github.com/bortizf/microservice-app-example "${APP_SRC}"
fi
for d in auth-api users-api todos-api log-message-processor frontend; do
  [ -d "${APP_SRC}/${d}" ] || error "Falta ${APP_SRC}/${d}."
done
success "Código fuente verificado"

step "2/16 — Configurando /etc/hosts"
grep -q "k8s-master" /etc/hosts || cat >> /etc/hosts << EOF
${NODE_IP}    k8s-master
${NODE_IP}    registry.local
${NODE_IP}    frontend.local
EOF
success "/etc/hosts actualizado"

step "3/16 — Deshabilitando swap"
swapoff -a; sed -i '/[[:space:]]swap[[:space:]]/d' /etc/fstab
success "Swap deshabilitado"

step "4/16 — Módulos de kernel y sysctl"
printf "overlay\nbr_netfilter\n" > /etc/modules-load.d/k8s.conf
modprobe overlay; modprobe br_netfilter
cat > /etc/sysctl.d/k8s.conf << EOF
net.bridge.bridge-nf-call-iptables  = 1
net.bridge.bridge-nf-call-ip6tables = 1
net.ipv4.ip_forward                 = 1
EOF
sysctl --system >/dev/null; success "Kernel configurado"

step "5/16 — Instalando containerd"
if ! command -v containerd >/dev/null 2>&1; then
  apt-get update -qq
  apt-get install -y -qq apt-transport-https ca-certificates curl gnupg lsb-release
  curl -fsSL https://download.docker.com/linux/ubuntu/gpg \
    | gpg --batch --yes --dearmor -o /usr/share/keyrings/docker-archive-keyring.gpg
  echo "deb [arch=amd64 signed-by=/usr/share/keyrings/docker-archive-keyring.gpg] \
https://download.docker.com/linux/ubuntu $(lsb_release -cs) stable" \
    > /etc/apt/sources.list.d/docker.list
  apt-get update -qq && apt-get install -y -qq containerd.io
fi
mkdir -p /etc/containerd
containerd config default > /etc/containerd/config.toml
sed -i 's/SystemdCgroup = false/SystemdCgroup = true/' /etc/containerd/config.toml
mkdir -p "/etc/containerd/certs.d/${REGISTRY}"
printf "server = \"http://${REGISTRY}\"\n[host.\"http://${REGISTRY}\"]\n  capabilities = [\"pull\",\"resolve\",\"push\"]\n  skip_verify = true\n" \
  > "/etc/containerd/certs.d/${REGISTRY}/hosts.toml"
grep -q 'config_path = ""' /etc/containerd/config.toml && \
  sed -i 's|config_path = ""|config_path = "/etc/containerd/certs.d"|' /etc/containerd/config.toml
systemctl restart containerd && systemctl enable containerd
success "containerd configurado"

step "6/16 — Instalando Docker Engine"
if ! command -v docker >/dev/null 2>&1; then
  apt-get install -y -qq docker-ce docker-ce-cli
fi
cat > /etc/docker/daemon.json << EOF
{"insecure-registries":["${REGISTRY}","127.0.0.1:5000"],"exec-opts":["native.cgroupdriver=systemd"],"log-driver":"json-file","log-opts":{"max-size":"100m"},"storage-driver":"overlay2"}
EOF
systemctl restart docker && systemctl enable docker
[ "$REAL_USER" != "root" ] && usermod -aG docker "$REAL_USER"
success "Docker configurado"

step "7/16 — Registro Docker local (${REGISTRY})"
docker ps --format '{{.Names}}' | grep -q "^registry$" || \
  { docker ps -a --format '{{.Names}}' | grep -q "^registry$" && docker start registry; } || \
  docker run -d --name registry --restart=always -p 5000:5000 \
    -v /var/lib/registry:/var/lib/registry registry:2
RETRIES=20
until curl -sf "http://${REGISTRY}/v2/_catalog" >/dev/null || [ $RETRIES -eq 0 ]; do
  sleep 3; ((RETRIES--))
done
[ $RETRIES -gt 0 ] || error "El registro local no respondió."
success "Registro local activo en ${REGISTRY}"

step "8/16 — Instalando kubeadm, kubelet, kubectl (v${KUBE_VERSION})"
if ! command -v kubeadm >/dev/null 2>&1; then
  curl -fsSL "https://pkgs.k8s.io/core:/stable:/v${KUBE_VERSION}/deb/Release.key" \
    | gpg --batch --yes --dearmor -o /usr/share/keyrings/kubernetes-archive-keyring.gpg
  echo "deb [signed-by=/usr/share/keyrings/kubernetes-archive-keyring.gpg] \
https://pkgs.k8s.io/core:/stable:/v${KUBE_VERSION}/deb/ /" \
    > /etc/apt/sources.list.d/kubernetes.list
  apt-get update -qq && apt-get install -y -qq kubelet kubeadm kubectl
  apt-mark hold kubelet kubeadm kubectl
fi
echo "KUBELET_EXTRA_ARGS=--node-ip=${NODE_IP}" > /etc/default/kubelet
systemctl daemon-reload; success "k8s tools instalados"

step "9/16 — Instalando Helm v3"
command -v helm >/dev/null 2>&1 || \
  curl -fsSL https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | bash
success "Helm $(helm version --short) disponible"

step "10/16 — Inicializando cluster Kubernetes"
kubectl --kubeconfig=/etc/kubernetes/admin.conf get nodes >/dev/null 2>&1 && \
  warn "El cluster ya existe. Saltando kubeadm init." || \
  kubeadm init \
    --apiserver-advertise-address="${NODE_IP}" \
    --apiserver-cert-extra-sans="${NODE_IP},localhost,127.0.0.1,frontend.local" \
    --pod-network-cidr="${POD_CIDR}" \
    --node-name=k8s-master \
    --ignore-preflight-errors=NumCPU,Mem
success "Cluster inicializado"

step "11/16 — Configurando kubectl"
mkdir -p /root/.kube && cp /etc/kubernetes/admin.conf /root/.kube/config
if [ "$REAL_USER" != "root" ]; then
  UH=$(getent passwd "$REAL_USER" | cut -d: -f6)
  mkdir -p "${UH}/.kube"
  cp /etc/kubernetes/admin.conf "${UH}/.kube/config"
  chown "${REAL_USER}:${REAL_USER}" "${UH}/.kube/config"
fi
success "kubectl configurado"

step "12/16 — Instalando CNI Flannel"
kubectl get daemonset -n kube-flannel kube-flannel-ds >/dev/null 2>&1 || \
  kubectl apply -f \
    https://github.com/flannel-io/flannel/releases/download/v0.24.2/kube-flannel.yml
success "Flannel instalado"

step "13/16 — Habilitando scheduling en nodo master"
kubectl taint nodes --all node-role.kubernetes.io/control-plane- 2>/dev/null || true
kubectl taint nodes --all node-role.kubernetes.io/master-        2>/dev/null || true
success "Nodo master sin taints"

step "14/16 — Esperando nodo Ready"
RETRIES=36
until kubectl get nodes | grep -q " Ready" || [ $RETRIES -eq 0 ]; do
  info "Esperando nodo Ready... (${RETRIES})"; sleep 5; ((RETRIES--))
done
kubectl get nodes; success "Nodo master listo"

step "15/16 — Construyendo y subiendo imágenes Docker"
_build_and_push() {
  local name="$1" df="$2" ctx="$3"; shift 3
  docker build -t "${REGISTRY}/${name}:latest" -f "${df}" "$@" "${ctx}"
  docker push "${REGISTRY}/${name}:latest"
  [ "$name" = "frontend" ] && {
    docker tag  "${REGISTRY}/${name}:latest" "${REGISTRY}/${name}:blue"
    docker push "${REGISTRY}/${name}:blue"
  }
  [ "$name" = "auth-api" ] && {
    docker tag  "${REGISTRY}/${name}:latest" "${REGISTRY}/${name}:canary"
    docker push "${REGISTRY}/${name}:canary"
  }
  success "${name} listo en ${REGISTRY}"
}

AUTH_API_ADDR="http://auth-api.back.svc.cluster.local:8000"
TODOS_API_ADDR="http://todos-api.back.svc.cluster.local:8082"
NGINX_CONF="${DOCKERFILES}/frontend/nginx-seguridad.conf"

_build_and_push auth-api              "${DOCKERFILES}/auth-api/Dockerfile"              "${APP_SRC}/auth-api"
_build_and_push users-api             "${DOCKERFILES}/users-api/Dockerfile"             "${APP_SRC}/users-api"
_build_and_push todos-api             "${DOCKERFILES}/todos-api/Dockerfile"             "${APP_SRC}/todos-api"
_build_and_push log-message-processor "${DOCKERFILES}/log-message-processor/Dockerfile" "${APP_SRC}/log-message-processor"
cp "${NGINX_CONF}" "${APP_SRC}/frontend/nginx.conf"
_build_and_push frontend "${DOCKERFILES}/frontend/Dockerfile" "${APP_SRC}/frontend" \
  --build-arg AUTH_API_ADDRESS="${AUTH_API_ADDR}" \
  --build-arg TODOS_API_ADDRESS="${TODOS_API_ADDR}"
rm -f "${APP_SRC}/frontend/nginx.conf"

step "16/16 — Instalando StorageClass, cert-manager y desplegando con Helm"
# StorageClass local-path (para PersistentVolumes en entorno local)
kubectl apply -f \
  https://raw.githubusercontent.com/rancher/local-path-provisioner/master/deploy/local-path-storage.yaml
kubectl patch storageclass local-path \
  -p '{"metadata":{"annotations":{"storageclass.kubernetes.io/is-default-class":"true"}}}'
success "StorageClass local-path configurada"

bash "${SCRIPT_DIR}/scripts/install-cert-manager.sh"
bash "${SCRIPT_DIR}/scripts/install-metrics-server.sh"
success "cert-manager y metrics-server instalados"

helm lint "${HELM_APP}" -f "$HELM_VALUES" || error "Chart microservices-app inválido"
helm upgrade --install microservices-app "${HELM_APP}" \
  -f "$HELM_VALUES" --create-namespace --wait --timeout 10m
success "microservices-app desplegado"

if [ "$SKIP_MONITORING" = "false" ]; then
  helm lint "${HELM_MON}" || error "Chart monitoring inválido"
  helm upgrade --install monitoring "${HELM_MON}" \
    -f "${HELM_MON}/values.yaml" --create-namespace --wait --timeout 10m
  success "Stack de monitoreo desplegado"
fi

# ── BANNER FINAL ─────────────────────────────────────────────────────────────
echo ""
echo "╔══════════════════════════════════════════════════════════════╗"
echo "║  ✅  CLUSTER LISTO                                           ║"
echo "╠══════════════════════════════════════════════════════════════╣"
echo "║                                                              ║"
printf "║  🌐  Aplicación → http://%-36s║\n" "${NODE_IP}:30080"
printf "║  🔍  Zipkin     → http://%-36s║\n" "${NODE_IP}:30411"
[ "$SKIP_MONITORING" = "false" ] && {
printf "║  📊  Prometheus → http://%-36s║\n" "${NODE_IP}:30090"
printf "║  📈  Grafana    → http://%-36s║\n" "${NODE_IP}:30030  (admin/admin)"
printf "║  🔔  Alertmgr   → http://%-36s║\n" "${NODE_IP}:30093"
}
echo "║                                                              ║"
echo "║  🔄  Estrategias de despliegue activas:                      ║"
echo "║      • Rolling Update  — todos los servicios de backend      ║"
echo "║      • Blue/Green      — frontend  (activo: green)           ║"
echo "║      • Canary          — auth-api  (~20% canary)             ║"
echo "║                                                              ║"
echo "║  🔧  Scripts de operación:                                   ║"
echo "║      bash scripts/blue-green-switch.sh blue|green|status     ║"
echo "║      bash scripts/canary-promote.sh                          ║"
echo "║      bash scripts/canary-rollback.sh                         ║"
echo "║      bash scripts/deploy.sh   (re-despliegue Helm)           ║"
echo "║                                                              ║"
echo "╚══════════════════════════════════════════════════════════════╝"
echo ""
