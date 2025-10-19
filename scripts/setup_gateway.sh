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

required_vars=(
    LAN_IF
    LAN_CIDR
    DHCP_RANGE_START
    DHCP_RANGE_END
    DHCP_LEASE_TIME
    DNS_SERVERS
    DNSMASQ_LOG
)
for var in "${required_vars[@]}"; do
    if [[ -z ${!var:-} ]]; then
        echo "Configuration variable $var is required." >&2
        exit 1
    fi
done

LOCK_FILE="$RUNTIME_DIR/gateway.lock"
exec 200>"$LOCK_FILE"
if ! flock -n 200; then
    echo "Another gateway operation is in progress." >&2
    exit 1
fi

LAN_GATEWAY_IP=${LAN_GATEWAY_IP:-${LAN_CIDR%/*}}

if [[ -z ${LAN_IF:-} ]]; then
    echo "LAN_IF must be defined in configuration." >&2
    exit 1
fi

WAN_IF=${WAN_IF:-}
if [[ -z $WAN_IF ]]; then
    if ! WAN_IF=$("$SCRIPT_DIR/detect_iphone_iface.sh"); then
        echo "Unable to detect iPhone tether interface." >&2
        exit 1
    fi
fi

export WAN_IF LAN_IF
RULES_FILE="$RUNTIME_DIR/rules.nft"
if ! command -v envsubst >/dev/null 2>&1; then
    echo "envsubst is required but not found." >&2
    exit 1
fi

envsubst '${WAN_IF} ${LAN_IF}' < "$PROJECT_ROOT/nft/rules.tpl.nft" > "$RULES_FILE"

prev_forward=$(cat /proc/sys/net/ipv4/ip_forward)
printf '%s\n' "$prev_forward" > "$RUNTIME_DIR/ip_forward.prev"
if [[ $prev_forward -ne 1 ]]; then
    echo 1 > /proc/sys/net/ipv4/ip_forward
fi

ip link set "$LAN_IF" up
ip addr replace "$LAN_CIDR" dev "$LAN_IF"

DNS_SERVER_LINES=$(printf '%s\n' ${DNS_SERVERS//,/ } | awk 'NF {printf "server=%s\n", $1}')
if [[ -z ${DNS_SERVER_LINES// } ]]; then
    DNS_SERVER_LINES="server=1.1.1.1"
fi
export DHCP_RANGE_START DHCP_RANGE_END DHCP_LEASE_TIME LAN_GATEWAY_IP LAN_IF DNSMASQ_LOG DNS_SERVER_LINES
DNS_CONF_FILE="$RUNTIME_DIR/dnsmasq.conf"
envsubst '${LAN_IF} ${DHCP_RANGE_START} ${DHCP_RANGE_END} ${DHCP_LEASE_TIME} ${LAN_GATEWAY_IP} ${DNS_SERVER_LINES} ${DNSMASQ_LOG}' \
    < "$PROJECT_ROOT/dnsmasq/iphone-gateway.conf.tpl" > "$DNS_CONF_FILE"

touch "$DNSMASQ_LOG"
chmod 640 "$DNSMASQ_LOG"

if pgrep -x dnsmasq >/dev/null 2>&1; then
    echo "An existing dnsmasq process is running. Stop it before starting the gateway." >&2
    exit 1
fi

nft -f "$RULES_FILE"

dnsmasq --conf-file="$DNS_CONF_FILE" --keep-in-foreground --log-facility="$DNSMASQ_LOG" --pid-file="$RUNTIME_DIR/dnsmasq.pid" &
DNSMASQ_PID=$!
printf '%s\n' "$DNSMASQ_PID" > "$RUNTIME_DIR/dnsmasq.pid"
sleep 1
if ! kill -0 "$DNSMASQ_PID" >/dev/null 2>&1; then
    echo "dnsmasq failed to start." >&2
    exit 1
fi

echo "state=running" > "$RUNTIME_DIR/state"
{
    printf 'lan_if=%s\n' "$LAN_IF"
    printf 'wan_if=%s\n' "$WAN_IF"
    printf 'started_at=%s\n' "$(date --iso-8601=seconds)"
} >> "$RUNTIME_DIR/state"
chmod 644 "$RUNTIME_DIR/state"

echo "Gateway started: LAN=$LAN_IF WAN=$WAN_IF"
