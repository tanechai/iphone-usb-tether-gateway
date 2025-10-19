#!/usr/bin/env bash
set -euo pipefail

if [[ $EUID -ne 0 ]]; then
    echo "This script must be run as root." >&2
    exit 1
fi

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(cd "${SCRIPT_DIR}/.." && pwd)

CONFIG_FILE=${CONFIG_FILE:-/etc/iphone-gateway/gateway.env}
if [[ ! -f "$CONFIG_FILE" ]]; then
    ALT_CONFIG="$PROJECT_ROOT/config/gateway.env"
    if [[ -f "$ALT_CONFIG" ]]; then
        CONFIG_FILE="$ALT_CONFIG"
    else
        echo "Configuration file not found: $CONFIG_FILE" >&2
        exit 1
    fi
fi

set -a
# shellcheck disable=SC1090
source "$CONFIG_FILE"
set +a

RUNTIME_DIR=${RUNTIME_DIR:-/run/iphone-gateway}
mkdir -p "$RUNTIME_DIR"
chmod 755 "$RUNTIME_DIR"

LOCK_FILE="$RUNTIME_DIR/gateway.lock"
exec 200>"$LOCK_FILE"
if ! flock -n 200; then
    echo "Another gateway operation is in progress." >&2
    exit 1
fi

if [[ -z ${LAN_IF:-} || -z ${LAN_CIDR:-} ]]; then
    echo "Configuration must provide LAN_IF and LAN_CIDR." >&2
    exit 1
fi

DNS_CONF_FILE="$RUNTIME_DIR/dnsmasq.conf"

if [[ -f "$RUNTIME_DIR/dnsmasq.pid" ]]; then
    read -r dns_pid < "$RUNTIME_DIR/dnsmasq.pid"
    if [[ -n ${dns_pid:-} ]] && kill -0 "$dns_pid" >/dev/null 2>&1; then
        kill "$dns_pid"
        wait "$dns_pid" 2>/dev/null || true
    fi
    rm -f "$RUNTIME_DIR/dnsmasq.pid"
fi

if [[ -f "$DNS_CONF_FILE" ]]; then
    mapfile -t extra_pids < <(pgrep -f "dnsmasq.*$DNS_CONF_FILE" || true)
    for pid in "${extra_pids[@]}"; do
        if [[ -n $pid ]]; then
            kill "$pid" 2>/dev/null || true
            wait "$pid" 2>/dev/null || true
        fi
    done
fi

if [[ -f "$RUNTIME_DIR/ip_forward.prev" ]]; then
    prev_forward=$(cat "$RUNTIME_DIR/ip_forward.prev")
    echo "$prev_forward" > /proc/sys/net/ipv4/ip_forward
    rm -f "$RUNTIME_DIR/ip_forward.prev"
fi

nft flush ruleset || true

ip addr del "$LAN_CIDR" dev "$LAN_IF" 2>/dev/null || true

rm -f "$RUNTIME_DIR/state"

if [[ -d "$RUNTIME_DIR" ]]; then
    find "$RUNTIME_DIR" -mindepth 1 -maxdepth 1 -type f -delete 2>/dev/null || true
fi

echo "Gateway stopped."
