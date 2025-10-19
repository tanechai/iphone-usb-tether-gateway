#!/usr/bin/env bash
set -euo pipefail

PREFERRED_PREFIX=${PREFERRED_PREFIX:-enx}
IPHONE_SUBNET=${IPHONE_SUBNET:-172.20.10.}

mapfile -t interfaces < <(ip -o -4 addr show | awk '{print $2" " $4}')

select_iface() {
    local match_prefix=$1
    local match_subnet=$2
    for entry in "${interfaces[@]}"; do
        local ifname=${entry%% *}
        local cidr=${entry#* }
        local ip=${cidr%/*}
        if [[ -n $match_prefix && $ifname != ${match_prefix}* ]]; then
            continue
        fi
        if [[ -n $match_subnet && $ip != $match_subnet* ]]; then
            continue
        fi
        echo "$ifname"
        return 0
    done
    return 1
}

if select_iface "$PREFERRED_PREFIX" "$IPHONE_SUBNET"; then
    exit 0
fi

if select_iface "" "$IPHONE_SUBNET"; then
    exit 0
fi

# If no IPv4 address matches, fall back to first USB-style interface.
mapfile -t usb_ifaces < <(ip -o link show | awk -F": " '{print $2}' | grep -E '^enx' || true)
if [[ ${#usb_ifaces[@]} -gt 0 ]]; then
    echo "${usb_ifaces[0]}"
    exit 0
fi

echo "No iPhone tethering interface detected" >&2
exit 1
