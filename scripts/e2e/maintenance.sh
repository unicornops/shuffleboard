#!/usr/bin/env bash
# Turns the test server's maintenance mode on or off (#215): `scripts/e2e/maintenance.sh on|off`.
#
# In maintenance mode Nextcloud answers every request but status.php with 503 and `X-Nextcloud-Maintenance-Mode: 1`.
# test.sh maintenance uses it around ServerMaintenanceTests; it is also handy for trying the app by hand.
set -euo pipefail

MODE="${1:?usage: $0 on|off}"
case "$MODE" in
    on | off) ;;
    *)
        echo "usage: $0 on|off" >&2
        exit 1
        ;;
esac
E2E_DIR="${E2E_DIR:-build/e2e}"
[ -f "$E2E_DIR/profile" ] || {
    echo "No server in $E2E_DIR: run scripts/e2e/start-server.sh first" >&2
    exit 1
}
# Where start-server.sh put the server for its profile.
case "$(cat "$E2E_DIR/profile")" in
    realistic) server_dir="$E2E_DIR/www/nextcloud" ;;
    *) server_dir="$E2E_DIR/nextcloud" ;;
esac
# As in start-server.sh: occ needs APCu on the command line once it's the memory cache.
php -d apc.enable_cli=1 "$server_dir/occ" --no-interaction maintenance:mode "--$MODE"
