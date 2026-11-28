#!/usr/bin/env bash
# Stops the server started by start-server.sh. Its files stay in $E2E_DIR until you delete them, except the local CA:
# off a CI runner this also untrusts it and deletes its private key (untrust-ca.sh), so no CA key outlives the server.
set -euo pipefail

E2E_DIR="${E2E_DIR:-build/e2e}"
for name in caddy php nginx php-fpm redis mariadb; do
    pid_file="$E2E_DIR/$name.pid"
    if [ -f "$pid_file" ]; then
        kill "$(cat "$pid_file")" 2>/dev/null || true
        rm -f "$pid_file"
    fi
done

if [ -z "${GITHUB_ACTIONS:-}" ] && [ "$(uname -s)" = Darwin ] && [ -f "$E2E_DIR/caddy/pki/authorities/local/root.crt" ]; then
    "$(dirname "${BASH_SOURCE[0]}")/untrust-ca.sh"
fi
