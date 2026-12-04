#!/usr/bin/env bash
# Gate Capa 2: tag de imagen == pin barriofarma_app en manifest == BOM Capa 3.
# No consulta el registry ni el __version__ dentro de la imagen (defense-in-depth post-build).
#
# Uso:
#   ./scripts/check-capa2-gate.sh --from-bom
#   ./scripts/check-capa2-gate.sh --env uat --image-tag 0.0.16-uat-v16
#   ./scripts/check-capa2-gate.sh --env prod --image-tag 0.0.16-prod-v16
#
# Override:
#   BOM_JSON, APPS_JSON, SKIP_DEV_COPY_CHECK=1

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$SCRIPT_DIR")"
BOM_JSON="${BOM_JSON:-${ROOT_DIR}/platform-releases/1.0.0.json}"

FROM_BOM=0
ENV_NAME=""
IMAGE_TAG=""

usage() {
  echo "Uso: $0 --from-bom | --env uat|prod --image-tag <semver>-<uat|prod>-v16" >&2
  exit 2
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --from-bom)
      FROM_BOM=1
      shift
      ;;
    --env)
      ENV_NAME="${2:-}"
      shift 2
      ;;
    --image-tag)
      IMAGE_TAG="${2:-}"
      shift 2
      ;;
    -h|--help)
      usage
      ;;
    *)
      echo "ERROR: argumento desconocido: $1" >&2
      usage
      ;;
  esac
done

if [[ ! -f "$BOM_JSON" ]]; then
  echo "ERROR: BOM no encontrado: $BOM_JSON" >&2
  exit 1
fi

python3 - "$ROOT_DIR" "$BOM_JSON" "$FROM_BOM" "$ENV_NAME" "$IMAGE_TAG" "${SKIP_DEV_COPY_CHECK:-0}" <<'PY'
import json
import os
import sys

root, bom_path, from_bom, env_name, image_tag, skip_dev = sys.argv[1:7]
from_bom = from_bom == "1"
skip_dev = skip_dev == "1"

with open(bom_path, encoding="utf-8") as fh:
    bom = json.load(fh)

errors = []


def pin_for(manifest, repo_substr):
    for entry in manifest:
        url = entry.get("url") or ""
        if repo_substr in url:
            return entry.get("branch")
    return None


def check_pair(env, tag):
    prefix = f"{env}:"
    if not tag:
        errors.append(f"{prefix} image tag vacio")
        return

    parts = tag.rsplit("-", 2)
    if len(parts) != 3 or parts[2] != "v16" or parts[1] not in ("uat", "prod"):
        errors.append(
            f"{prefix} tag '{tag}' no coincide con {{semver}}-{{uat|prod}}-v16"
        )
        return

    semver, tag_env, _ = parts
    if tag_env != env:
        errors.append(f"{prefix} tag env '{tag_env}' != --env '{env}'")
        return

    manifest_name = f"apps-{env}-v16.json"
    manifest_path = os.path.join(root, manifest_name)
    if not os.path.isfile(manifest_path):
        errors.append(f"{prefix} manifest ausente: {manifest_path}")
        return

    with open(manifest_path, encoding="utf-8") as fh:
        manifest = json.load(fh)

    app_pin = pin_for(manifest, "barriofarma_app")
    pagos_pin = pin_for(manifest, "pagosbf")
    expected_app = f"v{semver}"
    if app_pin != expected_app:
        errors.append(
            f"{prefix} pin barriofarma_app '{app_pin}' != tag git '{expected_app}'"
        )

    train = (bom.get("release_train") or {}).get(env)
    if train != tag:
        errors.append(f"{prefix} BOM release_train.{env}='{train}' != '{tag}'")

    comp_app = (bom.get("components") or {}).get("barriofarma_app") or {}
    if comp_app.get("git_tag") != expected_app:
        errors.append(
            f"{prefix} BOM barriofarma_app.git_tag="
            f"'{comp_app.get('git_tag')}' != '{expected_app}'"
        )
    if comp_app.get("version") != semver:
        errors.append(
            f"{prefix} BOM barriofarma_app.version="
            f"'{comp_app.get('version')}' != '{semver}'"
        )

    comp_pagos = (bom.get("components") or {}).get("pagosbf") or {}
    if pagos_pin and comp_pagos.get("git_tag") != pagos_pin:
        errors.append(
            f"{prefix} BOM pagosbf.git_tag='{comp_pagos.get('git_tag')}' "
            f"!= pin manifest '{pagos_pin}'"
        )

    image = (bom.get("images") or {}).get(env) or ""
    suffix = f":{tag}"
    if not image.endswith(suffix):
        errors.append(f"{prefix} BOM images.{env}='{image}' no termina en '{suffix}'")

    declared = (bom.get("manifests") or {}).get(env)
    if declared != manifest_name:
        errors.append(
            f"{prefix} BOM manifests.{env}='{declared}' != '{manifest_name}'"
        )

    if not skip_dev:
        dev_copy = os.path.join(root, "development", manifest_name)
        if os.path.isfile(dev_copy):
            with open(manifest_path, encoding="utf-8") as fh:
                root_raw = fh.read()
            with open(dev_copy, encoding="utf-8") as fh:
                dev_raw = fh.read()
            if root_raw != dev_raw:
                errors.append(
                    f"{prefix} {manifest_name} != development/{manifest_name} "
                    "(split-brain)"
                )


if from_bom:
    trains = bom.get("release_train") or {}
    if not trains.get("uat") or not trains.get("prod"):
        errors.append("BOM release_train.uat/prod incompleto")
    else:
        check_pair("uat", trains["uat"])
        check_pair("prod", trains["prod"])
else:
    if env_name not in ("uat", "prod"):
        errors.append("--env debe ser uat o prod")
    else:
        check_pair(env_name, image_tag)

if errors:
    print("GATE CAPA 2 FAIL")
    for err in errors:
        print(f"  - {err}")
    sys.exit(1)

print("GATE CAPA 2 OK")
if from_bom:
    trains = bom.get("release_train") or {}
    print(f"  uat:  {trains.get('uat')}")
    print(f"  prod: {trains.get('prod')}")
else:
    print(f"  {env_name}: {image_tag}")
PY
