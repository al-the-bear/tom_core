#!/usr/bin/env bash
# Makes the TLS fixtures of test/outbound_connections_test.dart (OpenSSL 3):
#   ca.pem                  a test CA (its key is thrown away)
#   server.pem, server.key  CN=localhost, SAN localhost, 127.0.0.1, ::1, by the CA
# The server certificate is valid 800 days: macOS refuses a TLS server
# certificate valid longer than 825 days, even under a CA the test trusts.
# Run from this folder: ./make_fixtures.sh [openssl]
set -euo pipefail
OPENSSL=${1:-openssl}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
"$OPENSSL" req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes \
  -keyout "$work/ca.key" -out ca.pem -days 36500 -subj '/CN=Tom Outbound Test CA' \
  -addext 'basicConstraints=critical,CA:TRUE' -addext 'keyUsage=critical,keyCertSign' 2>/dev/null
"$OPENSSL" req -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes \
  -keyout server.key -out "$work/server.csr" -subj '/CN=localhost' 2>/dev/null
printf 'subjectAltName=DNS:localhost,IP:127.0.0.1,IP:::1\nbasicConstraints=CA:FALSE\nkeyUsage=critical,digitalSignature\nextendedKeyUsage=serverAuth\n' > "$work/ext.cnf"
"$OPENSSL" x509 -req -in "$work/server.csr" -CA ca.pem -CAkey "$work/ca.key" \
  -set_serial "0x$("$OPENSSL" rand -hex 8)" -days 800 -extfile "$work/ext.cnf" -out server.pem 2>/dev/null
