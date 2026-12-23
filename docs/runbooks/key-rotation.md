# Key rotation

Which keys we hold, and how to change each one without downtime. All secrets live in Key Vault, never in files. The setting names are listed in `docs/generated/settings.md`. Azure steps here are unchecked until hosting is confirmed.

Rotate on schedule (the API lead sets it), at once if a key may have leaked (also follow [incident.md](incident.md)), and when someone with access leaves.

## Invite-link key (A9)

The API encrypts each invite link with AES-GCM before it goes into the outbox payload. The relay decrypts it, sends the email, then blanks it. So an old key is only needed while links encrypted with it still wait to be sent.

This procedure assumes `giv.core.crypto` can decrypt with an older key while it encrypts with the current one. Check the settings reference before you start.

1. Create a new random 256-bit key in Key Vault.
2. Make it the current encryption key, and keep the old key for decryption only.
3. Restart the API, the worker and the jobs, so they read the new settings.
4. Wait until no row encrypted with the old key still waits to be sent: no `pending` or `failed` email rows older than the change, apart from cancelled ones ([stuck-outbox.md](stuck-outbox.md)).
5. Remove the old key from the settings, restart, then disable it in Key Vault.

## Database logins

- Prefer managed identity for the API, the worker and the jobs (unchecked for Azure Database for PostgreSQL with Entra authentication).
- If passwords are used: the database owner sets a new password on the login role, you update Key Vault, restart the containers, then the old password is retired.

## Sign-in keys

Entra rotates its own signing keys. The API's key cache fetches a new key as soon as a token names one it has not seen, so nothing needs doing. If calls fail with key errors just after a rotation, restart the API to clear the cache.

## Email service

Prefer managed identity for Azure Communication Services (unchecked). If a connection string is used, rotate it like a password: new value in Key Vault, restart, then revoke the old one.

## Afterwards

- Smoke test, as in [deploy.md](deploy.md), step 6.
- Note the date of the rotation, never the key, in the team's operations log.
