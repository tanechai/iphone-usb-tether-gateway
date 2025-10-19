#!/usr/bin/env bash
set -euo pipefail

if [[ $EUID -ne 0 ]]; then
    echo "This uninstaller must be run as root." >&2
    exit 1
fi

PREFIX=/usr/local
LIB_DIR="$PREFIX/lib/iphone-gateway"
BIN_DIR="$PREFIX/bin"
SHARE_DIR="$PREFIX/share/iphone-gateway"
ETC_DIR=/etc/iphone-gateway
SYSTEMD_DIR=/etc/systemd/system
UDEV_DIR=/etc/udev/rules.d
UDEV_RULE="$UDEV_DIR/99-iphone-gateway.rules"
APP_ENTRY=/usr/share/applications/iphone-gateway.desktop
POLKIT_SAMPLE=/etc/polkit-1/rules.d/10-iphone-gateway.rules.example

systemctl stop iphone-gateway.service 2>/dev/null || true
mapfile -t active_units < <(systemctl list-units 'iphone-gateway-gui@*.service' --no-legend --state=active | awk '{print $1}' || true)
for unit in "${active_units[@]}"; do
    systemctl stop "$unit" || true
    systemctl disable "$unit" || true
done
systemctl disable iphone-gateway.service 2>/dev/null || true

rm -f "$SYSTEMD_DIR/iphone-gateway-gui@.service"
rm -f "$SYSTEMD_DIR/iphone-gateway.service"

rm -f "$BIN_DIR/iphone-gateway-setup" "$BIN_DIR/iphone-gateway-stop" "$BIN_DIR/iphone-gateway-gui" "$BIN_DIR/iphone-gateway-hotplug"
rm -f "$APP_ENTRY"
rm -f "$POLKIT_SAMPLE"

rm -f "$UDEV_DIR/99-iphone-gateway.rules"

rm -rf "$LIB_DIR" "$SHARE_DIR"

if [[ -d "$ETC_DIR" ]]; then
    backup="${ETC_DIR}.backup-$(date +%s)"
    mv "$ETC_DIR" "$backup"
    echo "Existing configuration preserved at $backup"
fi

systemctl daemon-reload
udevadm control --reload-rules

printf 'Uninstallation complete. Manually remove backup configuration if no longer needed.\n'
