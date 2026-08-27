#!/bin/bash
# =============================================================================
# deploy.sh — Re-despliegue con Helm (cluster ya existente)
#
# Uso:
#   bash scripts/deploy.sh                  # re-despliega app + monitoring
#   bash scripts/deploy.sh --skip-monitoring
#   bash scripts/deploy.sh --dry-run
#   bash scripts/deploy.sh --uninstall
# =============================================================================
set -euo pipefail

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
BLUE='\033[0;34m'; CYAN='\033[0;36m'; NC='\033[0m'
info()    { echo -e "${BLUE}[INFO]${NC}    $*"; }
success() { echo -e "${GREEN}[OK]${NC}      $*"; }
warn()    { echo -e "${YELLOW}[WARN]${NC}    $*"; }
error()   { echo -e "${RED}[ERROR]${NC}   $*"; exit 1; }
step()    { echo -e "\n${CYAN}══ $* ══${NC}"; }

SKIP_MONITORING="false"
DRY_RUN=""
UNINSTALL="false"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --skip-monitoring) SKIP_MONITORING="true"; shift ;;
    --dry-run)         DRY_RUN="--dry-run";    shift ;;
    --uninstall)       UNINSTALL="true";        shift ;;
    --help|-h)
      echo "Uso: bash scripts/deploy.sh [--skip-monitoring] [--dry-run] [--uninstall]"
      exit 0 ;;
    *) error "Argumento desconocido: $1. Usa --help." ;;
  esac
done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$SCRIPT_DIR")"
CHART_APP="${ROOT_DIR}/helm/microservices-app"
CHART_MON="${ROOT_DIR}/helm/monitoring"
HELM_VALUES="${CHART_APP}/values.yaml"

# ── Verificaciones ────────────────────────────────────────────────────────────
step "Verificando dependencias"
command -v helm    >/dev/null 2>&1 || error "helm no está instalado."
command -v kubectl >/dev/null 2>&1 || error "kubectl no está instalado."
helm version --short | grep -qE '^v3\.' || error "Se requiere Helm v3+"
success "helm $(helm version --short) disponible"

# ── Uninstall ─────────────────────────────────────────────────────────────────
if [ "$UNINSTALL" = "true" ]; then
  step "Desinstalando releases Helm"
  helm uninstall microservices-app 2>/dev/null && success "microservices-app desinstalado" || warn "microservices-app no estaba instalado"
  helm uninstall monitoring        2>/dev/null && success "monitoring desinstalado"        || warn "monitoring no estaba instalado"
  exit 0
fi

# ── Lint ──────────────────────────────────────────────────────────────────────
step "Validando charts"
helm lint "$CHART_APP" -f "$HELM_VALUES"              || error "Chart microservices-app inválido"
helm lint "$CHART_MON" -f "${CHART_MON}/values.yaml"  || error "Chart monitoring inválido"
success "Charts válidos"

# ── cert-manager y metrics-server ─────────────────────────────────────────────
step "Verificando cert-manager"
if ! kubectl get crd certificates.cert-manager.io >/dev/null 2>&1; then
  warn "cert-manager no instalado. Instalando..."
  bash "${SCRIPT_DIR}/install-cert-manager.sh"
else
  success "cert-manager ya instalado"
fi

step "Verificando metrics-server"
if ! kubectl -n kube-system get deploy metrics-server >/dev/null 2>&1; then
  warn "metrics-server no instalado. Instalando..."
  bash "${SCRIPT_DIR}/install-metrics-server.sh"
else
  success "metrics-server ya instalado"
fi

# ── Despliegue ────────────────────────────────────────────────────────────────
step "Desplegando microservices-app"
helm upgrade --install microservices-app "$CHART_APP" \
  -f "$HELM_VALUES" \
  --create-namespace \
  --wait \
  --timeout 10m \
  $DRY_RUN
[ -z "$DRY_RUN" ] && success "microservices-app desplegado" || info "Dry-run completado"

if [ "$SKIP_MONITORING" = "false" ]; then
  step "Desplegando monitoring stack"
  helm upgrade --install monitoring "$CHART_MON" \
    -f "${CHART_MON}/values.yaml" \
    --create-namespace \
    --wait \
    --timeout 10m \
    $DRY_RUN
  [ -z "$DRY_RUN" ] && success "Monitoring desplegado"
else
  warn "Monitoring omitido (--skip-monitoring)"
fi

# ── Resumen ───────────────────────────────────────────────────────────────────
if [ -z "$DRY_RUN" ]; then
  NODE_IP=$(kubectl get nodes -o jsonpath='{.items[0].status.addresses[?(@.type=="InternalIP")].address}' 2>/dev/null \
            || hostname -I | awk '{print $1}')

  step "Estado final"
  echo ""
  echo "┌─ Pods ───────────────────────────────────────────────────────┐"
  kubectl get pods -n front --no-headers 2>/dev/null | awk '{printf "│  %-60s│\n", "front/" $1 " — " $3}'
  kubectl get pods -n back  --no-headers 2>/dev/null | awk '{printf "│  %-60s│\n", "back/"  $1 " — " $3}'
  kubectl get pods -n db    --no-headers 2>/dev/null | awk '{printf "│  %-60s│\n", "db/"    $1 " — " $3}'
  echo "└──────────────────────────────────────────────────────────────┘"
  echo ""
  printf "  🌐  Aplicación → http://%s:30080\n"  "$NODE_IP"
  printf "  🔍  Zipkin     → http://%s:30411\n"  "$NODE_IP"
  if [ "$SKIP_MONITORING" = "false" ]; then
    printf "  📊  Prometheus → http://%s:30090\n"  "$NODE_IP"
    printf "  📈  Grafana    → http://%s:30030  (admin/admin)\n" "$NODE_IP"
    printf "  🔔  Alertmgr   → http://%s:30093\n"  "$NODE_IP"
  fi
  echo ""
  echo "  Helm releases:"
  helm list --all-namespaces
fi
