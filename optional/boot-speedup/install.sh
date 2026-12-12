#!/bin/sh
set -eu

if [ "$(id -u)" -ne 0 ]; then
    echo "Run with sudo: ./install.sh" >&2
    exit 1
fi

fail() {
    echo "Boot speedup was not applied: $*" >&2
    exit 1
}

command -v systemctl >/dev/null 2>&1 || fail "systemd is required."
command -v nmcli >/dev/null 2>&1 || fail "NetworkManager is required."
systemctl is-active --quiet NetworkManager.service ||
    fail "NetworkManager is not active."
systemctl is-active --quiet ssh.service ||
    fail "SSH is not active; refusing to risk remote access."
systemctl is-enabled --quiet ssh.service ||
    fail "SSH is not enabled; refusing to risk remote access."
nmcli -t -f TYPE connection show | grep -Fxq "802-11-wireless" ||
    fail "No saved Wi-Fi profile exists in NetworkManager."
nmcli -t -f TYPE connection show --active | grep -Fxq "802-11-wireless" ||
    fail "Wi-Fi is not connected. Connect it and retry."
if ! find /etc/NetworkManager/system-connections -maxdepth 1 -type f \
        -name "*.nmconnection" -print -quit 2>/dev/null | grep -q .; then
    fail "No persistent NetworkManager keyfile exists."
fi

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
REPO_DIR=$(CDPATH= cd -- "$SCRIPT_DIR/../.." && pwd)
ZRAM_SOURCE="$REPO_DIR/rpi/80-zram-only.conf"
ZRAM_FILE=/etc/rpi/swap.conf.d/80-zram-only.conf
STATE_DIR=/var/lib/episode-player-boot-speedup
UNIT_STATE="$STATE_DIR/units.tsv"

[ -f "$ZRAM_SOURCE" ] || fail "The packaged zram configuration is missing."
[ ! -e "$STATE_DIR" ] ||
    fail "A state directory already exists; inspect it or run uninstall.sh."

if [ -e "$ZRAM_FILE" ] && ! cmp -s "$ZRAM_SOURCE" "$ZRAM_FILE"; then
    fail "$ZRAM_FILE already contains different settings; it was left untouched."
fi

UNITS="cloud-init-local.service cloud-init-main.service cloud-init-network.service cloud-init-hotplugd.socket bluetooth.service avahi-daemon.service udisks2.service NetworkManager-wait-online.service"
if ! systemctl is-active --quiet systemd-networkd.service; then
    UNITS="$UNITS systemd-networkd-wait-online.service"
fi

install -d -m 700 "$STATE_DIR"
: > "$UNIT_STATE"
for unit in $UNITS; do
    load_state=$(systemctl show -p LoadState --value "$unit" 2>/dev/null || true)
    [ "$load_state" = "not-found" ] && continue
    enabled_state=$(systemctl is-enabled "$unit" 2>/dev/null || echo unknown)
    active_state=$(systemctl is-active "$unit" 2>/dev/null || echo inactive)
    printf '%s\t%s\t%s\n' "$unit" "$enabled_state" "$active_state" >> "$UNIT_STATE"
done
chmod 600 "$UNIT_STATE"

if [ -e "$ZRAM_FILE" ]; then
    printf 'existing\n' > "$STATE_DIR/zram-state"
else
    install -d -m 755 "$(dirname -- "$ZRAM_FILE")"
    install -m 644 "$ZRAM_SOURCE" "$ZRAM_FILE"
    printf 'created\n' > "$STATE_DIR/zram-state"
fi
sha256sum "$ZRAM_FILE" | awk '{print $1}' > "$STATE_DIR/zram-sha256"

for unit in $UNITS; do
    load_state=$(systemctl show -p LoadState --value "$unit" 2>/dev/null || true)
    [ "$load_state" = "not-found" ] && continue
    enabled_state=$(systemctl is-enabled "$unit" 2>/dev/null || true)
    case "$enabled_state" in
        enabled|enabled-runtime)
            systemctl disable "$unit"
            ;;
    esac
    active_state=$(systemctl is-active "$unit" 2>/dev/null || true)
    if [ "$active_state" = "active" ]; then
        systemctl stop "$unit"
    fi
done

systemctl daemon-reload
echo "Optional boot speed profile installed. SSH, Wi-Fi, and installed packages were preserved."
echo "Restart after confirming local access; rollback with ./uninstall.sh."
