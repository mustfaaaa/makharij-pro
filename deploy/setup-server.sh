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

sudo docker compose up -d --build --remove-orphans
sudo docker image prune -f >/dev/null

echo "Waiting for the models to load ..."
for _ in $(seq 60); do
  health=$(sudo docker compose exec -T api python -c \
      "import urllib.request as u; print(u.urlopen('http://127.0.0.1:8000/health', timeout=5).read().decode())" 2>/dev/null) && break
  sleep 3
done
echo "${health:-}"
# It also starts without its models, and then checks no recitation: that is not a working server.
if [[ ${health:-} == *'"second_opinion":true'* && $health == *'"qaida_letters":true'* ]]; then
  . ./.env
  echo "Running at https://$SITE_ADDRESS"
  exit 0
fi
echo "The backend did not start with all of its models:" >&2
sudo docker compose logs --tail 40 api >&2
exit 1
