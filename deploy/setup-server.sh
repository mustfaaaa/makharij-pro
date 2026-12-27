#!/usr/bin/env bash
# Runs on a new Ubuntu 24.04 server (Oracle, Azure or AWS) and can be run again for an update.
# deploy/send-to-server.sh copies the files there and starts it.
set -euo pipefail
cd "$(dirname "$0")"

for f in secrets/backend.env secrets/serviceAccountKey.json; do
  sudo test -s "$f" || { echo "Missing deploy/$f" >&2; exit 1; }
done

if ! command -v docker >/dev/null || ! docker compose version >/dev/null 2>&1; then
  sudo apt-get update -q
  sudo DEBIAN_FRONTEND=noninteractive apt-get install -yq docker.io docker-compose-v2
fi

# Room to build in when the server has little memory.
if [ "$(swapon --noheadings | wc -l)" -eq 0 ]; then
  sudo fallocate -l 2G /swapfile && sudo chmod 600 /swapfile
  sudo mkswap /swapfile >/dev/null && sudo swapon /swapfile
  echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab >/dev/null
fi

# Oracle's Ubuntu refuses everything but SSH in its own firewall. The provider's
# firewall (security list, network security group) must allow 80 and 443 as well.
if sudo iptables -C INPUT -j REJECT --reject-with icmp-host-prohibited 2>/dev/null; then
  for port in 80 443; do
    sudo iptables -C INPUT -p tcp --dport "$port" -j ACCEPT 2>/dev/null \
      || sudo iptables -I INPUT 1 -p tcp --dport "$port" -j ACCEPT
  done
  if command -v netfilter-persistent >/dev/null; then sudo netfilter-persistent save >/dev/null; fi
fi

# Only the backend's own user (10001 in the Dockerfile) can read the keys.
sudo chown -R 10001 secrets
sudo chmod 500 secrets
sudo chmod 400 secrets/backend.env secrets/serviceAccountKey.json

# A name for the certificate: SITE_ADDRESS=api.example.com, or one made from the server's address.
if [ -n "${SITE_ADDRESS:-}" ]; then
  echo "SITE_ADDRESS=$SITE_ADDRESS" > .env
elif [ ! -s .env ]; then
  ip=$(curl -4fsS --max-time 15 https://checkip.amazonaws.com)
  echo "SITE_ADDRESS=${ip//./-}.sslip.io" > .env
fi

# Whether the backend answers with all of its models, through Caddy as the app reaches it.
# It also starts without its models, and then checks no recitation: that is not a working server.
working() {
  local health
  for _ in $(seq 60); do
    if health=$(curl -fsS --max-time 8 --resolve "$SITE_ADDRESS:443:127.0.0.1" "https://$SITE_ADDRESS/health" 2>/dev/null); then
      echo "$health"
      [[ $health == *'"second_opinion":true'* && $health == *'"qaida_letters":true'* ]]
      return
    fi
    sleep 3
  done
  return 1
}

# Caddy is made anew each time: it holds on to the Caddyfile it was started with.
start() {
  sudo docker compose up -d --no-build --remove-orphans api \
    && sudo docker compose up -d --no-build --no-deps --force-recreate caddy
}

# Puts back what ran before: its image and its two files.
back() {
  echo "$1" >&2
  if [ -z "$before" ] || [ ! -f previous/docker-compose.yml ]; then
    echo "There is no earlier version to go back to." >&2
    exit 1
  fi
  cp previous/Caddyfile previous/docker-compose.yml .
  sudo docker tag "$before" makharij-api:latest
  if start && working; then
    echo "The new version was NOT put in place. The one before it is running again." >&2
  else
    echo "The version before it does not answer either: look at 'sudo docker compose logs api'." >&2
  fi
  exit 1
}

. ./.env
before=$(sudo docker inspect -f '{{.Image}}' "$(sudo docker compose ps -q api)" 2>/dev/null || true)
[ -z "$before" ] || sudo docker tag "$before" makharij-api:previous

sudo docker compose build api || back "The new version could not be built."
sudo docker compose run --rm --no-deps -T caddy caddy validate --config /etc/caddy/Caddyfile >/dev/null 2>&1 \
  || back "The new Caddyfile is not right."

echo "Starting, and waiting for the models to load ..."
if ! { start && working; }; then
  sudo docker compose logs --tail 40 api >&2
  back "The new version did not start with all of its models."
fi
sudo docker image prune -f >/dev/null

# The nightly copy of the database, at 3 in Pakistan (22:00 UTC), once there is a key for it.
if sudo grep -q '^B2_KEY=.' secrets/backend.env; then
  echo "0 22 * * * root cd $PWD && docker compose exec -T api python -m app.backup 2>&1 | logger -t makharij-backup" \
    | sudo tee /etc/cron.d/makharij-backup >/dev/null
fi
echo "Running at https://$SITE_ADDRESS"
