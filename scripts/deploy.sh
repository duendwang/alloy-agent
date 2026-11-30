#!/bin/bash
# Usage: deploy.sh <ssh-alias> [local]   ("local" = the Loki host itself, pushes over the internal docker network)
# Copies the repo files to ALLOY_DIR, writes .env (chmod 600) and starts Alloy as the docker user.
# Push credentials are read from LOKI_HOST_SSH:LOGGING_ENV_PATH and never printed.
#
# LOKI_HOST_SSH is required (environment or a local .env in this repo). Other deploy-time
# values default from the environment, a local .env, or the placeholders in .env.example.
set -euo pipefail

SRC=$(cd "$(dirname "$0")/.." && pwd)
if [ -f "$SRC/.env" ]; then
  set -a
  # shellcheck disable=SC1091
  . "$SRC/.env"
  set +a
fi

if [ "${1:-}" = "" ]; then
  echo "Usage: deploy.sh <ssh-alias> [local]" >&2
  echo "Set LOKI_HOST_SSH (SSH alias of the logging/Loki host) in the environment or $SRC/.env" >&2
  exit 1
fi

H=$1
MODE=${2:-remote}

: "${LOKI_HOST_SSH:?Set LOKI_HOST_SSH (SSH alias of the logging/Loki host) in the environment or $SRC/.env}"
LOGGING_ENV_PATH=${LOGGING_ENV_PATH:-/home/docker/docker/logging/.env}
ALLOY_DIR=${ALLOY_DIR:-/home/docker/docker/alloy}
LOKI_LOCAL_NETWORK=${LOKI_LOCAL_NETWORK:-logging_logging}
LOKI_LOCAL_URL=${LOKI_LOCAL_URL:-http://loki:3100/loki/api/v1/push}

CREDS=$(ssh "$LOKI_HOST_SSH" "sudo -n grep -E '^LOKI_PUSH_(USER|PASSWORD)=' '$LOGGING_ENV_PATH'; sudo -n grep -E '^GRAFANA_HOST=' '$LOGGING_ENV_PATH'")
GH=$(printf '%s\n' "$CREDS" | sed -n 's/^GRAFANA_HOST=//p')
scp -q "$SRC/docker-compose.yml" "$SRC/config.alloy" "$SRC/.env.example" "$SRC/.gitignore" "$SRC/README.md" "$H:/tmp/"
{
  printf '%s\n' "$CREDS" | grep -E '^LOKI_PUSH_(USER|PASSWORD)='
  printf 'HOST_NAME=%s\nGH=%s\nMODE=%s\nALLOY_DIR=%s\nLOKI_LOCAL_NETWORK=%s\nLOKI_LOCAL_URL=%s\n' \
    "$H" "$GH" "$MODE" "$ALLOY_DIR" "$LOKI_LOCAL_NETWORK" "$LOKI_LOCAL_URL"
} | ssh "$H" 'umask 077; cat > /tmp/alloy-vars'
scp -q "$SRC/scripts/remote-install.sh" "$H:/tmp/alloy-remote-install.sh"
ssh "$H" 'bash /tmp/alloy-remote-install.sh; rc=$?; rm -f /tmp/alloy-remote-install.sh /tmp/alloy-vars; exit $rc'
