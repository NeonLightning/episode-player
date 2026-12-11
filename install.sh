#!/bin/sh
set -eu

if [ "$(id -u)" -ne 0 ]; then
    echo "Run with sudo. The installer uses SUDO_USER, or accepts PLAYER_USER=..." >&2
    exit 1
fi

PLAYER_USER=${PLAYER_USER:-${SUDO_USER:-}}
if [ -z "$PLAYER_USER" ]; then
    echo "Set PLAYER_USER to the Linux account that will own playback." >&2
    exit 1
fi
case "$PLAYER_USER" in
    *[!A-Za-z0-9_.-]*)
        echo "PLAYER_USER contains unsupported characters." >&2
        exit 1
        ;;
esac
PASSWD_ENTRY=$(getent passwd "$PLAYER_USER") || {
    echo "Linux account '$PLAYER_USER' does not exist." >&2
    exit 1
}
OLD_IFS=$IFS
IFS=:
set -- $PASSWD_ENTRY
IFS=$OLD_IFS
PLAYER_UID=$3
PLAYER_GID=$4
PLAYER_HOME=$6
if [ -z "$PLAYER_HOME" ] || [ ! -d "$PLAYER_HOME" ]; then
    echo "Account '$PLAYER_USER' has no existing home directory." >&2
    exit 1
fi
case "$PLAYER_HOME" in
    *[!A-Za-z0-9_./-]*)
        echo "The account home path contains unsupported characters." >&2
        exit 1
        ;;
esac
PLAYER_GROUP=$(getent group "$PLAYER_GID" | cut -d: -f1)
if [ -z "$PLAYER_GROUP" ]; then
    echo "Could not resolve the account's primary group." >&2
    exit 1
fi
if [ ! -d /boot/firmware ]; then
    echo "Raspberry Pi OS boot partition /boot/firmware is required." >&2
    exit 1
fi

REPO_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
PY_VERSION=$(python3 -c 'import sys; print(f"${sys.version_info.major}.${sys.version_info.minor}")')
PY_LIB="/usr/local/lib/python$PY_VERSION/dist-packages"

apt-get update
apt-get install -y --no-install-recommends mpv python3-gpiozero python3-lgpio python3-pil network-manager

install -d -m 755 "$PY_LIB" /usr/local/bin /usr/local/sbin /etc/episode-player
install -m 755 "$REPO_DIR/src/bin/episode-player" /usr/local/bin/episode-player
for program in episode-boot-wifi episode-usb-mount episode-usb-mount-all episode-usb-unmount; do
    install -m 755 "$REPO_DIR/src/sbin/$program" "/usr/local/sbin/$program"
done
install -m 644 "$REPO_DIR/src/python/episode_player_config.py" "$PY_LIB/episode_player_config.py"
install -m 644 "$REPO_DIR/src/python/episode_player_sidebars.py" "$PY_LIB/episode_player_sidebars.py"

install -d -o "$PLAYER_UID" -g "$PLAYER_GID" -m 755 "$PLAYER_HOME/episodes" "$PLAYER_HOME/.config/episode-player" "$PLAYER_HOME/.local/state/episode-player"
install -o "$PLAYER_UID" -g "$PLAYER_GID" -m 644 "$REPO_DIR/src/lua/playlist.lua" "$PLAYER_HOME/.config/episode-player/playlist.lua"
install -o "$PLAYER_UID" -g "$PLAYER_GID" -m 644 "$REPO_DIR/src/input/input.conf" "$PLAYER_HOME/.config/episode-player/input.conf"

# The FAT boot volume has one owner for all files. Match it to the selected player account.
python3 - "$PLAYER_UID" "$PLAYER_GID" <<'PYFSTAB'
import os,sys,tempfile
from pathlib import Path
path=Path("/etc/fstab")
uid,gid=sys.argv[1:3]
lines=path.read_text().splitlines(keepends=True)
updated=[]
found=False
for line in lines:
    parts=line.split()
    if len(parts)>=4 and parts[1]=="/boot/firmware" and not parts[0].startswith("#"):
        opts=[item for item in parts[3].split(",") if not item.startswith(("uid=","gid=","fmask=","dmask="))]
        opts.extend((f"uid={uid}",f"gid={gid}","fmask=0177","dmask=0022"))
        parts[3]=",".join(opts)
        ending="\n" if line.endswith("\n") else ""
        line="\t".join(parts)+ending
        found=True
    updated.append(line)
if not found:
    raise SystemExit("No /boot/firmware mount entry found in /etc/fstab.")
fd,temp=tempfile.mkstemp(dir=str(path.parent),prefix=".fstab-episode-player-")
with os.fdopen(fd,"w") as stream: stream.writelines(updated)
os.chmod(temp,0o644)
os.replace(temp,path)
PYFSTAB
mount -o remount /boot/firmware
install -d -m 755 /boot/firmware/episode-player
if [ ! -e /boot/firmware/episode-player/config.txt ]; then
    cp "$REPO_DIR/config.example.txt" /boot/firmware/episode-player/config.txt
fi
if [ ! -e /boot/episode-player ]; then
    ln -s firmware/episode-player /boot/episode-player
fi

install -m 644 "$REPO_DIR/systemd/episode-player.service" /tmp/episode-player.service.in
sed -e "s|@PLAYER_USER@|$PLAYER_USER|g" -e "s|@PLAYER_GROUP@|$PLAYER_GROUP|g" -e "s|@PLAYER_HOME@|$PLAYER_HOME|g" /tmp/episode-player.service.in > /etc/systemd/system/episode-player.service
rm -f /tmp/episode-player.service.in
install -m 644 "$REPO_DIR/systemd/episode-boot-wifi.service" /etc/systemd/system/episode-boot-wifi.service
install -m 644 "$REPO_DIR/systemd/episode-usb-mount-all.service" /etc/systemd/system/episode-usb-mount-all.service
install -m 644 "$REPO_DIR/systemd/episode-usb-mount@.service" /etc/systemd/system/episode-usb-mount@.service
install -m 644 "$REPO_DIR/udev/99-episode-usb.rules" /etc/udev/rules.d/99-episode-usb.rules
if ! getent group episode-player >/dev/null; then
    groupadd --system episode-player
fi
usermod -aG video,render,input,gpio,audio,episode-player "$PLAYER_USER"
printf 'EPISODE_PLAYER_HOME=%s\n' "$PLAYER_HOME" > /etc/default/episode-player
chmod 644 /etc/default/episode-player
install -m 440 "$REPO_DIR/sudoers/episode-player-reboot" /etc/sudoers.d/episode-player-reboot
visudo -cf /etc/sudoers.d/episode-player-reboot

udevadm control --reload
systemctl daemon-reload
systemctl enable episode-boot-wifi.service episode-player.service
systemctl restart episode-boot-wifi.service
systemctl restart episode-player.service

echo "Installed Episode Player for $PLAYER_USER. Config: /boot/episode-player/config.txt"
echo "Restart episode-player.service after changing GPIO assignments."
