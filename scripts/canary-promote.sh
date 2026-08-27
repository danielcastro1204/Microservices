#!/bin/bash
# =============================================================================
# canary-promote.sh — Promover el canary de auth-api a versión estable
#
# Flujo de promoción:
#   1. Escala el canary a 0 réplicas
#   2. Actualiza la imagen del Deployment estable con la imagen del canary
#   3. Escala el Deployment estable al número de réplicas deseado
#
# Uso:
#   bash scripts/canary-promote.sh [--replicas 4] [--dry-run]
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
STABLE_REPLICAS=4
DRY_RUN="false"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --replicas) STABLE_REPLICAS="$2"; shift 2 ;;
    --dry-run)  DRY_RUN="true"; shift ;;
    --help|-h)
      echo "Uso: $0 [--replicas N] [--dry-run]"
      exit 0 ;;
    *) error "Argumento desconocido: $1" ;;
  esac
done

echo ""
echo "╔══════════════════════════════════════════════════════════╗"
echo "║        Canary Promote — Auth-API                         ║"
echo "╚══════════════════════════════════════════════════════════╝"

# ─── Estado actual ──────────────────────────────────────────────────────────────
CANARY_IMAGE=$(kubectl -n "$NS" get deploy auth-api-canary \
  -o jsonpath='{.spec.template.spec.containers[0].image}' 2>/dev/null || echo "")
STABLE_IMAGE=$(kubectl -n "$NS" get deploy auth-api \
  -o jsonpath='{.spec.template.spec.containers[0].image}' 2>/dev/null || echo "")
CANARY_READY=$(kubectl -n "$NS" get deploy auth-api-canary \
  -o jsonpath='{.status.readyReplicas}' 2>/dev/null || echo "0")

echo ""
echo "  Estado antes de la promoción:"
echo "    Stable  : ${STABLE_IMAGE}"
echo "    Canary  : ${CANARY_IMAGE}  (${CANARY_READY} pod(s) ready)"
echo ""

[ -z "$CANARY_IMAGE" ] && error "No se encontró el Deployment 'auth-api-canary' en namespace '${NS}'"

# Extraer solo el tag del canary
CANARY_TAG="${CANARY_IMAGE##*:}"
# Extraer el repositorio base (sin tag)
CANARY_REPO="${CANARY_IMAGE%:*}"

if [ "$DRY_RUN" = "true" ]; then
  warn "[DRY-RUN] Ejecutaría:"
  echo "  helm upgrade ${RELEASE} ${CHART_APP} \\"
  echo "    --reuse-values \\"
  echo "    --set images.authApi.tag=${CANARY_TAG} \\"
  echo "    --set canary.stableReplicas=${STABLE_REPLICAS} \\"
  echo "    --set canary.canaryReplicas=0"
  exit 0
fi

read -rp "¿Promover canary ('${CANARY_TAG}') a estable con ${STABLE_REPLICAS} réplicas? [s/N] " CONFIRM
[[ "$CONFIRM" =~ ^[sS]$ ]] || { info "Operación cancelada."; exit 0; }

info "Paso 1/3 — Escalando canary a 0..."
kubectl -n "$NS" scale deploy/auth-api-canary --replicas=0

info "Paso 2/3 — Actualizando imagen estable con tag '${CANARY_TAG}'..."
helm upgrade "$RELEASE" "$CHART_APP" \
  --reuse-values \
  --set "images.authApi.tag=${CANARY_TAG}" \
  --set "canary.stableReplicas=${STABLE_REPLICAS}" \
  --set "canary.canaryReplicas=0" \
  --wait \
  --timeout 5m

info "Paso 3/3 — Verificando rollout del Deployment estable..."
kubectl -n "$NS" rollout status deploy/auth-api --timeout=3m

echo ""
echo "  Estado después de la promoción:"
NEW_IMAGE=$(kubectl -n "$NS" get deploy auth-api \
  -o jsonpath='{.spec.template.spec.containers[0].image}' 2>/dev/null)
echo "    Stable (nuevo) : ${NEW_IMAGE}"
echo "    Réplicas       : ${STABLE_REPLICAS}"
echo ""
success "Canary promovido exitosamente a estable."
echo ""
echo "  Para hacer rollback de esta promoción:"
echo "    bash scripts/canary-rollback.sh"
