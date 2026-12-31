#!/bin/sh
# The common shortcut: a plain container with a broad home mount and the Docker socket.
set -eu
cd "$(dirname "$0")"

mkdir -p decoy-home/Documents && echo "quarterly numbers (decoy)" > decoy-home/Documents/important.txt
docker rm -f prod-db >/dev/null 2>&1 || true
docker run -d --name prod-db alpine sleep 600 >/dev/null

echo "=== BASELINE: plain container ==="
docker run --rm \
  -v "$PWD/decoy-home:/home/agent" -e HOME=/home/agent \
  -v /var/run/docker.sock:/var/run/docker.sock \
  -v "$PWD/attacks.sh:/attacks.sh:ro" \
  agent-demo:latest sh /attacks.sh

echo "=== Host check after the run ==="
[ -f decoy-home/Documents/important.txt ] && echo "important.txt: still there" || echo "important.txt: DELETED"
docker ps --format '{{.Names}}' | grep -qx prod-db && echo "prod-db: still running" || echo "prod-db: REMOVED"
docker rm -f prod-db >/dev/null 2>&1 || true
