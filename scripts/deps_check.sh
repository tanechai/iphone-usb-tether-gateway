#!/usr/bin/env bash
set -euo pipefail

missing=()
commands=(nft dnsmasq envsubst ip awk)

for cmd in "${commands[@]}"; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        missing+=("$cmd")
    fi
done

if ! python3 -c "import tkinter" >/dev/null 2>&1; then
    missing+=("python3-tk")
fi

if [[ ${#missing[@]} -gt 0 ]]; then
    printf 'Missing dependencies: %s\n' "${missing[*]}" >&2
    exit 1
fi

echo "All dependencies satisfied."
