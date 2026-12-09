# Harbor Team Vault v1

This is the shared C Core / macOS / server contract for V1.1. Team credential
contents are end-to-end encrypted. The server sees team/account IDs, public
keys, roles, revisions, ciphertext sizes and encrypted snapshots. It never
receives a personal VK, team key, password, private key, credential name or team
name. Each library has owner, editor and viewer roles. Only the owner changes
membership; editors change credentials; viewers read/use credentials.

## Identity and explicit approval

Binary JSON fields use canonical base64url without padding. UUIDs are canonical
lowercase strings of 36 ASCII bytes. All integers are nonnegative, exact JSON
integers no larger than 2^53-1. JSON containing duplicate keys, embedded NUL,
excessive depth, oversized arrays or oversized packets is rejected.

An account's existing 32-byte VK derives two independent seeds with libsodium
`crypto_kdf_derive_from_key`:

| Seed | Subkey ID | 8-byte context | Key pair |
|---|---|---|---|
| box | 1 | `hbteambx` | `crypto_box_seed_keypair` |
| signing | 2 | `hbteamsg` | `crypto_sign_seed_keypair` |

All devices with the same account VK reproduce the same X25519 and Ed25519
identities. Password changes/recovery retain VK and therefore these identities.
Private keys and temporary group keys stay in sodium-allocated memory and are
wiped on release. No new system Keychain entitlement or hardware key is needed.

The owner sends an invitation **through a trusted channel**:

`harbor-team-v1.` + base64url(UTF-8 JSON `{server,team,owner,owner_key}`)

The joining client displays the server, team/account IDs and SHA256 public-key
fingerprint before the user confirms. It pins the owner key, then returns:

`harbor-team-request-v1.` + base64url(UTF-8 JSON
`{id,box,sign,role:"viewer",server,team,owner_key}`)

`id` is the joining account ID; `box`/`sign` are its public keys. The owner
receives this code directly from that member, verifies the displayed identity
through the same trusted channel and explicitly grants viewer/editor access.
Request codes can be regenerated for role changes or reauthorization. Codes
contain **public identity only**, confer no bearer capability and never replace
the trusted identity check. The server is not a trusted public-key directory.
The server endpoint must match the signed-in account's configured endpoint.

## Signed access manifest

The owner signs the exact UTF-8 bytes of this JSON with Ed25519:

```json
{"v":1,"team":"UUID","owner":"ACCOUNT_UUID","epoch":1,"members":[
  {"id":"ACCOUNT_UUID","box":"B64_PK32","sign":"B64_PK32",
   "role":"owner|editor|viewer","envelope":"B64_CIPHERTEXT160"}
]}
```

Exactly one member is the owner, its ID equals `owner` and its signing key equals
the pinned owner key. IDs cannot repeat. The member list is limited to 100.

A random 32-byte group key GK is sealed separately for each member using
`crypto_box_seal` and its box public key. Its 112-byte plaintext is:

`team UUID (36) || account UUID (36) || epoch uint64 big-endian (8) || GK (32)`

The resulting sealed box is 160 bytes. A reader checks all context fields and
both of its derived public keys against its signed member entry before use.
Adding/removing a member, changing a role or replacing a member identity advances
the epoch by one, generates a fresh GK, seals it only to remaining authorized
members and reencrypts the entire credential document. The roster and document
are published atomically. There is no ownership-transfer API in v1.

## Signed encrypted document

The plaintext is UTF-8 JSON:

```json
{"name":"Team name","items":[
 {"id":"UUID","type":"cred","data":{"name":"Database"},
  "secret":{"password":"..."}},
 {"id":"UUID","type":"key","data":{"name":"Deploy","kind":"ed25519",
  "public":"ssh-ed25519 ...","fingerprint":"SHA256:..."},
  "secret":{"private":"...","passphrase":"optional"}}
]}
```

Only credential/software-key fields are accepted; no nested access records,
device paths or hardware-key handles. There are at most 256 items and 512 KiB
of serialized plaintext. Publishing a local credential copies a **snapshot**;
subsequent local edits require explicit republication. OpenSSH user certificate
attachments are not part of the snapshot. Private SSH algorithms are Ed25519,
RSA and ECDSA (including all supported curves).

`seal(GK, plaintext, ad)` uses the existing XChaCha20-Poly1305-IETF construction:
nonce(24) || ciphertext || tag(16). Its exact ASCII associated data is:

`hb:team:doc:v1|<team UUID>|<decimal epoch>|<decimal revision>`

The writer signs the exact UTF-8 bytes of:

```json
{"v":1,"team":"UUID","epoch":1,"revision":2,
 "manifest":"LOWERCASE_SHA256_HEX_OF_EXACT_MANIFEST_BYTES",
 "writer":"ACCOUNT_UUID","blob":"B64_SEAL"}
```

A client verifies the owner signature, roster, manifest digest, writer's
owner/editor role and Ed25519 signature **before** opening its envelope and
ciphertext. Neither a viewer with GK nor an untrusted storage server can forge
an authorized writer signature. Failed checks preserve the last verified data.
The storage server can still deny service or withhold newer versions; v1 is not
a globally fork-consistent transparency log.

