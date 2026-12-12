#!/bin/sh
set -eu

if [ "$(id -u)" -ne 0 ]; then
    echo "Run with sudo: ./uninstall.sh" >&2
    exit 1
fi

STATE_DIR=/var/lib/episode-player-boot-speedup
UNIT_STATE="$STATE_DIR/units.tsv"
ZRAM_FILE=/etc/rpi/swap.conf.d/80-zram-only.conf

[ -f "$UNIT_STATE" ] || {
    echo "No boot speed profile state was found at $STATE_DIR." >&2
    exit 1
}

while IFS="$(printf '\t')" read -r unit enabled_state active_state; do
    [ -n "$unit" ] || continue
    load_state=$(systemctl show -p LoadState --value "$unit" 2>/dev/null || true)
    [ "$load_state" = "not-found" ] && continue
    case "$enabled_state" in
        enabled|enabled-runtime)
            systemctl enable "$unit"
            ;;
    esac
    if [ "$active_state" = "active" ]; then
        systemctl start "$unit"
    fi
done < "$UNIT_STATE"

zram_state=$(cat "$STATE_DIR/zram-state" 2>/dev/null || echo existing)
if [ "$zram_state" = "created" ] && [ -f "$ZRAM_FILE" ]; then
    expected=$(cat "$STATE_DIR/zram-sha256" 2>/dev/null || true)
    actual=$(sha256sum "$ZRAM_FILE" | awk '{print $1}')
    if [ "$expected" = "$actual" ]; then
        rm -f "$ZRAM_FILE"
    else
        echo "Kept modified $ZRAM_FILE; it changed after installation." >&2
    fi
fi

systemctl daemon-reload
rm -rf "$STATE_DIR"
echo "Optional boot speed profile removed. Previous service states were restored."
