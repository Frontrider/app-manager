FROM vaultwarden/server:latest

# Configuration is applied by the container on every start.
COPY entrypoint.sh /usr/local/bin/localhost-vaultwarden-entrypoint.sh
RUN chmod +x /usr/local/bin/localhost-vaultwarden-entrypoint.sh

ENTRYPOINT ["/usr/local/bin/localhost-vaultwarden-entrypoint.sh"]
CMD ["/start.sh"]
