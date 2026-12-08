# Harbor server administration

Administration is separate from sync accounts. Enable it with `--admin` (the
container defaults include this flag). UI assets are embedded in the server
binary and served at `/admin/`; no external CDN, JavaScript service or database
admin access is required. The browser UI uses Chinese labels.

## Authentication

At first enabled startup, the server creates a random 256-bit administrator
password in `<data>/admin/admin.password`, mode 0600, in a mode 0700 directory.
It is never printed in logs or exposed by HTTP. At first startup this bootstrap
credential initializes an Argon2id verifier of SHA-256(password) in the server
settings table. Subsequent password changes update that verifier; the bootstrap
file is not rewritten and its old password stops working. Obtain it through server/volume
access. For an offline administrator recovery, stop the service, remove the
`admin_security` row from `server_settings` and the bootstrap password file, then
restart. This resets administrator password and 2FA, without changing sync users
or TLS configuration. Server/volume access is required. A replacement password file must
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


## Account administration

`GET /admin/api/accounts?q=<email-substring>&offset=<n>` returns at most 50
account metadata rows plus `more`: id, email, creation time, disabled/2FA flags,
registered device count, ciphertext object count/byte size and last access.
`GET /admin/api/accounts/<id>` returns that account's non-revoked device metadata.
Neither endpoint exposes password/recovery hashes, authenticator secrets, wrapped
keys, tokens or ciphertext contents. Sync credentials grant no administrator
access.

`POST /admin/api/accounts/<id>/{disable,enable,revoke,delete}` accepts `{}` except
delete, which requires `{"confirm_email":"exact account email"}`. Disable and
revoke end current device access and sharing rooms, with ciphertext retained;
enable permits fresh logins. Delete permanently removes account, ciphertext,
sequence, device, token, recovery and share rows, after transactionally recording
the action. No administrator endpoint changes a user's data key or bypasses
recovery. The UI links users to `/account/?mode=recover&email=...` for recovery
with their 24 words. Backup requirements and data loss are shown before deletion.

`POST /admin/api/policy {"registration_open":bool}` controls native and browser
registration. `GET /admin/api/audit?offset=<n>` pages 50 administrator actions,
with timestamp, action, account id/description and source IP. Account mutations
and registration policy are committed together with their audit events; storage
failure rolls back the change and sends no success notification. Passwords,
recovery words, private keys, OTP values and backup codes are never audit fields.

## Administrator security and optional 2FA

Administrator security is independent of sync-user TOTP. TOTP uses the same
RFC 6238 SHA-1, 6 digits, 30-second period, ±1-step tolerance and replay protection.
A consumed code is rejected, including concurrent login attempts. Enabling 2FA
is opt-in and requires proving possession before it becomes active.

All endpoints below require an administrator cookie and CSRF. Except reauth and
lock, requests supply `password` (current administrator password); when 2FA is
enabled they also supply `code` (authenticator or unused backup code). Password
hashing uses the bounded authentication worker pool, keeping the event loop
available. Failed password/code attempts are rate limited and temporarily lock
authentication after repeated failures.

- `POST /admin/api/security/totp/setup`: returns `secret` (base32) and `uri` for
  a pending authenticator, valid for 10 minutes; an already enabled factor must
  be disabled first.
- `POST /admin/api/security/totp/enable {password,code}`: confirms the pending
  factor and returns 10 `backup_codes` once. Codes have 96 bits of randomness;
  only SHA-256 hashes are stored. They are consumed atomically and cannot be
  reused. Code consumption rolls back on storage failure.
- `POST /admin/api/security/totp/disable {password,code}`: disables the factor
  and invalidates its backup codes.
- `POST /admin/api/security/password {password,new_password,code?}`: requires
  at least 12 characters and at most 256 UTF-8 bytes for the new password.
- `POST /admin/api/security/sessions/revoke {password,code?}`: keeps the current
  management session and revokes other management sessions.
- `POST /admin/api/security/reauth {code}`: when 2FA is enabled, consumes a fresh
  code and permits sensitive operations for 5 minutes. With 2FA disabled it
  instead requires the administrator password.
- `POST /admin/api/security/lock {}`: clears the current session's recent proof;
  the next sensitive action requires verification again if 2FA is enabled.

Account writes, registration policy and certificate changes require recent
verification when administrator 2FA is enabled, otherwise return
`401 step_up_required`. This challenge does not log the administrator out. The
web UI prompts for proof then retries the protected operation once. Password and
2FA changes revoke other management sessions immediately through a persisted
security version. Current-session CSRF remains valid. State and factor settings
survive restart; management sessions themselves remain process-local.
