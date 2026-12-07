FROM ghcr.io/home-assistant/home-assistant:stable

COPY configuration.yaml /opt/localhost/configuration.yaml
COPY lldap-auth.py /usr/local/bin/lldap-auth.py

RUN chmod 0755 /usr/local/bin/lldap-auth.py
