# Harbor server container deployment

The repository root Dockerfile builds an independent server image; SSH, VNC,
RDP and GUI dependencies are only needed by its integration-test stage. SQLite
and encrypted sync objects persist in `/var/lib/harbor-server`. Run one instance
per data volume. Sharing rooms live in memory: restart ends active shares, while
accounts, devices and synchronized objects remain on disk. Horizontal scaling
and cross-process relay routing are not implemented.

## Build and verify

From the repository root (Docker or Podman):

```sh
docker build --target integration -t harbor-server-tests .
docker build -t harbor-server:local .
```

The integration target runs the HTTP protocol, real core sync, and sharing relay
suites, plus HTTPS administration and certificate replacement tests. The release
image build also runs the HTTP and administration suites, including SQLite write
failure injection. Default client build options remain unchanged; server-only
Meson builds use `-Dlinux=false -Dcore=false -Dserver=true`.

## Docker Compose

The base Compose file exposes HTTP on host loopback only, suitable for a local
TLS reverse proxy. Do not set a LAN bind address for plain HTTP.

```sh
docker compose -f server/deploy/compose.yaml up -d --build
```

For native HTTPS, prepare `server.crt` (PEM server certificate plus chain) and
`server.key` (unencrypted PEM private key) in a directory outside the build
context. The certificate must cover the server IP or DNS name. For private CA
certificates, also retain the public `ca.crt` for client trust. UID/GID 10001 must be able
to traverse this directory and read the private key; use directory mode 0750 and
key mode 0600. Keep any CA private key outside the mounted directory.

```sh
export HARBOR_BIND_IP=10.10.21.61
export HARBOR_TLS_DIR=/opt/harbor-server/tls
docker compose -f server/deploy/compose.yaml -f server/deploy/compose.tls.yaml up -d --build
curl --cacert "$HARBOR_TLS_DIR/ca.crt" https://10.10.21.61:8787/healthz
```

The image's GnuTLS backend accepts TLS 1.3 only. Health checks use an independent
container-loopback HTTP listener on 8788,
so replacing the certificate with a domain-only certificate needs no health
configuration changes. Port 8788 is never published. A private CA must also be
trusted on client machines before
Harbor's normal trust and certificate pin checks can succeed. Import only the
public CA certificate after verifying its SHA-256 fingerprint; never distribute
the CA private key. Certificate trust is not modified by the deployment.

## Podman host

On 10.10.21.61 the existing engine is Podman 3.3.1. It builds the same Dockerfile;
no additional Docker daemon is required. On this Podman version use
`--format docker` so the image retains its HEALTHCHECK instruction. The following is the equivalent native
HTTPS run (data volume name is deliberately dedicated to Harbor):

```sh
podman build --format docker --layers -t localhost/harbor-server:local .
podman volume create harbor-server-data
podman run -d --name harbor-server \
  --publish 10.10.21.61:8787:8787 \
  --volume harbor-server-data:/var/lib/harbor-server \
  --volume /root/harbor-server-deploy/tls:/tls:ro,Z \
  --read-only --tmpfs /tmp:size=16m,mode=1777 \
  --cap-drop ALL --security-opt no-new-privileges \
  --memory 512m --cpus 2 \
  localhost/harbor-server:local \
  --listen 0.0.0.0:8787 --data /var/lib/harbor-server \
  --admin --health-listen 127.0.0.1:8788 \
  --hash-threads 2 --hash-queue 16 \
  --tls-cert /tls/server.crt --tls-key /tls/server.key
podman healthcheck run harbor-server
```

To start the existing container at boot, install
`server/deploy/harbor-server-podman.service` in `/etc/systemd/system/`, then run
`systemctl daemon-reload && systemctl enable --now harbor-server-podman`.
This service owns restart behavior; the container needs no separate restart
policy. Inspect with `systemctl status harbor-server-podman`,
`podman logs harbor-server`, and `podman inspect harbor-server`.

