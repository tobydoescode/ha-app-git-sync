#!/usr/bin/with-contenv bashio
# ha_api.sh — Home Assistant Supervisor API interactions and SOPS decryption

###############################################################################
# SOPS decryption
###############################################################################
decrypt_secrets() {
    if [ "$SOPS_ENABLED" != "true" ]; then
        return
    fi

    local entry encrypted decrypted
    for entry in $(bashio::config 'sops_files'); do
        encrypted=$(echo "$entry" | sed 's/ *= */=/g' | cut -d= -f1)
        decrypted=$(echo "$entry" | sed 's/ *= */=/g' | cut -d= -f2)

        if [ ! -f "${CONFIG_DIR}/${encrypted}" ]; then
            bashio::log.debug "Not found: ${encrypted}, skipping."
            continue
        fi

        bashio::log.info "Decrypting ${encrypted} -> ${decrypted}..."
        if SOPS_AGE_KEY_FILE="$SOPS_AGE_KEY_FILE" sops -d "${CONFIG_DIR}/${encrypted}" > "${CONFIG_DIR}/${decrypted}.tmp"; then
            mv "${CONFIG_DIR}/${decrypted}.tmp" "${CONFIG_DIR}/${decrypted}"
            bashio::log.info "Decrypted: ${decrypted}"
        else
            rm -f "${CONFIG_DIR}/${decrypted}.tmp"
            bashio::log.error "Failed to decrypt ${encrypted}!"
        fi
    done
}

###############################################################################
# Raise a persistent notification in the HA UI
###############################################################################
notify() {
    local title="$1"
    local message="$2"
    local notification_id="${3:-git_sync}"
    curl -s -o /dev/null \
        -X POST \
        -H "Authorization: Bearer ${SUPERVISOR_TOKEN}" \
        -H "Content-Type: application/json" \
        -d "{\"title\": \"${title}\", \"message\": \"${message}\", \"notification_id\": \"${notification_id}\"}" \
        "http://supervisor/core/api/services/persistent_notification/create"
}

###############################################################################
# Call a reload service via the Supervisor API
###############################################################################
call_reload_service() {
    local service="$1"
    local status
    status=$(curl -s -o /dev/null -w '%{http_code}' \
        -X POST \
        -H "Authorization: Bearer ${SUPERVISOR_TOKEN}" \
        -H "Content-Type: application/json" \
        "http://supervisor/core/api/services/${service}")

    if [ "$status" -eq 200 ] || [ "$status" -eq 201 ]; then
        bashio::log.info "Reloaded: ${service}"
        return 0
    else
        bashio::log.error "Failed to reload ${service} (HTTP ${status})"
        return 1
    fi
}

###############################################################################
# Validate HA config
###############################################################################
validate_config() {
    if [ "$CHECK_CONFIG" != "true" ]; then
        return 0
    fi

    bashio::log.info "Validating configuration..."
    local result
    result=$(curl -s -w '\n%{http_code}' \
        -X POST \
        -H "Authorization: Bearer ${SUPERVISOR_TOKEN}" \
        "http://supervisor/core/check")

    local status
    status=$(echo "$result" | tail -1)
    if [ "$status" -eq 200 ]; then
        bashio::log.info "Configuration valid."
        return 0
    else
        bashio::log.error "Configuration check FAILED (HTTP ${status}). Skipping reload/restart."
        bashio::log.error "$(echo "$result" | head -n -1)"
        return 1
    fi
}

###############################################################################
# Full restart
###############################################################################
restart_ha() {
    if [ "$AUTO_RESTART" != "true" ]; then
        bashio::log.warning "Restart needed but auto_restart is disabled."
        return
    fi

    bashio::log.info "Restarting Home Assistant..."
    curl -s -X POST \
        -H "Authorization: Bearer ${SUPERVISOR_TOKEN}" \
        "http://supervisor/core/restart"
}
