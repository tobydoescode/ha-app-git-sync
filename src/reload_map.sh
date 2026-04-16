#!/usr/bin/with-contenv bashio
# reload_map.sh — Parses INI-style reload map and matches files to actions

# Parallel arrays populated by load_reload_map
RELOAD_PATTERNS=()
RELOAD_ACTIONS=()

# Parse the INI-style reload map config into parallel arrays
load_reload_map() {
    local map_text
    map_text=$(bashio::config 'reload_map')
    local current_action=""

    while IFS= read -r line; do
        # Strip whitespace
        line=$(echo "$line" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')

        # Skip empty lines
        [ -z "$line" ] && continue

        # Section header: [action]
        if [[ "$line" =~ ^\[(.+)\]$ ]]; then
            current_action="${BASH_REMATCH[1]}"
            continue
        fi

        # Pattern line
        if [ -n "$current_action" ]; then
            RELOAD_PATTERNS+=("$line")
            RELOAD_ACTIONS+=("$current_action")
        fi
    done <<< "$map_text"

    bashio::log.info "Loaded ${#RELOAD_PATTERNS[@]} reload map entries."
}

# Match a file path against the reload map.
# Returns: service endpoint, "RESTART", "IGNORE", or "UNKNOWN"
get_reload_service() {
    local file="$1"
    file="${file#./}"

    for i in "${!RELOAD_PATTERNS[@]}"; do
        # Use case for glob matching
        case "$file" in
            ${RELOAD_PATTERNS[$i]})
                echo "${RELOAD_ACTIONS[$i]}"
                return
                ;;
        esac
    done

    echo "UNKNOWN"
}

# Takes newline-separated list of changed files + restart_on_unknown flag.
# Outputs unique reload services to call, or "RESTART" if any file requires it.
collect_reload_actions() {
    local changed_files="$1"
    local restart_on_unknown="$2"
    local needs_restart="false"
    local services=""

    while IFS= read -r file; do
        [ -z "$file" ] && continue
        local action
        action=$(get_reload_service "$file")

        case "$action" in
            IGNORE)
                bashio::log.debug "Ignoring: ${file}"
                ;;
            RESTART)
                bashio::log.info "Requires restart: ${file}"
                needs_restart="true"
                ;;
            UNKNOWN)
                bashio::log.warning "Unknown file type: ${file}"
                if [ "$restart_on_unknown" = "true" ]; then
                    needs_restart="true"
                fi
                ;;
            *)
                bashio::log.info "${file} -> ${action}"
                # Deduplicate using newline-separated string
                case "$services" in
                    *"$action"*) ;;
                    *) services="${services}${action}"$'\n' ;;
                esac
                ;;
        esac
    done <<< "$changed_files"

    if [ "$needs_restart" = "true" ]; then
        echo "RESTART"
    else
        echo "$services" | sed '/^$/d'
    fi
}