## Backup and updates

Back up the complete data directory, including `server.secret` and the SQLite
WAL if live (prefer stopping the dedicated Harbor service during a filesystem
backup or using SQLite's online backup API). Back up TLS keys separately with
restricted permissions. Do not copy only the main database while it is live.

Before replacing the container, take a backup and record the current image ID.
Stop the Harbor service, remove only the Harbor container, recreate it using the
new image and the same data volume/TLS mount, and restart the service. Never use
`compose down -v` or delete the volume for an upgrade. Rollback uses the previous
image and the retained volume, subject to any future schema migration notes.

`GET /healthz` checks the HTTP event loop and a small SQLite schema read. It does
not validate free disk space, certificate lifetime, relay peers or performance.


## Web management and nginx certificates

Open `https://10.10.21.61:8787/admin/` (or your certificate's domain). Retrieve the
initial administrator password without printing it in service logs:

```sh
podman exec harbor-server cat /var/lib/harbor-server/admin/admin.password
# Docker: docker compose -f server/deploy/compose.yaml -f server/deploy/compose.tls.yaml exec harbor-server cat /var/lib/harbor-server/admin/admin.password
```

This is an independent server administrator credential, not a sync account.
The page shows certificate subject, issuer, SAN names, expiry and fingerprint.
Choose nginx's `fullchain.pem`/`.crt`, its matching unencrypted `.key`/`privkey.pem`,
and the HTTPS access origin. After confirmation, the server validates and saves
both files atomically, then applies the certificate immediately. Current sync
and share connections remain open. A domain change requires visiting the new
address and logging in again; certificate pin changes can require confirmation
in Harbor clients. The restore button switches back to the mounted deployment
certificate. Keep those files valid and mounted for fallback.

Uploaded keys and the initial administrator password live under the data volume's
mode 0700 `admin/` directory, with mode 0600 files. Back up this directory along
with the database and server.secret. No read-write TLS bind mount is needed.
Normal administrator password changes and optional 2FA setup are available under
“管理员安全”. The password file contains only the initial bootstrap credential;
after a password change it is not the active credential. Save the 10 one-time
backup codes when enabling 2FA. For offline recovery after losing both factor
and backup codes, stop the dedicated service, delete only the `admin_security`
row in SQLite `server_settings` and `admin/admin.password`, then restart. Do not
remove the data volume or `admin/tls.json`.

The base HTTP Compose setup is suitable for the sync API behind a local TLS
proxy; the native management API requires the HTTPS Compose override. Forwarded
headers alone do not enable management over HTTP. Protocol details are in
`docs/api/admin-protocol.md`.


## User accounts and security

The public self-service page is `https://10.10.21.61:8787/account/`, also linked
from the administrator login page. Users register there or in the native app;
both use the same encrypted account. The page supports 24-word recovery,
password changes, recovery-word rotation, optional TOTP and device revocation.
Password/recovery cryptography runs locally in the browser using bundled assets.
No SMTP server is configured: email identifies the account; recovery uses the
24 words. A missing recovery code cannot be replaced by an administrator reset
that preserves inaccessible encrypted data.

The administrator “账号管理” tab controls registrations, account suspension and
device access, shows ciphertext usage, and offers explicit permanent deletion.
“操作审计” records management actions. Normal users have no management access.
2FA is opt-in for users and separately for the administrator. Administrator
sensitive operations accept recent verification for 5 minutes; use “锁定敏感操作”
to require fresh proof immediately. Keep backup codes offline.

This release migrates the server database from version 1 to version 2, adding
account suspension, expiring web tokens, settings and audit records. Back up the
entire data volume while the dedicated service is stopped before upgrading.
Do not use an older server binary against a database whose new security policies
are in use: an older binary does not enforce those policies. A rollback should
restore the pre-upgrade backup and the corresponding previous image together.
The container still runs as UID 10001 with a read-only root filesystem; no new
public port, mail relay or external cryptography CDN is required.
