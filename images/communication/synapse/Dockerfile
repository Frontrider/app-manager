FROM matrixdotorg/synapse:latest

# Configuration is applied by the container on every start.
COPY entrypoint.sh /usr/local/bin/localhost-synapse-entrypoint.sh
COPY configure.py /usr/local/bin/localhost-synapse-configure.py
RUN chmod +x /usr/local/bin/localhost-synapse-entrypoint.sh \
    /usr/local/bin/localhost-synapse-configure.py

ENTRYPOINT ["/usr/local/bin/localhost-synapse-entrypoint.sh"]
CMD ["run"]
