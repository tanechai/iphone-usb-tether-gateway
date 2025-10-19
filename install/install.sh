#!/usr/bin/env bash
set -euo pipefail

if [[ $EUID -ne 0 ]]; then
    echo "This installer must be run as root." >&2
    exit 1
fi

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(cd "${SCRIPT_DIR}/.." && pwd)

PREFIX=/usr/local
LIB_DIR="$PREFIX/lib/iphone-gateway"
BIN_DIR="$PREFIX/bin"
SHARE_DIR="$PREFIX/share/iphone-gateway"
ETC_DIR=/etc/iphone-gateway
SYSTEMD_DIR=/etc/systemd/system
UDEV_DIR=/etc/udev/rules.d
APP_DIR=/usr/share/applications
POLKIT_DIR=/etc/polkit-1/rules.d

mkdir -p "$LIB_DIR" "$LIB_DIR/scripts" "$LIB_DIR/gui" "$LIB_DIR/nft" "$LIB_DIR/dnsmasq" "$LIB_DIR/system"
mkdir -p "$SHARE_DIR"
mkdir -p "$ETC_DIR" "$SYSTEMD_DIR" "$UDEV_DIR" "$APP_DIR" "$POLKIT_DIR" "$BIN_DIR"

# Check dependencies
if ! "$PROJECT_ROOT/scripts/deps_check.sh" >/dev/null; then
    echo "Warning: some dependencies are missing. Please review above output." >&2
fi

# Copy scripts
install -Dm755 "$PROJECT_ROOT/scripts/setup_gateway.sh" "$LIB_DIR/scripts/setup_gateway.sh"
install -Dm755 "$PROJECT_ROOT/scripts/stop_gateway.sh" "$LIB_DIR/scripts/stop_gateway.sh"
install -Dm755 "$PROJECT_ROOT/scripts/detect_iphone_iface.sh" "$LIB_DIR/scripts/detect_iphone_iface.sh"
install -Dm755 "$PROJECT_ROOT/scripts/deps_check.sh" "$LIB_DIR/scripts/deps_check.sh"
install -Dm755 "$PROJECT_ROOT/scripts/hotplug_event.sh" "$LIB_DIR/scripts/hotplug_event.sh"

# Copy templates
install -Dm644 "$PROJECT_ROOT/nft/rules.tpl.nft" "$LIB_DIR/nft/rules.tpl.nft"
install -Dm644 "$PROJECT_ROOT/dnsmasq/iphone-gateway.conf.tpl" "$LIB_DIR/dnsmasq/iphone-gateway.conf.tpl"

# Copy GUI assets
install -Dm755 "$PROJECT_ROOT/gui/iphone_gateway_gui.py" "$LIB_DIR/gui/iphone_gateway_gui.py"
install -Dm644 "$PROJECT_ROOT/gui/requirements.txt" "$LIB_DIR/gui/requirements.txt"
install -Dm644 "$PROJECT_ROOT/gui/desktop/iphone-gateway.desktop" "$SHARE_DIR/iphone-gateway.desktop"

# Copy system files
install -Dm644 "$PROJECT_ROOT/system/iphone-gateway-gui@.service" "$LIB_DIR/system/iphone-gateway-gui@.service"
install -Dm644 "$PROJECT_ROOT/system/iphone-gateway.service" "$LIB_DIR/system/iphone-gateway.service"
install -Dm644 "$PROJECT_ROOT/system/udev/99-iphone-gateway.rules" "$LIB_DIR/system/99-iphone-gateway.rules.tpl"
install -Dm644 "$PROJECT_ROOT/system/polkit/10-iphone-gateway.rules" "$LIB_DIR/system/10-iphone-gateway.rules"

# Install configuration
CONFIG_SRC="$PROJECT_ROOT/config/gateway.env"
CONFIG_DST="$ETC_DIR/gateway.env"
if [[ ! -f "$CONFIG_DST" || ! -s "$CONFIG_DST" ]]; then
    install -Dm640 "$CONFIG_SRC" "$CONFIG_DST"
else
    install -Dm640 "$CONFIG_SRC" "$ETC_DIR/gateway.env.example"
fi

# Export config for templating
set +u
# shellcheck disable=SC1091
source "$CONFIG_DST"
set -u
APPLE_VENDOR_ID=${APPLE_VENDOR_ID:-05ac}

export APPLE_VENDOR_ID
envsubst '${APPLE_VENDOR_ID}' < "$LIB_DIR/system/99-iphone-gateway.rules.tpl" > "$UDEV_DIR/99-iphone-gateway.rules"
chmod 644 "$UDEV_DIR/99-iphone-gateway.rules"

# Deploy systemd units
install -Dm644 "$LIB_DIR/system/iphone-gateway-gui@.service" "$SYSTEMD_DIR/iphone-gateway-gui@.service"
install -Dm644 "$LIB_DIR/system/iphone-gateway.service" "$SYSTEMD_DIR/iphone-gateway.service"

# Desktop entry
install -Dm644 "$SHARE_DIR/iphone-gateway.desktop" "$APP_DIR/iphone-gateway.desktop"

# Optional polkit rule (installed disabled by default)
POLKIT_SAMPLE="$POLKIT_DIR/10-iphone-gateway.rules.example"
install -Dm644 "$LIB_DIR/system/10-iphone-gateway.rules" "$POLKIT_SAMPLE"

# Wrapper scripts in /usr/local/bin
cat <<'EOS' > "$BIN_DIR/iphone-gateway-setup"
#!/usr/bin/env bash
exec /usr/local/lib/iphone-gateway/scripts/setup_gateway.sh "$@"
EOS
chmod 755 "$BIN_DIR/iphone-gateway-setup"

cat <<'EOS' > "$BIN_DIR/iphone-gateway-stop"
#!/usr/bin/env bash
exec /usr/local/lib/iphone-gateway/scripts/stop_gateway.sh "$@"
EOS
chmod 755 "$BIN_DIR/iphone-gateway-stop"

cat <<'EOS' > "$BIN_DIR/iphone-gateway-gui"
#!/usr/bin/env bash
exec /usr/bin/python3 /usr/local/lib/iphone-gateway/gui/iphone_gateway_gui.py "$@"
EOS
chmod 755 "$BIN_DIR/iphone-gateway-gui"

# Hotplug handler wrapper (optional)
cat <<'EOS' > "$BIN_DIR/iphone-gateway-hotplug"
#!/usr/bin/env bash
exec /usr/local/lib/iphone-gateway/scripts/hotplug_event.sh "$@"
EOS
chmod 755 "$BIN_DIR/iphone-gateway-hotplug"

systemctl daemon-reload
udevadm control --reload-rules

printf '\nInstallation complete.\n'
printf 'Edit %s to adjust network parameters.\n' "$CONFIG_DST"
printf 'Enable GUI service: sudo systemctl enable --now iphone-gateway-gui@<user>.service\n'
printf 'Enable headless service: sudo systemctl enable --now iphone-gateway.service\n'
printf 'After adjusting GUI environment, create /etc/iphone-gateway/gui-<user>.env with DISPLAY etc.\n'
