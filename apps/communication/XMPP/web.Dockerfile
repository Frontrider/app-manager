FROM nioc/xmpp-web:latest

# @xmpp/client generates the user-agent stanza ID with crypto.randomUUID().
# Browsers only expose randomUUID() in secure contexts, so the web client
# breaks when it is served over plain HTTP. getRandomValues() is available in
# insecure contexts and is sufficient for this stanza ID.
RUN set -eux; \
    files="$(grep -rl 'globalThis\.crypto\.randomUUID()' /usr/share/nginx/html || true)"; \
    if [ -n "$files" ]; then \
        sed -i 's|globalThis\.crypto\.randomUUID()|(globalThis.crypto.getRandomValues(new Uint8Array(8)).reduce(function (id, byte) { return id + byte.toString(16).padStart(2, "0"); }, "xmpp-web-"))|g' $files; \
    fi; \
    ! grep -rq 'globalThis\.crypto\.randomUUID()' /usr/share/nginx/html
