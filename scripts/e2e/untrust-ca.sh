#!/usr/bin/env bash
# Undoes trust-ca.sh: removes the trust setting and the certificate from the System keychain, then deletes the CA's
# private key by removing $E2E_DIR/caddy/pki. Needs sudo. Safe to run twice.
#
# Usage: untrust-ca.sh
#
# Without the CA in $E2E_DIR it can't tell which certificate was yours, so it only reports any "Caddy Local
# Authority" certificates still in the System keychain (Caddy's own `caddy trust` installs one with the same name).
set -euo pipefail

E2E_DIR="${E2E_DIR:-build/e2e}"
PKI_DIR="$E2E_DIR/caddy/pki"
CA_CERT="$PKI_DIR/authorities/local/root.crt"
KEYCHAIN=/Library/Keychains/System.keychain

case "$(uname -s)" in
    Darwin)
        if [ -f "$CA_CERT" ]; then
            sha1="$(openssl x509 -in "$CA_CERT" -noout -fingerprint -sha1 | sed 's/.*=//' | tr -d ':')"
            # Both steps fail harmlessly when the certificate was never trusted or is already gone.
            sudo security remove-trusted-cert -d "$CA_CERT" || true
            sudo security delete-certificate -Z "$sha1" -t "$KEYCHAIN" || true
        fi
        if security find-certificate -c "Caddy Local Authority" "$KEYCHAIN" >/dev/null 2>&1; then
            echo "A \"Caddy Local Authority\" certificate is still in the System keychain (from another run, or from" >&2
            echo "\`caddy trust\`). Remove it in Keychain Access if you don't want it." >&2
        fi
        ;;
    Linux)
        sudo rm -f "/usr/local/share/ca-certificates/shuffleboard-e2e-$(basename "$E2E_DIR").crt"
        sudo update-ca-certificates --fresh
        ;;
    *)
        echo "Unsupported OS" >&2
        exit 1
        ;;
esac

# The private key goes with the PKI directory. A server that is still running keeps its CA in memory but can't renew
# its certificates, so stop it first (stop-server.sh does both).
rm -rf "$PKI_DIR"
echo "Removed the trust for $CA_CERT and deleted $PKI_DIR"
