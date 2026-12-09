# Synthetic SSH agent fixture

This encrypted OpenSSH Ed25519 key was generated exclusively for automated tests.
Its public, non-secret passphrase is `harbor-agent-fixture`. It is not trusted by
any host, is never used outside the tests, and must not be used for real access.
The fixture exercises bcrypt/AES key import via Harbor's actual askpass child.
It was generated with Python cryptography and the existing libssh2 bcrypt KDF;
no additional production crypto dependency or custom algorithm is introduced.
