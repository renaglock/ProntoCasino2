#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
accounts=backend/var/remote-demo-accounts.json
if [ ! -s "$accounts" ]; then
    echo "Falta el archivo local de cuentas de la demo." >&2
    exit 1
fi
if ! colima status >/dev/null 2>&1; then
    colima start --cpu 2 --memory 3 --disk 20
fi
docker-compose -p pronto-remote build
docker-compose -p pronto-remote run --rm -T api python bootstrap_remote.py < "$accounts"
docker-compose -p pronto-remote up -d
curl --retry 10 --retry-connrefused --max-time 5 -fsS http://127.0.0.1:18080/health
printf '\n'
exec cloudflared tunnel --url http://127.0.0.1:18080 --no-autoupdate
