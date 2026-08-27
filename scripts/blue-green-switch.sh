#!/bin/bash
# =============================================================================
# blue-green-switch.sh — Cambiar la versión activa del frontend (Blue/Green)
#
# Uso:
#   bash scripts/blue-green-switch.sh blue
#   bash scripts/blue-green-switch.sh green
#   bash scripts/blue-green-switch.sh status
# =============================================================================
set -euo pipefail

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
BLUE_C='\033[0;34m'; CYAN='\033[0;36m'; NC='\033[0m'
info()    { echo -e "${BLUE_C}[INFO]${NC}  $*"; }
success() { echo -e "${GREEN}[OK]${NC}    $*"; }
warn()    { echo -e "${YELLOW}[WARN]${NC}  $*"; }
error()   { echo -e "${RED}[ERROR]${NC} $*"; exit 1; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$SCRIPT_DIR")"
CHART_APP="${ROOT_DIR}/helm/microservices-app"
NS_FRONT="front"
RELEASE="microservices-app"

TARGET="${1:-}"

# ─── Funciones ─────────────────────────────────────────────────────────────────
show_status() {
  echo ""
  echo "╔══════════════════════════════════════════════════════════╗"
  echo "║          Blue/Green — Estado actual del Frontend         ║"
  echo "╚══════════════════════════════════════════════════════════╝"
  echo ""

  # Versión activa según el Service
  ACTIVE=$(kubectl -n "$NS_FRONT" get svc frontend -o jsonpath='{.spec.selector.version}' 2>/dev/null || echo "desconocido")
  echo "  Versión activa en el Service: ${CYAN}${ACTIVE}${NC}"
  echo ""

  # Estado de los Deployments
  echo "  Deployments:"
  for COLOR in blue green; do
    READY=$(kubectl -n "$NS_FRONT" get deploy "frontend-${COLOR}" \
      -o jsonpath='{.status.readyReplicas}' 2>/dev/null || echo "0")
    DESIRED=$(kubectl -n "$NS_FRONT" get deploy "frontend-${COLOR}" \
      -o jsonpath='{.spec.replicas}' 2>/dev/null || echo "0")
    TAG=$(kubectl -n "$NS_FRONT" get deploy "frontend-${COLOR}" \
      -o jsonpath='{.spec.template.spec.containers[0].image}' 2>/dev/null || echo "N/A")

    if [ "$COLOR" = "$ACTIVE" ]; then
      echo -e "    ${GREEN}▶ frontend-${COLOR}${NC}  [${READY}/${DESIRED} pods ready]  imagen: ${TAG}  ← ACTIVO"
    else
      echo -e "    ${YELLOW}  frontend-${COLOR}${NC}  [${READY}/${DESIRED} pods ready]  imagen: ${TAG}"
    fi
  done
  echo ""
}

pre_flight_check() {
  command -v helm   >/dev/null 2>&1 || error "helm no está instalado"
  command -v kubectl >/dev/null 2>&1 || error "kubectl no está instalado"
  helm status "$RELEASE" >/dev/null 2>&1 || error "Release '${RELEASE}' no encontrado. Ejecuta scripts/deploy.sh primero."
}

switch_to() {
  local TARGET_COLOR="$1"
  local OTHER_COLOR
  [ "$TARGET_COLOR" = "blue" ] && OTHER_COLOR="green" || OTHER_COLOR="blue"

  echo ""
  echo "╔══════════════════════════════════════════════════════════╗"
  echo "║    Blue/Green — Cambiando tráfico a: ${TARGET_COLOR^^}              ║"
  echo "╚══════════════════════════════════════════════════════════╝"
  echo ""

  # Verificar que el Deployment destino está listo
  info "Verificando que frontend-${TARGET_COLOR} está listo..."
  READY=$(kubectl -n "$NS_FRONT" get deploy "frontend-${TARGET_COLOR}" \
    -o jsonpath='{.status.readyReplicas}' 2>/dev/null || echo "0")
  DESIRED=$(kubectl -n "$NS_FRONT" get deploy "frontend-${TARGET_COLOR}" \
    -o jsonpath='{.spec.replicas}' 2>/dev/null || echo "0")

  if [ "$READY" != "$DESIRED" ] || [ "$DESIRED" = "0" ]; then
    warn "frontend-${TARGET_COLOR} tiene ${READY}/${DESIRED} pods ready."
    read -rp "¿Continuar de todas formas? [s/N] " CONFIRM
    [[ "$CONFIRM" =~ ^[sS]$ ]] || { info "Operación cancelada."; exit 0; }
  else
    success "frontend-${TARGET_COLOR} está listo (${READY}/${DESIRED} pods)"
  fi

  # Cambiar el selector del Service vía Helm upgrade
  info "Actualizando el Service para apuntar a '${TARGET_COLOR}'..."
  helm upgrade "$RELEASE" "$CHART_APP" \
    --reuse-values \
    --set "blueGreen.activeVersion=${TARGET_COLOR}" \
    --wait \
    --timeout 3m

  success "Tráfico redirigido a '${TARGET_COLOR}' exitosamente"
  echo ""
  echo "  Para verificar:"
  echo "    kubectl -n ${NS_FRONT} get svc frontend -o jsonpath='{.spec.selector}'"
  echo ""
  echo "  Para hacer rollback:"
  echo "    bash scripts/blue-green-switch.sh ${OTHER_COLOR}"
  echo ""

  show_status
}

# ─── Main ──────────────────────────────────────────────────────────────────────
pre_flight_check

case "$TARGET" in
  blue|green)
    switch_to "$TARGET"
    ;;
  status|"")
    show_status
    ;;
  *)
    error "Uso: $0 [blue|green|status]"
    ;;
esac
