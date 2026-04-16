#!/bin/bash
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
PASS=0
FAIL=0

###############################################################################
# Mock bashio
###############################################################################
bashio::config() {
    case "$1" in
        reload_map)
            cat "$SCRIPT_DIR/fixtures/reload_map.ini"
            ;;
    esac
}
bashio::log.info() { :; }
bashio::log.debug() { :; }
bashio::log.warning() { :; }

###############################################################################
# Source the reload map
###############################################################################
source "$ROOT_DIR/src/reload_map.sh"
load_reload_map

###############################################################################
# Test helpers
###############################################################################
assert_eq() {
    local file="$1"
    local expected="$2"
    local result
    result=$(get_reload_service "$file")
    if [ "$result" = "$expected" ]; then
        echo "  PASS: $file -> $expected"
        PASS=$((PASS + 1))
    else
        echo "  FAIL: $file -> got '$result', expected '$expected'"
        FAIL=$((FAIL + 1))
    fi
}

assert_actions() {
    local description="$1"
    local files="$2"
    local restart_on_unknown="$3"
    local expected="$4"
    local result
    result=$(collect_reload_actions "$files" "$restart_on_unknown" | sort)
    expected=$(echo "$expected" | sort)
    if [ "$result" = "$expected" ]; then
        echo "  PASS: $description"
        PASS=$((PASS + 1))
    else
        echo "  FAIL: $description"
        echo "    got:      '$result'"
        echo "    expected: '$expected'"
        FAIL=$((FAIL + 1))
    fi
}

###############################################################################
# Tests: get_reload_service
###############################################################################
echo "=== get_reload_service ==="

echo "Automations:"
assert_eq "automations.yaml" "automation/reload"
assert_eq "automations/lights.yaml" "automation/reload"
assert_eq "automation/morning.yaml" "automation/reload"

echo "Scripts:"
assert_eq "scripts.yaml" "script/reload"
assert_eq "scripts/notify.yaml" "script/reload"

echo "Scenes:"
assert_eq "scenes.yaml" "scene/reload"
assert_eq "scenes/movie.yaml" "scene/reload"

echo "Groups:"
assert_eq "groups.yaml" "group/reload"

echo "Core config:"
assert_eq "customize.yaml" "homeassistant/reload_core_config"
assert_eq "customize_glob.yaml" "homeassistant/reload_core_config"

echo "Input helpers:"
assert_eq "input_boolean.yaml" "input_boolean/reload"
assert_eq "input_booleans.yaml" "input_boolean/reload"
assert_eq "input_number.yaml" "input_number/reload"
assert_eq "input_select.yaml" "input_select/reload"
assert_eq "input_text.yaml" "input_text/reload"
assert_eq "input_datetime.yaml" "input_datetime/reload"
assert_eq "input_button.yaml" "input_button/reload"

echo "Templates:"
assert_eq "template.yaml" "template/reload"
assert_eq "templates/sensors.yaml" "template/reload"

echo "Themes:"
assert_eq "themes.yaml" "frontend/reload_themes"
assert_eq "themes/dark.yaml" "frontend/reload_themes"

echo "Other domains:"
assert_eq "zones.yaml" "zone/reload"
assert_eq "timers.yaml" "timer/reload"
assert_eq "counters.yaml" "counter/reload"
assert_eq "persons.yaml" "person/reload"
assert_eq "schedules.yaml" "schedule/reload"

echo "Restart files:"
assert_eq "configuration.yaml" "RESTART"
assert_eq "secrets.yaml" "RESTART"
assert_eq "secrets.enc.yaml" "RESTART"
assert_eq "packages/my_package.yaml" "RESTART"
assert_eq "custom_components/hacs/__init__.py" "RESTART"

echo "Ignored files:"
assert_eq ".gitignore" "IGNORE"
assert_eq ".git/config" "IGNORE"
assert_eq "README.md" "IGNORE"
assert_eq "LICENSE" "IGNORE"
assert_eq "CHANGELOG.md" "IGNORE"
assert_eq ".sops.yaml" "IGNORE"
assert_eq "ui-lovelace.yaml" "IGNORE"
assert_eq "lovelace/views.yaml" "IGNORE"
assert_eq "dashboards/energy.yaml" "IGNORE"

echo "Unknown files:"
assert_eq "random_file.txt" "UNKNOWN"
assert_eq "some/nested/thing.conf" "UNKNOWN"

###############################################################################
# Tests: collect_reload_actions
###############################################################################
echo ""
echo "=== collect_reload_actions ==="

assert_actions "single reload" \
    "automations.yaml" "true" \
    "automation/reload"

assert_actions "multiple reloads deduplicated" \
    $'automations.yaml\nautomations/lights.yaml' "true" \
    "automation/reload"

assert_actions "multiple different reloads" \
    $'automations.yaml\nscripts.yaml' "true" \
    $'automation/reload\nscript/reload'

assert_actions "restart trumps reloads" \
    $'automations.yaml\nconfiguration.yaml' "true" \
    "RESTART"

assert_actions "ignored files produce no output" \
    $'.gitignore\nREADME.md' "true" \
    ""

assert_actions "unknown with restart_on_unknown=true" \
    "random.txt" "true" \
    "RESTART"

assert_actions "unknown with restart_on_unknown=false" \
    "random.txt" "false" \
    ""

assert_actions "mixed reload + ignore" \
    $'automations.yaml\n.gitignore\nthemes/dark.yaml' "true" \
    $'automation/reload\nfrontend/reload_themes'

###############################################################################
# Results
###############################################################################
echo ""
echo "=== Results: $PASS passed, $FAIL failed ==="
[ "$FAIL" -eq 0 ] || exit 1
