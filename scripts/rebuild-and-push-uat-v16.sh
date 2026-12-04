#!/bin/bash
# Build y push imagen UAT v16 (BarrioFarma Platform train).
# Gate Capa 2: tag == pin apps-uat-v16.json == BOM platform-releases.
#
# Uso:
#   cd frappe_docker
#   ./scripts/rebuild-and-push-uat-v16.sh 0.0.16-uat-v16

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$SCRIPT_DIR")"
TAG="${1:-}"
APPS_JSON="${APPS_JSON:-${ROOT_DIR}/apps-uat-v16.json}"

if [[ -z "$TAG" ]]; then
  echo "ERROR: falta tag. Ejemplo: $0 0.0.16-uat-v16" >&2
  exit 1
fi

export APPS_JSON
exec "${SCRIPT_DIR}/rebuild-and-push-uat.sh" "$TAG"
