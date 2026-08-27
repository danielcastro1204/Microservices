#!/bin/bash
# ============================================================
# run-k6.sh
# Ejecuta pruebas de carga k6 usando contenedor oficial
# Uso:
#   BASE_URL=http://localhost:30080 VUS=30 DURATION=3m ./scripts/run-k6.sh
# ============================================================
set -euxo pipefail

BASE_URL="${BASE_URL:-http://localhost:30080}"
VUS="${VUS:-20}"
DURATION="${DURATION:-2m}"
USERNAME="${USERNAME:-admin}"
PASSWORD="${PASSWORD:-admin}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
K6_DIR="${ROOT_DIR}/k6"

[ -f "${K6_DIR}/todo-load.js" ] || {
  echo "ERROR: No se encontró ${K6_DIR}/todo-load.js"
  exit 1
}

echo ">>> Ejecutando k6 contra ${BASE_URL}"
docker run --rm \
  -e BASE_URL="${BASE_URL}" \
  -e VUS="${VUS}" \
  -e DURATION="${DURATION}" \
  -e USERNAME="${USERNAME}" \
  -e PASSWORD="${PASSWORD}" \
  -v "${K6_DIR}:/scripts" \
  grafana/k6:0.52.0 run /scripts/todo-load.js

echo ">>> run-k6.sh COMPLETADO"
