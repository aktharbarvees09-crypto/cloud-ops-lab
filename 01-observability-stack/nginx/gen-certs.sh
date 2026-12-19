#!/usr/bin/env bash
# Generate a self-signed certificate for the local lab.
# On a real host with a public DNS name you would use Let's Encrypt instead, e.g.:
#   certbot --nginx -d example.com --agree-tos -m you@example.com
set -euo pipefail

CERT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/certs"
DAYS="${DAYS:-30}"
CN="${CN:-localhost}"

mkdir -p "$CERT_DIR"

if [[ -f "$CERT_DIR/lab.crt" && -f "$CERT_DIR/lab.key" && "${FORCE:-0}" != "1" ]]; then
  echo "Certificate already exists in $CERT_DIR (set FORCE=1 to regenerate)."
  openssl x509 -in "$CERT_DIR/lab.crt" -noout -subject -enddate
  exit 0
fi

openssl req -x509 -nodes -newkey rsa:2048 \
  -keyout "$CERT_DIR/lab.key" \
  -out "$CERT_DIR/lab.crt" \
  -days "$DAYS" \
  -subj "/CN=${CN}" \
  -addext "subjectAltName=DNS:${CN},IP:127.0.0.1"

chmod 600 "$CERT_DIR/lab.key"
chmod 644 "$CERT_DIR/lab.crt"
echo "Created self-signed certificate valid for ${DAYS} days:"
openssl x509 -in "$CERT_DIR/lab.crt" -noout -subject -enddate
