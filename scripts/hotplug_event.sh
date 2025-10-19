#!/usr/bin/env bash
set -euo pipefail

ACTION=${1:-}
if [[ -z $ACTION ]]; then
    echo "Usage: $0 <add|remove>" >&2
    exit 1
fi

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(cd "${SCRIPT_DIR}/.." && pwd)

CONFIG_FILE=${CONFIG_FILE:-/etc/iphone-gateway/gateway.env}
if [[ ! -f "$CONFIG_FILE" ]]; then
    ALT_CONFIG="$PROJECT_ROOT/config/gateway.env"
    if [[ -f "$ALT_CONFIG" ]]; then
        CONFIG_FILE="$ALT_CONFIG"
    fi
fi

set -a
if [[ -f "$CONFIG_FILE" ]]; then
    # shellcheck disable=SC1090
    source "$CONFIG_FILE"
fi
set +a

APPLE_VENDOR_ID=${APPLE_VENDOR_ID:-05ac}
APPLE_PRODUCT_IDS=${APPLE_PRODUCT_IDS:-}
GUI_USERS=${GUI_USERS:-}
HEADLESS_AUTO_START=${HEADLESS_AUTO_START:-no}

DEVPATH=${DEVPATH:-}
if [[ -n $APPLE_PRODUCT_IDS && -n $DEVPATH ]]; then
    sysfs_path="/sys${DEVPATH}"
    if [[ -f "$sysfs_path/idProduct" ]]; then
        product_id=$(<"$sysfs_path/idProduct")
        match=0
        IFS=',' read -ra products <<< "$APPLE_PRODUCT_IDS"
        for pid in "${products[@]}"; do
            pid_trimmed=$(echo "$pid" | tr '[:lower:]' '[:upper:]' | xargs)
            if [[ ${pid_trimmed:-} == "${product_id^^}" ]]; then
                match=1
                break
            fi
        done
        if [[ $match -eq 0 ]]; then
            exit 0
        fi
    fi
fi

systemctl_cmd=$(command -v systemctl)
logger_cmd=$(command -v logger)

log() {
    if [[ -n $logger_cmd ]]; then
        "$logger_cmd" -t iphone-gateway-hotplug "$1"
    fi
}

call_systemctl() {
    local subcommand=$1
    shift
    if [[ -n $systemctl_cmd ]]; then
        "$systemctl_cmd" --no-block "$subcommand" "$@" || true
    fi
}

if [[ ${ACTION} == add ]]; then
    log "Detected iPhone tether device; starting services"
    if [[ -n $GUI_USERS ]]; then
        IFS=',' read -ra users <<< "$GUI_USERS"
        for user in "${users[@]}"; do
            user_trimmed=$(echo "$user" | xargs)
            [[ -z $user_trimmed ]] && continue
            call_systemctl start "iphone-gateway-gui@${user_trimmed}.service"
        done
    fi
    if [[ ${HEADLESS_AUTO_START,,} == "yes" ]]; then
        call_systemctl start iphone-gateway.service
    fi
else
    log "iPhone tether device removed; stopping services"
    if [[ -n $GUI_USERS ]]; then
        IFS=',' read -ra users <<< "$GUI_USERS"
        for user in "${users[@]}"; do
            user_trimmed=$(echo "$user" | xargs)
            [[ -z $user_trimmed ]] && continue
            call_systemctl stop "iphone-gateway-gui@${user_trimmed}.service"
        done
    fi
    call_systemctl stop iphone-gateway.service
fi
