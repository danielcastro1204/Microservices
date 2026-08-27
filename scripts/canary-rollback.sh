#!/bin/bash
# =============================================================================
# canary-rollback.sh — Revertir el canary de auth-api
#
# Flujo de rollback:
#   1. Escala el Deployment canary a 0 réplicas
#   2. Deja el Deployment estable sin cambios (versión previa)
#
# Uso:
#   bash scripts/canary-rollback.sh [--dry-run]
# =============================================================================
set -euo pipefail

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
BLUE='\033[0;34m'; CYAN='\033[0;36m'; NC='\033[0m'
info()    { echo -e "${BLUE}[INFO]${NC}  $*"; }
success() { echo -e "${GREEN}[OK]${NC}    $*"; }
warn()    { echo -e "${YELLOW}[WARN]${NC}  $*"; }
error()   { echo -e "${RED}[ERROR]${NC} $*"; exit 1; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$SCRIPT_DIR")"
CHART_APP="${ROOT_DIR}/helm/microservices-app"
RELEASE="microservices-app"
NS="back"
DRY_RUN="false"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run) DRY_RUN="true"; shift ;;
    --help|-h)
      echo "Uso: $0 [--dry-run]"
      exit 0 ;;
    *) error "Argumento desconocido: $1" ;;
  esac
done

echo ""
echo "╔══════════════════════════════════════════════════════════╗"
echo "║        Canary Rollback — Auth-API                        ║"
echo "╚══════════════════════════════════════════════════════════╝"
echo ""

# ─── Estado actual ──────────────────────────────────────────────────────────────
CANARY_IMAGE=$(kubectl -n "$NS" get deploy auth-api-canary \
  -o jsonpath='{.spec.template.spec.containers[0].image}' 2>/dev/null || echo "N/A")
STABLE_IMAGE=$(kubectl -n "$NS" get deploy auth-api \
  -o jsonpath='{.spec.template.spec.containers[0].image}' 2>/dev/null || echo "N/A")
CANARY_REPLICAS=$(kubectl -n "$NS" get deploy auth-api-canary \
  -o jsonpath='{.spec.replicas}' 2>/dev/null || echo "0")

echo "  Estado antes del rollback:"
echo "    Stable  : ${STABLE_IMAGE}"
echo "    Canary  : ${CANARY_IMAGE}  (${CANARY_REPLICAS} réplica(s))"
echo ""

if [ "$CANARY_REPLICAS" = "0" ]; then
  warn "El canary ya tiene 0 réplicas. No hay nada que revertir."
  exit 0
fi

if [ "$DRY_RUN" = "true" ]; then
  warn "[DRY-RUN] Ejecutaría:"
  echo "  helm upgrade ${RELEASE} ${CHART_APP} --reuse-values --set canary.canaryReplicas=0"
  exit 0
fi

read -rp "¿Hacer rollback del canary (escalar a 0)? [s/N] " CONFIRM
[[ "$CONFIRM" =~ ^[sS]$ ]] || { info "Operación cancelada."; exit 0; }

info "Escalando canary a 0 réplicas..."
helm upgrade "$RELEASE" "$CHART_APP" \
  --reuse-values \
  --set "canary.canaryReplicas=0" \
  --wait \
  --timeout 3m

echo ""
echo "  Estado después del rollback:"
kubectl -n "$NS" get deploy auth-api auth-api-canary \
  -o custom-columns="DEPLOYMENT:.metadata.name,READY:.status.readyReplicas,DESIRED:.spec.replicas,IMAGE:.spec.template.spec.containers[0].image"
echo ""
success "Rollback completado. El canary está escalado a 0."
echo ""
echo "  Todo el tráfico vuelve al Deployment estable: ${STABLE_IMAGE}"
echo ""
echo "  Para restaurar el canary:"
echo "    helm upgrade ${RELEASE} ${CHART_APP} --reuse-values --set canary.canaryReplicas=1"
