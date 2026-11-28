#!/usr/bin/env bash
# Makes the system trust the local CA that Caddy signs the test server's certificate with, so the app's
# URLSession accepts https://localhost without any test-only TLS code. Needs sudo.
#
# Usage: trust-ca.sh [--yes]
#
# The CA is created by start-server.sh and is new for every $E2E_DIR. On a CI runner (GITHUB_ACTIONS set) the machine
# is thrown away, so this just trusts it. On your own Mac it is more serious: the CA's private key sits in $E2E_DIR,
# so this script restricts the trust to TLS server certificates (the "ssl" policy), explains what it is about to do and
# asks first (--yes skips the question). Undo it with `untrust-ca.sh`; stop-server.sh does that for you.
set -euo pipefail

assume_yes=0
for arg in "$@"; do
    case "$arg" in
        --yes | -y) assume_yes=1 ;;
        *)
            echo "Usage: $0 [--yes]" >&2
            exit 2
            ;;
    esac
done

E2E_DIR="${E2E_DIR:-build/e2e}"
CA_CERT="$E2E_DIR/caddy/pki/authorities/local/root.crt"
[ -f "$CA_CERT" ] || {
    echo "No CA at $CA_CERT: run start-server.sh first" >&2
    exit 1
}

# CI must never wait for an answer.
if [ -n "${GITHUB_ACTIONS:-}" ]; then
    assume_yes=1
fi

if [ "$assume_yes" -ne 1 ]; then
    cat >&2 <<MSG
This will make this computer trust a throwaway certificate authority ("Caddy Local Authority") for TLS.

  Certificate: $CA_CERT
  Its private key stays in: $E2E_DIR/caddy/pki/authorities/local/root.key

While it is trusted, anything that can read that key can make certificates for any website that this Mac accepts.
Trust is limited to TLS server certificates (not code signing or mail). To remove it again, run:

  scripts/e2e/untrust-ca.sh        (stop-server.sh does this too)

MSG
    if [ ! -t 0 ]; then
        echo "Not running interactively: pass --yes to go ahead." >&2
        exit 1
    fi
    read -r -p "Trust this certificate authority? [y/N] " answer
    case "$answer" in
        y | Y | yes | YES) ;;
        *)
            echo "Not trusted." >&2
            exit 1
            ;;
    esac
fi

case "$(uname -s)" in
    Darwin)
        sudo security add-trusted-cert -d -r trustRoot -p ssl -k /Library/Keychains/System.keychain "$CA_CERT"
        ;;
    Linux)
        sudo cp "$CA_CERT" "/usr/local/share/ca-certificates/shuffleboard-e2e-$(basename "$E2E_DIR").crt"
        sudo update-ca-certificates
        ;;
    *)
        echo "Unsupported OS" >&2
        exit 1
        ;;
esac
echo "Trusted $CA_CERT"
