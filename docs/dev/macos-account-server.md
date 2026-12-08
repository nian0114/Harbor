# macOS sync server configuration

The Account & Sync page has a separate “配置服务器” editor. Saving validates and
normalizes HTTPS or loopback HTTP, writes `sync-server.json` in the active
`HARBOR_DATA_DIR`, and does not log in or send an authentication request. The
endpoint is device-local and independent of the encrypted vault, sync scopes,
Keychain credentials, and login state; signing out preserves it.

Existing signed-in endpoints are migrated on successful sign-in or session
resume. Changing an active account's endpoint requires signing out first, so an
existing token cannot accidentally be sent to another server. Certificate trust
remains scoped to the selected server origin through the existing Keychain path.
Registration, recovery and login all use the saved endpoint. Cancel or validation
failure keeps the previous selection.