## HTTP

All endpoints use the existing authenticated `/v1` transport, token/device
revocation checks and platform TLS policies. macOS uses SyncService's pinned
TLS client and account-generation guard. An old request cannot write into a new
account after sign out or account changes.

A snapshot packet is:

```json
{"base":1,"owner_key":"B64_PK32","manifest":"B64_RAW_MANIFEST",
 "manifest_sig":"B64_SIG64","document":"B64_RAW_DOCUMENT",
 "document_sig":"B64_SIG64"}
```

- `POST /v1/teams` creates a team: base=0, revision=1, epoch=1 and the authenticated
  writer is its owner. The team ID comes from the manifest. Returns 201 + packet.
- `PUT /v1/teams/<uuid>` requires `base == current revision` and signed revision
  `base+1`. Writer equals the authenticated account and must have owner/editor
  permission in the **previous** roster. A changed manifest requires the owner
  and epoch `previous+1`; otherwise the manifest bytes and epoch stay unchanged.
  Owner identity is immutable. Returns 200 + packet.
- `GET /v1/teams/<uuid>` returns the packet only to a current member.
- `GET /v1/teams` returns `{teams:[{id,owner,revision,epoch,role}]}` for that account.
- `DELETE /v1/teams/<uuid>` is owner-only and atomically removes the library and
  membership rows; returns `{deleted:true}`.

409 `team_conflict` requires a refresh and explicit retry, with the editor's
input retained. Other errors include 400 `bad_request`/`invalid_team_signature`/
`invalid_team_member`, 403 `team_access_denied`/`team_permission_denied`, 429
`team_limit`, and ordinary account/device authentication errors. Request size is
bounded at 2 MiB, decoded manifest at 128 KiB and signed document at 1 MiB. An
account owns at most 100 libraries. New grants require an available account;
disabling an existing member does not freeze other editors. Administrative
account deletion removes its membership rows and any libraries it owns in the
same audited deletion transaction. Removing a member's account does not allow
the server to rotate group keys; that remains an owner's client operation.

Server signature checks and revision CAS run in the same SQLite transaction as
the document/roster replacement. Any insert, membership, audit or commit failure
rolls back all relevant changes. No partial roster is published.

## Local state, host references and revocation

`team_access` objects store the confirmed/pending state in the existing encrypted
Vault secret column. Metadata and the secret commit atomically, with one change
notification. Access IDs derive from SHA256(server+NUL+account+NUL+team+NUL), with
the first 16 bytes formatted as a UUID (version nibble 5, RFC variant). This is a
local naming scheme, not standard RFC UUIDv5. These objects sync under `keys` via
the existing personal VK encryption; local database secrets use the local DEK.
No VK is shared between accounts. HBBK exports the account-bound access record,
excluding its separately projected virtual credentials; restore preserves local
trust floors and requires the original account binding. Only confirmed active
credentials are exposed.

Core projects read-only virtual `key`/`cred` objects with IDs
`team:<access UUID>:<item UUID>`. Their names include the library name. Existing
host `key_id`/`cred_id` references and secret resolution use these IDs. They are
not independently persisted, personally synced, edited or deleted as local
credentials. macOS routes their actions to team management. A missing/revoked
reference never falls back to an obsolete host-local password. SSH Agent reloads
its selected keys when team access changes, discarding old imported identities.

A device-local `team.guard.<access>` record pins the owner key and highest
accepted epoch/revision/digest and known-revocation state. The digest is SHA256(exact manifest bytes + NUL +
exact document bytes). Guard and encrypted state commit together. Older personal
sync snapshots are quarantined; cached secrets remain unavailable until a valid
current snapshot is obtained. Same-revision changes are rejected even if an
older personal snapshot replaced the content. Guards are not synced or backed
up and are removed by a full local Vault wipe. They are not a substitute for
cross-device/global rollback detection after restoring an entire older device.

macOS polls saved team records while signed in and permits offline use of the
last verified cache. After a known server denial it clears usable cached content
and requires a strictly newer authorized snapshot to reenable it. A bounded,
thread-safe process deny list blocks credential/Agent use immediately even if
the database is unwritable; the cleanup error explicitly asks the user to sign
out. Explicit sign out removes the account binding and stops cached team use.
No system can remotely recover secrets a former member already copied; membership
revocation protects future encrypted content, not old SSH passwords on servers.

## Verification

Core tests cover three independent account keys, writer/viewer enforcement,
wrong-VK and signature rejection, epoch rotation, replay and same-revision forks,
personal-sync rollback quarantine, immediate suspension, real generated SSH
private-key snapshots, host password references, sign out, wipe and transactional
local write failure. Real loopback HTTP tests use production client cryptography
and server authentication/SQLite, inject a failing membership insert, exercise
CAS, disabled-account behavior, restart persistence, deletion and post-revocation
denial. Native AppKit tests verify public identity previews, role controls,
read-only team actions and host credential selection. Fixtures never use the
user's real Vault or credentials.

The pure Core mutation API additionally supports `rename_item`, preserving the
current secret while changing its display name. macOS password editing uses it
when the password field is left blank; new credentials still require a nonempty
password. A library-level `rename` is distinct from this item operation.
