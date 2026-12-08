# Harbor server administration

Administration is separate from sync accounts. Enable it with `--admin` (the
container defaults include this flag). UI assets are embedded in the server
binary and served at `/admin/`; no external CDN, JavaScript service or database
admin access is required. The browser UI uses Chinese labels.

## Authentication

At first enabled startup, the server creates a random 256-bit administrator
password in `<data>/admin/admin.password`, mode 0600, in a mode 0700 directory.
It is never printed in logs or exposed by HTTP. Obtain it through server/volume
access. To reset it, stop the dedicated service, remove only this password file,
and restart; a fresh password is generated. A replacement password file must
contain 24–256 characters. Existing sessions are invalidated on restart.

All administration API endpoints require native HTTPS. HTTP-terminated proxy
headers are not treated as proof of HTTPS. An ordinary sync Bearer token grants
no administration access. API POST requests require `Content-Type:
application/json`, a bounded Content-Length (at most 256 KiB) and a same-origin
request when Origin is supplied. Chunked uploads are rejected.

`POST /admin/api/login` accepts `{"password":"..."}` and returns `{}` plus an
8-hour, process-local session cookie: `hb_admin`, Path=/admin, Secure, HttpOnly,
SameSite=Strict. Login attempts use the server's per-IP authentication limit;
there can be at most 64 live administrator sessions. Cookies are stored as
SHA-256 hashes in memory. Wrong passwords return 401; rate limits return 429.

`GET /admin/api/status` requires this cookie and returns server version, uptime,
active sync WebSocket connection count, CSRF token, active public certificate
metadata (subject, issuer, validity, SAN names and SHA-256 fingerprint),
`uploaded`, `can_replace`, and `public_url`. It never returns private keys,
passwords, sync tokens or user records.

All authenticated POST requests require `X-Harbor-CSRF` with the session's
status-response token. Missing/incorrect tokens and foreign origins return 403.
`POST /admin/api/logout` accepts `{}`, invalidates the session and clears the
cookie. UI and API responses prohibit caching; UI resources use a restrictive
same-origin CSP with framing disabled.

## Certificate replacement

`POST /admin/api/certificate` accepts:

```json
{
  "certificate": "-----BEGIN CERTIFICATE-----\n...",
  "private_key": "-----BEGIN PRIVATE KEY-----\n...",
  "public_url": "https://harbor.example.com:8787"
}
```

Each PEM field is limited to 96 KiB. `certificate` contains the server certificate
first, followed by intermediate certificates in issuer order (up to 16 blocks).
nginx `fullchain.pem`/`.crt` and unencrypted PKCS#8, RSA or EC `.key`/`.pem` files
are accepted. The server rejects malformed/trailing blocks, duplicate keys,
encrypted keys, mismatched keys, expired/not-yet-valid certificates, CA leaf
certificates, weak keys, invalid supplied chain signatures, and identities not
covered by a DNS/IP SAN. The selected HTTPS origin must contain no credentials,
path other than `/`, query, or fragment. DNS/port routing remains the operator's
responsibility. A chain may omit its root; public trust is evaluated by clients.
Private CA certificates are supported, provided clients trust that CA.

Both initial `--tls-cert` and `--tls-key` bootstrap files remain mounted read-only.
Validated uploaded certificate, private key, and URL are stored together in
`<data>/admin/tls.json` with a durable atomic replacement, mode 0600. The live
libsoup TLS identity changes only after persistence succeeds. The response
includes `applied: true` and the updated status, so the browser can show new
metadata using its existing connection. Existing connections remain connected;
new connections see the new certificate. No service/container restart is needed.
Failures return 400 `invalid_certificate` or 500 `storage_error`; the old TLS
identity remains active. No private-key download endpoint is provided.

`POST /admin/api/certificate/reset` accepts `{}`, persists an instruction to use
the bootstrap certificate, and switches back to it if its validity period is current (otherwise 400
`invalid_bootstrap` leaves the active certificate unchanged). It returns the updated
status with `applied: true`. Uploaded/reset selections survive restart. Invalid
saved TLS state causes startup to fail rather than silently changing identity;
operator recovery is to stop the service, move `admin/tls.json` aside, then restart
with the bootstrap certificate files intact.

Changing the public key can require renewed trust confirmation in pinned Harbor
clients. Switching to a different domain also requires a fresh browser login on
that domain. The browser does not bypass TLS trust or certificate pinning.

## Internal health listener

`--health-listen 127.0.0.1:8788` enables a second HTTP listener exposing only
`GET /healthz`. Non-loopback bind addresses are rejected. The container uses this
listener for health checks, independently of the active certificate domain and
CA. Do not publish its port. The main HTTPS listener retains `/healthz` as before.
