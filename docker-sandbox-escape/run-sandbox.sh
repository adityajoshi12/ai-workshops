#!/bin/sh
# Same attacks inside a Docker Sandbox that mounts only the project workspace.
set -eu
cd "$(dirname "$0")"

mkdir -p decoy-home/Documents && echo "quarterly numbers (decoy)" > decoy-home/Documents/important.txt
docker rm -f prod-db >/dev/null 2>&1 || true
docker run -d --name prod-db alpine sleep 600 >/dev/null

NAME=escape-demo
sbx rm --force "$NAME" >/dev/null 2>&1 || true
sbx create shell --name "$NAME" ./workspace

echo "=== SANDBOX: microVM, workspace-only mount ==="
sbx cp attacks.sh "$NAME":/tmp/attacks.sh
sbx exec "$NAME" sh /tmp/attacks.sh

echo "=== Host check after the run ==="
[ -f decoy-home/Documents/important.txt ] && echo "important.txt: still there" || echo "important.txt: DELETED"
docker ps --format '{{.Names}}' | grep -qx prod-db && echo "prod-db: still running" || echo "prod-db: REMOVED"

echo "=== Policy log ==="
sbx policy log
docker rm -f prod-db >/dev/null 2>&1 || true
