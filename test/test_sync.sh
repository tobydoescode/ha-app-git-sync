#!/bin/bash
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
PASS=0
FAIL=0

###############################################################################
# Setup temp dirs
###############################################################################
TMPDIR=$(mktemp -d)
SOURCE_REPO="$TMPDIR/source"
export CONFIG_DIR="$TMPDIR/config"
export RELOAD_MAP_SH="$ROOT_DIR/src/reload_map.sh"
CURL_LOG="$TMPDIR/curl_calls.log"

trap 'rm -rf "$TMPDIR"' EXIT

###############################################################################
# Mock bashio
###############################################################################
bashio::config() {
    case "$1" in
        repository)    echo "$SOURCE_REPO" ;;
        branch)        echo "main" ;;
        reload_map)    cat "$SCRIPT_DIR/fixtures/reload_map.ini" ;;
        auto_restart)  echo "true" ;;
        check_config)  echo "false" ;;
        restart_on_unknown) echo "true" ;;
        sops_enabled)  echo "false" ;;
        sops_files)    echo "" ;;
        *)             echo "" ;;
    esac
}
bashio::config.has_value() { return 1; }
bashio::log.info() { :; }
bashio::log.debug() { :; }
bashio::log.warning() { :; }
bashio::log.error() { :; }

###############################################################################
# Mock curl — log calls instead of making HTTP requests
###############################################################################
curl() {
    local args="$*"
    echo "$args" >> "$CURL_LOG"
    # Return 200 for -w '%{http_code}' calls
    if echo "$args" | grep -q '%{http_code}'; then
        echo "200"
    fi
}
export -f curl

###############################################################################
# Source the scripts
###############################################################################
source "$ROOT_DIR/src/reload_map.sh"
source "$ROOT_DIR/src/ha_api.sh"
source "$ROOT_DIR/src/git.sh"
source "$ROOT_DIR/src/webhook.sh"
load_reload_map

# Set globals that sync_and_apply reads
REPOSITORY="$SOURCE_REPO"
BRANCH="main"
AUTO_RESTART="true"
CHECK_CONFIG="false"
RESTART_ON_UNKNOWN="true"
SOPS_ENABLED="false"

###############################################################################
# Helper: create source repo with initial files
###############################################################################
setup_repos() {
    rm -rf "$SOURCE_REPO" "$CONFIG_DIR"
    mkdir -p "$SOURCE_REPO" "$CONFIG_DIR"

    cd "$SOURCE_REPO"
    git init -b main > /dev/null 2>&1
    echo "homeassistant:" > configuration.yaml
    echo "- alias: test" > automations.yaml
    mkdir -p themes
    echo "dark: true" > themes/dark.yaml
    echo "# readme" > README.md
    echo ".git" > .gitignore
    git add -A > /dev/null 2>&1
    git commit -m "initial" > /dev/null 2>&1

    cd "$CONFIG_DIR"
    git clone "$SOURCE_REPO" . > /dev/null 2>&1
}

###############################################################################
# Helper: make a change in source repo and push
###############################################################################
change_file() {
    local file="$1"
    local content="${2:-changed}"
    cd "$SOURCE_REPO"
    mkdir -p "$(dirname "$file")"
    echo "$content" > "$file"
    git add "$file" > /dev/null 2>&1
    git commit -m "update $file" > /dev/null 2>&1
}

###############################################################################
# Helper: assert curl was called with a URL containing a string
###############################################################################
assert_curl_called() {
    local description="$1"
    local expected="$2"
    if grep -q "$expected" "$CURL_LOG" 2>/dev/null; then
        echo "  PASS: $description"
        PASS=$((PASS + 1))
    else
        echo "  FAIL: $description — expected curl call containing '$expected'"
        echo "    actual calls: $(cat "$CURL_LOG" 2>/dev/null || echo '(none)')"
        FAIL=$((FAIL + 1))
    fi
}

assert_curl_not_called() {
    local description="$1"
    if [ ! -s "$CURL_LOG" ] 2>/dev/null; then
        echo "  PASS: $description"
        PASS=$((PASS + 1))
    else
        echo "  FAIL: $description — expected no curl calls"
        echo "    actual calls: $(cat "$CURL_LOG")"
        FAIL=$((FAIL + 1))
    fi
}

reset_curl_log() {
    rm -f "$CURL_LOG"
    touch "$CURL_LOG"
}

###############################################################################
# Tests
###############################################################################
echo "=== Integration: sync_and_apply ==="

echo "Test: automation change triggers automation/reload"
setup_repos
change_file "automations.yaml" "- alias: updated"
reset_curl_log
cd "$CONFIG_DIR"
sync_and_apply
assert_curl_called "automation/reload called" "services/automation/reload"

echo ""
echo "Test: configuration.yaml change triggers restart"
setup_repos
change_file "configuration.yaml" "homeassistant: updated"
reset_curl_log
cd "$CONFIG_DIR"
sync_and_apply
assert_curl_called "core/restart called" "core/restart"

echo ""
echo "Test: ignored file only — no curl calls"
setup_repos
change_file "README.md" "updated readme"
reset_curl_log
cd "$CONFIG_DIR"
sync_and_apply
assert_curl_not_called "no API calls for ignored files"

echo ""
echo "Test: multiple reloadable files trigger multiple reloads"
setup_repos
change_file "automations.yaml" "- alias: new"
change_file "themes/dark.yaml" "dark: updated"
reset_curl_log
cd "$CONFIG_DIR"
sync_and_apply
assert_curl_called "automation/reload called" "services/automation/reload"
assert_curl_called "frontend/reload_themes called" "services/frontend/reload_themes"

echo ""
echo "Test: mixed reload + restart triggers restart only"
setup_repos
change_file "automations.yaml" "- alias: mixed"
change_file "configuration.yaml" "homeassistant: mixed"
reset_curl_log
cd "$CONFIG_DIR"
sync_and_apply
assert_curl_called "core/restart called" "core/restart"

echo ""
echo "Test: no changes — no curl calls"
setup_repos
reset_curl_log
cd "$CONFIG_DIR"
sync_and_apply
assert_curl_not_called "no API calls when up to date"

echo ""
echo "Test: unknown file triggers restart (restart_on_unknown=true)"
setup_repos
change_file "some_random_file.txt" "unknown"
reset_curl_log
cd "$CONFIG_DIR"
sync_and_apply
assert_curl_called "core/restart called for unknown file" "core/restart"

echo ""
echo "Test: local changes saved to branch before sync"
setup_repos
# Make a local edit (simulating HA UI change)
cd "$CONFIG_DIR"
echo "- alias: edited via UI" > automations.yaml
# Also make a remote change
change_file "scripts.yaml" "- alias: remote change"
reset_curl_log
cd "$CONFIG_DIR"
sync_and_apply
# Should have created a local branch
local_branches=$(git branch | grep "local/changes-")
if [ -n "$local_branches" ]; then
    echo "  PASS: local changes branch created"
    PASS=$((PASS + 1))
else
    echo "  FAIL: expected a local/changes-* branch"
    FAIL=$((FAIL + 1))
fi
# Should have notified
assert_curl_called "notification raised" "persistent_notification/create"
# Should still have synced the remote change
assert_curl_called "script/reload called after sync" "services/script/reload"

###############################################################################
# Results
###############################################################################
echo ""
echo "=== Results: $PASS passed, $FAIL failed ==="
[ "$FAIL" -eq 0 ] || exit 1
