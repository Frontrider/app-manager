#!/bin/sh
set -eu
/usr/local/bin/python /usr/local/bin/localhost-synapse-configure.py
exec /start.py "$@" --config-path /data/synapse/config/homeserver.yaml
