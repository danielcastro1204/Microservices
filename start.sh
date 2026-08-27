#!/bin/bash
# ============================================================
# start.sh
# Lanzador rápido del despliegue local segmentado
# ============================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "${SCRIPT_DIR}"

chmod +x setup-local.sh scripts/*.sh

echo ""
echo "╔══════════════════════════════════════════════════════════╗"
echo "║   Microservice App — Deploy local segmentado             ║"
echo "╚══════════════════════════════════════════════════════════╝"
echo ""
echo "Este script ejecuta setup-local.sh con perfil seguridad."
echo ""

sudo bash "${SCRIPT_DIR}/setup-local.sh" "$@"
