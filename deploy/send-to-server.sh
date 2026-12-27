#!/usr/bin/env bash
# From the laptop (Git Bash): copies the backend to a server and starts it there.
#   deploy/send-to-server.sh ubuntu@1.2.3.4 ~/.ssh/key
# Run it again after any change to the backend.
set -euo pipefail
server=${1:?"user@address of the server"}
key=${2:?"path of the SSH key"}
cd "$(dirname "$0")/.."

on_server() { ssh -i "$key" -o StrictHostKeyChecking=accept-new -o ServerAliveInterval=30 "$server" "$@"; }

echo "Code and models (about 140 MB) ..."
tar -cz --exclude='__pycache__' --exclude='deploy/secrets' --exclude='deploy/.env' \
    backend/Dockerfile backend/Dockerfile.dockerignore backend/requirements-server.txt \
    backend/app backend/models_cache frontend/assets/quran/quran_full.json deploy \
  | on_server 'mkdir -p makharij/deploy/previous && cd makharij \
      && for f in Caddyfile docker-compose.yml; do [ ! -f "deploy/$f" ] || cp "deploy/$f" deploy/previous/; done \
      && rm -rf backend frontend && tar -xz'

# The two files that are never in git. Through SSH only, and never shown.
echo "Keys ..."
tar -c -C backend .env serviceAccountKey.json \
  | on_server 'cd makharij/deploy && sudo rm -rf secrets && (umask 077 && mkdir secrets && tar -x --no-same-permissions -C secrets && mv secrets/.env secrets/backend.env)'

on_server "SITE_ADDRESS='${SITE_ADDRESS:-}' bash makharij/deploy/setup-server.sh"
