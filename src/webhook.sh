#!/usr/bin/with-contenv bashio
# webhook.sh — Webhook listener for triggering syncs

###############################################################################
# Webhook listener
###############################################################################
start_webhook_listener() {
    if [ "$WEBHOOK_ENABLED" != "true" ]; then
        return
    fi

    bashio::log.info "Starting webhook listener on port ${WEBHOOK_PORT}..."
    rm -f "$TRIGGER_FILE"

    (
        while true; do
            echo -e "HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nOK" | \
                socat - "TCP-LISTEN:${WEBHOOK_PORT},reuseaddr" > /dev/null 2>&1
            touch "$TRIGGER_FILE"
            bashio::log.info "Webhook triggered!"
        done
    ) &
    WEBHOOK_PID=$!
}
