#!/bin/bash
# =============================================================================
# install-cert-manager.sh — Instala cert-manager vía Helm
# =============================================================================
set -euo pipefail

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; NC='\033[0m'
info()    { echo -e "${BLUE}[INFO]${NC}    $*"; }
success() { echo -e "${GREEN}[OK]${NC}      $*"; }
warn()    { echo -e "${YELLOW}[WARN]${NC}    $*"; }
error()   { echo -e "${RED}[ERROR]${NC}   $*"; exit 1; }

CERT_MANAGER_VERSION="${1:-v1.14.5}"

echo ""
echo "╔══════════════════════════════════════════════════════════╗"
echo "║        Instalando cert-manager ${CERT_MANAGER_VERSION}              ║"
echo "╚══════════════════════════════════════════════════════════╝"
echo ""

command -v helm    >/dev/null 2>&1 || error "helm no está instalado"
command -v kubectl >/dev/null 2>&1 || error "kubectl no está instalado"

# Verificar si ya está instalado
if kubectl get crd certificates.cert-manager.io >/dev/null 2>&1; then
  INSTALLED=$(kubectl -n cert-manager get deploy cert-manager \
    -o jsonpath='{.metadata.labels.app\.kubernetes\.io/version}' 2>/dev/null || echo "desconocida")
  warn "cert-manager ya está instalado (versión: ${INSTALLED}). Omitiendo."
  exit 0
fi

info "Agregando repo jetstack..."
helm repo add jetstack https://charts.jetstack.io --force-update
helm repo update jetstack

info "Instalando cert-manager ${CERT_MANAGER_VERSION}..."
helm upgrade --install cert-manager jetstack/cert-manager \
  --namespace cert-manager \
  --create-namespace \
  --version "${CERT_MANAGER_VERSION}" \
  --set installCRDs=true \
  --set global.leaderElection.namespace=cert-manager \
  --wait \
  --timeout 5m

info "Esperando que los pods de cert-manager estén listos..."
kubectl -n cert-manager wait \
  --for=condition=Ready pod \
  --selector=app.kubernetes.io/instance=cert-manager \
  --timeout=120s

echo ""
success "cert-manager ${CERT_MANAGER_VERSION} instalado correctamente."
echo ""
echo "  Pods en cert-manager:"
kubectl -n cert-manager get pods
echo ""
echo "  CRDs disponibles:"
kubectl get crd | grep cert-manager | awk '{print "    -", $1}'
echo ""
echo "  Los ClusterIssuers (selfsigned + letsencrypt) se crean"
echo "  automáticamente al desplegar el chart microservices-app."
