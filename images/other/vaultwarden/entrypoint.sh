#!/bin/sh
set -eu

if [ -z "${DOMAIN:-}" ]; then
    echo "DOMAIN is not set." >&2
    exit 1
fi

domain=$DOMAIN
if ! printf '%s\n' "$domain" | grep -Eq '^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)*$'; then
    echo "The global environment domain is invalid." >&2
    exit 1
fi

scheme=https
if [ "${HTTPS_ENABLED:-on}" = "off" ]; then
    scheme=http
fi

# An empty token disables the admin panel; do not pass an invalid empty value.
if [ -z "${ADMIN_TOKEN:-}" ]; then
    unset ADMIN_TOKEN
fi

export DOMAIN="${scheme}://${domain}/vaultwarden"
exec /start.sh
