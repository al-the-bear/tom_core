# Outbound connection fixtures

For `test/outbound_connections_test.dart`: a TLS target reached directly and
through a `CONNECT` tunnel.

| File | What |
| --- | --- |
| `ca.pem` | `Tom Outbound Test CA`, the trust anchor the test's client context takes |
| `server.pem`, `server.key` | `CN=localhost`, SAN `localhost`, `127.0.0.1`, `::1`, signed by the CA, valid until 2029-03-10 |
| `make_fixtures.sh` | makes the three with OpenSSL 3 (`./make_fixtures.sh /opt/homebrew/opt/openssl@3/bin/openssl`) |

The server certificate is valid 800 days because macOS refuses a TLS server
certificate valid longer than 825 days, even under a CA the client trusts.
When it has expired the test says so and names the script; running it writes
a new CA and certificate. They secure nothing outside the test.
