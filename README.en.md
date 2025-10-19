# iPhone USB Tether Gateway

Japanese version: [README.md](README.md)

Turn an Ubuntu host into a transparent gateway for an iPhone USB tether, bridging it to a LAN-facing Ethernet interface and optionally launching a desktop GUI when the phone is connected.

## Features
- Automatic tether detection via udev and systemd integration
- nftables-based NAT with runtime templates (no iptables)
- dnsmasq DHCP/DNS service for the downstream router
- Tkinter GUI with start/stop controls, live status, and auto-shutdown on disconnect
- Optional headless mode for unattended routers
- Plug-and-play install/uninstall scripts with configurable templates

## Supported Platforms
Tested on **Ubuntu 22.04+**. Other systemd-based distributions should work with equivalent dependencies (nftables, dnsmasq, python3-tk) but may require adapting paths.

## Quick Start
```bash
sudo ./install/install.sh
```
The installer copies assets into `/usr/local/lib/iphone-gateway`, installs systemd units, the udev rule, and wrappers in `/usr/local/bin`. Existing `/etc/iphone-gateway/gateway.env` is preserved; otherwise a fresh copy is installed.
If the configuration file already exists and has content, a fresh template is written to `/etc/iphone-gateway/gateway.env.example` for reference.

### Configuration
Edit `/etc/iphone-gateway/gateway.env` after installation. Key options:

- `LAN_IF` – interface facing your router (example `enp4s0`)
- `LAN_CIDR` – gateway address and prefix (`192.168.137.1/24`)
- `DHCP_RANGE_START` / `DHCP_RANGE_END` – DHCP pool boundaries
- `DNS_SERVERS` – upstream resolvers (comma-separated)
- `GUI_USERS` – comma-separated desktop users for GUI auto-start
- `HEADLESS_AUTO_START` – set to `yes` to auto-run the headless service

Derived values:
- Gateway IP defaults to the host portion of `LAN_CIDR`. Override with `LAN_GATEWAY_IP` if needed.
- `RUNTIME_DIR` defaults to `/run/iphone-gateway` for generated rules/configs.

#### LAN examples
Static router (192.168.137.2):
```
LAN_CIDR="192.168.137.1/24"
DHCP_RANGE_START="192.168.137.50"
DHCP_RANGE_END="192.168.137.150"
DNS_SERVERS="1.1.1.1,8.8.8.8"
```
Router using DHCP:
```
LAN_CIDR="192.168.137.1/24"
DHCP_RANGE_START="192.168.137.10"
DHCP_RANGE_END="192.168.137.100"
```
Set the router’s WAN gateway to `192.168.137.1` (the Ubuntu host).

### Services & Automation
- **GUI mode** – Enable per-user service (replace `$USER`):
  ```bash
  sudo systemctl enable --now iphone-gateway-gui@${USER}.service
  ```
  Provide desktop session variables in `/etc/iphone-gateway/gui-${USER}.env`:
  ```
  DISPLAY=:0
  XAUTHORITY=/home/${USER}/.Xauthority
  XDG_RUNTIME_DIR=/run/user/$(id -u ${USER})
  ```
  For Wayland sessions, ensure `XDG_RUNTIME_DIR` points to the user runtime dir; add `WAYLAND_DISPLAY` if needed.

- **Headless mode** – Start the service once or enable permanently:
  ```bash
  sudo systemctl enable --now iphone-gateway.service
  ```
  When `HEADLESS_AUTO_START=yes`, the udev hot-plug helper toggles this service automatically.

- **Hot-plug behaviour** – `scripts/hotplug_event.sh` (triggered by udev) starts/stops GUI/headless services based on `GUI_USERS` and `HEADLESS_AUTO_START`. Auto-stop always flushes nftables, kills dnsmasq, and removes the LAN IP.

### Manual Operation
Use the installed wrappers:
```bash
sudo iphone-gateway-setup   # start sharing
sudo iphone-gateway-stop    # stop sharing
iphone-gateway-gui          # launch GUI manually
```
The GUI runs privileged actions through `pkexec`, preventing multiple concurrent runs via runtime locks.

### Polkit (optional)
To allow trusted users to control the gateway without repeated password prompts, add them to the `iphone-gateway` group and enable the provided rules sample:
```bash
sudo groupadd -f iphone-gateway
sudo usermod -aG iphone-gateway ${USER}
sudo cp /etc/polkit-1/rules.d/10-iphone-gateway.rules.example /etc/polkit-1/rules.d/10-iphone-gateway.rules
sudo systemctl restart polkit
```
The rule whitelists `/usr/local/lib/iphone-gateway/scripts/setup_gateway.sh` and `stop_gateway.sh` for that group.

### Logging & Troubleshooting
- GUI logs are visible inside the window and via `journalctl -u iphone-gateway-gui@${USER}.service -b`
- dnsmasq logs: `/var/log/dnsmasq-iphone.log`
- Hot-plug monitoring: `sudo udevadm monitor --udev`
- nftables state: `sudo nft list ruleset`
- Hot-plug logs: `journalctl -t iphone-gateway-hotplug`

If the GUI ends unexpectedly, check for iPhone disconnects; the app terminates automatically after stopping sharing.

### Uninstall
```bash
sudo ./install/uninstall.sh
```
Installed files are removed and `/etc/iphone-gateway` is moved to a timestamped backup for manual cleanup.

## Repository Structure
```
config/                 Default environment configuration
scripts/                Shell helpers (setup/stop/detect/hotplug)
nft/                    nftables templates
dnsmasq/                dnsmasq template
system/                 systemd, udev, polkit assets
gui/                    Tkinter application and desktop entry
install/                Install/uninstall scripts
```

## Security Notes
- nftables replaces iptables entirely; make sure other firewall tooling is disabled or layered appropriately.
- dnsmasq runs in the foreground under root; avoid conflicting instances.
- Consider enabling the optional polkit rule or another policy mechanism to reduce password prompts for trusted users.
- Review udev/systemd hooks before enabling automation in production environments.

## Changelog
See [CHANGELOG.md](CHANGELOG.md) for release history.

## License
Released under the MIT License. See [LICENSE](LICENSE).
