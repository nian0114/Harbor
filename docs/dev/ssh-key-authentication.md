# SSH key authentication and certificate sources

## Empty CertificateFile regression

HostStore and quick-host serialization retain `certificate_file` as an empty
string when no certificate was selected. ConnCtl previously passed that
nonnull pointer into the core. Core `key_try` tested pointer presence alone,
therefore treating ordinary public-key identities as certificate identities.
Certificate inspection failed before ordinary key authentication could run,
while the connection page showed its generic credentials-rejected message.

Reproduced against an isolated local sshd with generated Ed25519, ECDSA P-256
and RSA 3072 identities already in AuthorizedKeysFile: all succeed with a null
optional CertificateFile and fail with an empty string before the fix. The
macOS builder now omits empty certificate paths, and core treats empty optional
paths as absent for every caller. An explicitly supplied certificate remains
an explicit certificate request even when empty/invalid; it must fail rather
than fall back to raw public-key authentication.

The regression cases are retained in `core/tests/test_ssh.c`. A focused run of
the actual SSH fixture passed 51 authentication checks, including the six
null/empty-path algorithm combinations, encrypted PEM, unauthorized identities
and mandatory-certificate rejection. The full SSH suite retained its pre-fix
large paste/resize stress failure (258 checks, one failure); the new ordinary
key authentication failures were eliminated. No real user key was exported or
regenerated, and the user's server was not modified or directly authenticated.

## Host editor contract

- Ordinary public-key authentication uses a private key whose corresponding
  public key is authorized for the target server account.
- User-certificate authentication needs a CA-signed SSH user certificate and
  the matching private key. A regular public key is not a user certificate;
  the certificate supplies authorization metadata, while the private key
  proves possession. Server CA/principal policy still applies.
- Explicit key/certificate modes choose one source: Vault or local files.
  Hidden-source drafts survive a source switch but are excluded from the saved
  identity. Existing file-only hosts reopen on the file source; deleting an
  explicitly selected Vault key never substitutes a different identity.
- Certificate Vault choices contain only usable certificate-bearing keys.
  Empty certificate lists are disabled with a specific explanation. Local
  certificate identities require both the private-key and certificate path.
- Generate/import controls create or import private-key credentials into the
  Vault; they do not install public keys on the server or issue CA certificates.
  They appear only for ordinary Vault key authentication.
- Agent uses identities loaded in the agent at SSH_AUTH_SOCK. Automatic mode
  tries the agent, configured local identity, default identity files and then
  password authentication; it does not enumerate all Vault keys. Those modes
  no longer present an unused Vault picker.

PRD FR-01 records these distinctions. The final focused macOS run passed 34
tests across seven suites, including source exclusivity, draft/selection
preservation, certificate validation, persistence, inline generation/import
retry, responsive host form layout and native input responsiveness. Six real
editor states were captured using temporary Vault data. Internationalization
checks passed. An additional broader run found an independent, untouched
KeychainPage generation-label layout check failure; it is not counted among
the 34 passing tests and was not changed in this authentication fix.
