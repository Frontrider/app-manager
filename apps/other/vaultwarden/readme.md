Vaultwarden is a self-hosted, Bitwarden-compatible password manager.

Users are invited from LLDAP. The sync service reads members of the configured
LLDAP group and creates Vaultwarden invitations using each user's `mail`
attribute. Vaultwarden cannot use the LDAP password itself because its vault
encryption is zero-knowledge; each invited user must register and choose a
separate master password. Removing someone from the LDAP group stops future
invitations but does not delete or disable their existing Vaultwarden account.

Configuration:

- Set `ADMIN_TOKEN` in the application environment to a long random value, for
  example with `openssl rand -hex 32`. Use a plain token, not an Argon2 hash,
  because the LDAP sync authenticates with the same value through the internal
  admin API.
- Create the LLDAP group named by `VAULTWARDEN_LDAP_GROUP` (default
  `vaultwarden`) and add the users who should receive a vault.
- Include an email address on each LLDAP user; it becomes their Vaultwarden
  login name.
- Adjust `LDAP_USER_BASE_DN` and `LDAP_GROUP_BASE_DN` if LLDAP uses a different
  base DN.
- Set `VAULTWARDEN_SCHEME=http` only if the stack is served without HTTPS.

Without SMTP configured, Vaultwarden still records the invitation, but no email
is sent. The invited user can open `/vaultwarden/#/signup`, register with the
invited email address, and set their master password there. The `/vaultwarden/admin`
page is restricted to members of the `lldap_admin` group and also requires the
Vaultwarden admin token.
