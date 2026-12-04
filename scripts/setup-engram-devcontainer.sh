#!/usr/bin/env bash
# Engram CLI for the devcontainer. The SQLite lives on the named volume
# engram-data, mounted at /home/frappe/.engram. Cloud sync is opt-in.
set -euo pipefail

ENGRAM_DATA_DIR="${ENGRAM_DATA_DIR:-/home/frappe/.engram}"
ENGRAM_PROJECT="${ENGRAM_PROJECT:-barriofarma}"
ENGRAM_VERSION="${ENGRAM_VERSION:-3.7.2}"
# never: do not import the JSON backup (default). always: manual reseed.
# auto: import only when the DB is missing or empty.
ENGRAM_RESTORE="${ENGRAM_RESTORE:-never}"
ENGRAM_BACKUP="${ENGRAM_BACKUP:-/workspace/development/barriofarma-engram-backup.json}"
ENGRAM_BIN_DIR="${HOME}/.local/bin"
ENGRAM_MCP_CWD="${ENGRAM_MCP_CWD:-/workspace}"
CURSOR_MCP_JSON="${CURSOR_MCP_JSON:-${HOME}/.cursor/mcp.json}"

log() {
  printf '[setup-engram] %s\n' "$*"
}

engram_version_installed() {
  local bin="$1"
  local raw
  raw="$("${bin}" version 2>/dev/null || "${bin}" --version 2>/dev/null || true)"
  printf '%s\n' "${raw}" | awk '{print $NF; exit}'
}

install_engram_binary() {
  local bin="${ENGRAM_BIN_DIR}/engram"
  mkdir -p "${ENGRAM_BIN_DIR}"
  if [ -x "${bin}" ]; then
    local current
    current="$(engram_version_installed "${bin}")"
    if [ "${current}" = "${ENGRAM_VERSION}" ]; then
      log "engram ${ENGRAM_VERSION} already installed: ${bin}"
      return 0
    fi
    log "replacing engram ${current:-unknown} with v${ENGRAM_VERSION}"
  else
    log "installing engram v${ENGRAM_VERSION} to ${ENGRAM_BIN_DIR}"
  fi

  tmp_dir="$(mktemp -d)"
  trap 'rm -rf "${tmp_dir}"' RETURN

  curl -fsSL \
    "https://github.com/Gentleman-Programming/engram/releases/download/v${ENGRAM_VERSION}/engram_${ENGRAM_VERSION}_linux_amd64.tar.gz" \
    | tar xz -C "${tmp_dir}" engram

  install -m 0755 "${tmp_dir}/engram" "${bin}"
  trap - RETURN
  log "installed $(engram_version_installed "${bin}")"
}

ensure_path() {
  export PATH="${ENGRAM_BIN_DIR}:${PATH}"
  if [ -f "${HOME}/.bashrc" ] && ! grep -qF '$HOME/.local/bin' "${HOME}/.bashrc"; then
    echo 'export PATH="$HOME/.local/bin:$PATH"' >> "${HOME}/.bashrc"
  fi
}

observation_count() {
  engram stats 2>/dev/null | awk '/Observations:/ {print $2; exit}' || echo 0
}

should_import_backup() {
  case "${ENGRAM_RESTORE}" in
    never)
      return 1
      ;;
    always)
      return 0
      ;;
    auto)
      if [ ! -f "${ENGRAM_DATA_DIR}/engram.db" ]; then
        return 0
      fi
      local count
      count="$(observation_count)"
      if [ "${count:-0}" -eq 0 ] 2>/dev/null; then
        return 0
      fi
      return 1
      ;;
    *)
      log "unknown ENGRAM_RESTORE=${ENGRAM_RESTORE}; expected auto|never|always"
      return 1
      ;;
  esac
}

import_backup_if_needed() {
  if ! should_import_backup; then
    log "skip import (ENGRAM_RESTORE=${ENGRAM_RESTORE}, db=${ENGRAM_DATA_DIR}/engram.db)"
    engram stats 2>/dev/null || true
    return 0
  fi

  if [ ! -f "${ENGRAM_BACKUP}" ]; then
    log "backup not found: ${ENGRAM_BACKUP} (skip import)"
    return 0
  fi

  log "importing Engram backup from ${ENGRAM_BACKUP}"
  engram import "${ENGRAM_BACKUP}"
  log "import complete; active project for MCP: ${ENGRAM_PROJECT}"
  engram stats 2>/dev/null || true
}

write_cursor_mcp_config() {
  local engram_bin="${ENGRAM_BIN_DIR}/engram"
  if [ ! -x "${engram_bin}" ] && command -v engram >/dev/null 2>&1; then
    engram_bin="$(command -v engram)"
  fi

  mkdir -p "$(dirname "${CURSOR_MCP_JSON}")"

  local cloud_env=""
  if [ -n "${ENGRAM_CLOUD_SERVER:-}" ]; then
    cloud_env+=$'\n        "ENGRAM_CLOUD_SERVER": "'"${ENGRAM_CLOUD_SERVER}"'",'
  fi
  if [ -n "${ENGRAM_CLOUD_TOKEN:-}" ]; then
    cloud_env+=$'\n        "ENGRAM_CLOUD_TOKEN": "'"${ENGRAM_CLOUD_TOKEN}"'",'
  fi
  if [ -n "${ENGRAM_CLOUD_AUTOSYNC:-}" ]; then
    cloud_env+=$'\n        "ENGRAM_CLOUD_AUTOSYNC": "'"${ENGRAM_CLOUD_AUTOSYNC}"'",'
  fi

  if [ -n "${ENGRAM_CLOUD_SERVER:-}" ]; then
    log "writing Cursor MCP config with cloud server set; token is not logged"
  else
    log "writing Cursor MCP config without cloud server"
  fi
  log "Cursor MCP path: ${CURSOR_MCP_JSON}"
  cat > "${CURSOR_MCP_JSON}" <<EOF
{
  "mcpServers": {
    "engram": {
      "command": "${engram_bin}",
      "args": ["mcp", "--tools=agent"],
      "cwd": "${ENGRAM_MCP_CWD}",
      "env": {${cloud_env}
        "ENGRAM_DATA_DIR": "${ENGRAM_DATA_DIR}",
        "ENGRAM_PROJECT": "${ENGRAM_PROJECT}"
      }
    }
  }
}
EOF
  chmod 600 "${CURSOR_MCP_JSON}" 2>/dev/null || true
  log "Cursor MCP engram -> ${engram_bin} (reload MCP in IDE after rebuild)"
}

main() {
  mkdir -p "${ENGRAM_DATA_DIR}"
  export ENGRAM_DATA_DIR ENGRAM_PROJECT

  install_engram_binary
  ensure_path

  log "ENGRAM_DATA_DIR=${ENGRAM_DATA_DIR}"
  log "ENGRAM_PROJECT=${ENGRAM_PROJECT}"
  if [ -n "${ENGRAM_CLOUD_SERVER:-}" ]; then
    log "ENGRAM_CLOUD_SERVER is set"
  else
    log "ENGRAM_CLOUD_SERVER unset; local SQLite only"
  fi

  write_cursor_mcp_config
  import_backup_if_needed
}

main "$@"
