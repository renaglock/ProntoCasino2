#!/bin/sh
set -eu
ROOT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$ROOT_DIR"
if [ ! -f deploy/certs/server.crt ]; then
    echo 'Primero ejecuta: python3 deploy/create_dev_cert.py [IP-del-Mac]'
    exit 1
fi
export PRONTO_DEMO=1
exec backend/.venv/bin/python -m uvicorn app.main:app --app-dir backend --host "${PRONTO_HOST:-127.0.0.1}" --port 8443 --ssl-keyfile deploy/certs/server.key --ssl-certfile deploy/certs/server.crt
