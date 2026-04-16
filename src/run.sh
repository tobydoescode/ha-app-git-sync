#!/usr/bin/with-contenv bashio
set -e

CONFIG_DIR="${CONFIG_DIR:-/config}"

source "${RELOAD_MAP_SH:-/reload_map.sh}"
source "${HA_API_SH:-/ha_api.sh}"
source "${GIT_SH:-/git.sh}"
source "${WEBHOOK_SH:-/webhook.sh}"

###############################################################################
# Read configuration
###############################################################################
REPOSITORY=$(bashio::config 'repository')
BRANCH=$(bashio::config 'branch')
SSH_KEY=$(bashio::config 'ssh_key')
GIT_TOKEN=$(bashio::config 'git_token')
POLL_INTERVAL=$(bashio::config 'poll_interval')
AUTO_RESTART=$(bashio::config 'auto_restart')
CHECK_CONFIG=$(bashio::config 'check_config')
RESTART_ON_UNKNOWN=$(bashio::config 'restart_on_unknown')
SOPS_ENABLED=$(bashio::config 'sops_enabled')
SOPS_AGE_KEY_FILE=$(bashio::config 'sops_age_key_file')
WEBHOOK_ENABLED=$(bashio::config 'webhook_enabled')
WEBHOOK_PORT=$(bashio::config 'webhook_port')

load_reload_map

TRIGGER_FILE="/tmp/webhook_trigger"
WEBHOOK_PID=""

###############################################################################
# Main
###############################################################################
bashio::log.info "Git Sync add-on starting..."

# Setup auth
if bashio::config.has_value 'ssh_key'; then
    setup_ssh
fi
if bashio::config.has_value 'git_token'; then
    setup_git_token
fi

# Start webhook listener
start_webhook_listener

# Main loop
while true; do
    sync_and_apply || bashio::log.error "Sync failed!"

    # Wait for poll interval or webhook trigger
    if [ "$WEBHOOK_ENABLED" = "true" ]; then
        elapsed=0
        while [ "$elapsed" -lt "$POLL_INTERVAL" ]; do
            if [ -f "$TRIGGER_FILE" ]; then
                rm -f "$TRIGGER_FILE"
                bashio::log.info "Webhook received, syncing now..."
                break
            fi
            sleep 1
            elapsed=$((elapsed + 1))
        done
    else
        sleep "$POLL_INTERVAL"
    fi
done
