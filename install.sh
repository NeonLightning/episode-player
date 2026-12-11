#!/bin/sh
set -eu

if [ "$(id -u)" -ne 0 ]; then
    echo "Run this installer as root: sudo ./install.sh" >&2
    exit 1
fi
if ! id bartman >/dev/null 2>&1; then
    echo "The bartman account must exist before installation." >&2
    exit 1
fi
if [ "$(id -u bartman)" -ne 1000 ] || [ "$(id -g bartman)" -ne 1000 ]; then
    echo "This package expects bartman to have UID and GID 1000." >&2
    exit 1
fi
if [ ! -d /boot/firmware ]; then
    echo "Raspberry Pi OS boot partition /boot/firmware is required." >&2
    exit 1
fi

REPO_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
PY_VERSION=$(python3 -c 'import sys; print(f"{sys.version_info.major}.{sys.version_info.minor}")')
PY_LIB="/usr/local/lib/python$PY_VERSION/dist-packages"

apt-get update
apt-get install -y --no-install-recommends mpv python3-gpiozero python3-lgpio python3-pil network-manager

install -d -m 755 "$PY_LIB" /usr/local/bin /usr/local/sbin
install -m 755 "$REPO_DIR/src/bin/episode-player" /usr/local/bin/episode-player
for program in episode-boot-wifi episode-usb-mount episode-usb-mount-all episode-usb-unmount; do
    install -m 755 "$REPO_DIR/src/sbin/$program" "/usr/local/sbin/$program"
done
install -m 644 "$REPO_DIR/src/python/episode_player_config.py" "$PY_LIB/episode_player_config.py"
install -m 644 "$REPO_DIR/src/python/episode_player_sidebars.py" "$PY_LIB/episode_player_sidebars.py"

install -d -o bartman -g bartman -m 755 /home/bartman/episodes /home/bartman/.config/episode-player /home/bartman/.local/state/episode-player
install -o bartman -g bartman -m 644 "$REPO_DIR/src/lua/playlist.lua" /home/bartman/.config/episode-player/playlist.lua
install -o bartman -g bartman -m 644 "$REPO_DIR/src/input/input.conf" /home/bartman/.config/episode-player/input.conf

install -d -m 755 /boot/firmware/episode-player
if [ ! -e /boot/firmware/episode-player/config.txt ]; then
    cp "$REPO_DIR/config.example.txt" /boot/firmware/episode-player/config.txt
fi
if [ ! -e /boot/episode-player ]; then
    ln -s firmware/episode-player /boot/episode-player
fi

install -m 644 "$REPO_DIR/systemd/episode-player.service" /etc/systemd/system/episode-player.service
install -m 644 "$REPO_DIR/systemd/episode-boot-wifi.service" /etc/systemd/system/episode-boot-wifi.service
install -m 644 "$REPO_DIR/systemd/episode-usb-mount-all.service" /etc/systemd/system/episode-usb-mount-all.service
install -m 644 "$REPO_DIR/systemd/episode-usb-mount@.service" /etc/systemd/system/episode-usb-mount@.service
install -m 644 "$REPO_DIR/udev/99-episode-usb.rules" /etc/udev/rules.d/99-episode-usb.rules
install -m 440 "$REPO_DIR/sudoers/episode-player-reboot" /etc/sudoers.d/episode-player-reboot
visudo -cf /etc/sudoers.d/episode-player-reboot

usermod -aG video,render,input,gpio,audio bartman
udevadm control --reload
systemctl daemon-reload
systemctl enable episode-boot-wifi.service episode-player.service
systemctl restart episode-boot-wifi.service
systemctl restart episode-player.service

echo "Installed Episode Player. Edit /boot/episode-player/config.txt, then restart episode-player.service for GPIO changes."

