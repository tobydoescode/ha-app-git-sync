#!/usr/bin/with-contenv bashio
# git.sh — Git authentication and sync operations

###############################################################################
# SSH key setup
###############################################################################
setup_ssh() {
    bashio::log.info "Setting up SSH key..."
    mkdir -p ~/.ssh
    echo "$SSH_KEY" > ~/.ssh/id_ed25519
    chmod 600 ~/.ssh/id_ed25519
    ssh-keyscan -t ed25519 github.com gitlab.com bitbucket.org >> ~/.ssh/known_hosts 2>/dev/null
    export GIT_SSH_COMMAND="ssh -i ~/.ssh/id_ed25519 -o StrictHostKeyChecking=accept-new"
}

###############################################################################
# Git token setup — rewrite URL to embed token
###############################################################################
setup_git_token() {
    bashio::log.info "Setting up git token..."
    local host
    host=$(echo "$REPOSITORY" | sed -n 's|https://\([^/]*\)/.*|\1|p')
    if [ -n "$host" ]; then
        git config --global url."https://${GIT_TOKEN}@${host}/".insteadOf "https://${host}/"
    fi
}

###############################################################################
# Handle local changes — commit to a branch, push if possible, notify
###############################################################################
handle_local_changes() {
    cd "$CONFIG_DIR"

    # Check for uncommitted changes
    if [ -z "$(git status --porcelain)" ]; then
        return 1
    fi

    local branch_name="local/changes-$(date +%Y%m%d-%H%M%S)"
    bashio::log.warning "Local changes detected. Saving to branch ${branch_name}..."

    git checkout -b "$branch_name"
    git add -A
    git commit -m "Local changes from HA UI (auto-saved by Git Sync)"

    if git push origin "$branch_name" 2>/dev/null; then
        bashio::log.info "Pushed local changes to ${branch_name}"
        notify "Git Sync" \
            "Local changes detected and pushed to branch \`${branch_name}\`. Review and merge into main if needed." \
            "git_sync_local_changes"
    else
        bashio::log.warning "Failed to push ${branch_name} — branch saved locally only"
        notify "Git Sync" \
            "Local changes detected and saved to local branch \`${branch_name}\`. Push failed — branch exists on the HA host only." \
            "git_sync_local_changes"
    fi

    # Return to tracking branch
    git checkout "$BRANCH"
    return 0
}

###############################################################################
# Git sync + apply changes
###############################################################################
sync_and_apply() {
    cd "$CONFIG_DIR"

    # First-time clone
    if [ ! -d .git ]; then
        bashio::log.info "No git repo found. Cloning ${REPOSITORY}..."
        git clone --branch "$BRANCH" "$REPOSITORY" /tmp/repo
        cp -a /tmp/repo/.git "${CONFIG_DIR}/.git"
        rm -rf /tmp/repo
        git checkout -- .
        decrypt_secrets
        bashio::log.info "Initial clone complete."
        return
    fi

    # Save any local changes (e.g. from HA UI edits) to a branch
    handle_local_changes || true

    # Capture current commit
    local old_commit
    old_commit=$(git rev-parse HEAD)

    # Fetch and pull
    bashio::log.info "Pulling from ${BRANCH}..."
    git fetch origin "$BRANCH" 2>&1 | while read -r line; do
        bashio::log.debug "$line"
    done
    git reset --hard "origin/${BRANCH}"

    local new_commit
    new_commit=$(git rev-parse HEAD)

    # No changes
    if [ "$new_commit" = "$old_commit" ]; then
        bashio::log.info "Already up to date."
        return
    fi

    bashio::log.info "Updated: ${old_commit:0:8} -> ${new_commit:0:8}"

    # Decrypt secrets if enabled
    decrypt_secrets

    # Get changed files
    local changed_files
    changed_files=$(git diff "$old_commit" "$new_commit" --name-only)
    bashio::log.info "Changed files:"
    echo "$changed_files" | while read -r f; do
        bashio::log.info "  ${f}"
    done

    # Determine actions via reload map (handles IGNORE, RESTART, and reloads)
    local actions
    actions=$(collect_reload_actions "$changed_files" "$RESTART_ON_UNKNOWN")

    if [ -z "$actions" ]; then
        bashio::log.info "All changed files are ignored. No action needed."
        return
    fi

    # Validate config before applying
    if ! validate_config; then
        return
    fi

    if echo "$actions" | grep -q "^RESTART$"; then
        restart_ha
    else
        local reload_failed="false"
        while IFS= read -r service; do
            [ -z "$service" ] && continue
            if ! call_reload_service "$service"; then
                reload_failed="true"
            fi
        done <<< "$actions"

        if [ "$reload_failed" = "true" ]; then
            bashio::log.warning "Some reloads failed. Falling back to full restart."
            restart_ha
        fi
    fi
}
