#!/usr/bin/env bash
set -Eeuo pipefail

fail() {
    status=$?
    echo >&2
    echo "Installation stopped near line $1. Check the message above." >&2
    echo "If a package download failed, check the Pi's internet connection and run sudo ./install.sh again." >&2
    exit "$status"
}
trap 'fail "$LINENO"' ERR
trap 'exit 130' INT
trap 'exit 143' TERM

if [ "$(id -u)" -ne 0 ]; then
    echo "Please run this from the extracted Episode Player folder with:" >&2
    echo "  sudo ./install.sh" >&2
    exit 1
fi

PLAYER_USER=${PLAYER_USER:-${SUDO_USER:-}}
if [ -z "$PLAYER_USER" ]; then
    if [ -t 0 ]; then
        printf "Linux username that should own Episode Player (for example, pi): "
        IFS= read -r PLAYER_USER
    else
        echo "Could not tell which Linux account should own playback. Run with sudo from that account, or set PLAYER_USER." >&2
        exit 1
    fi
fi
if [ -z "$PLAYER_USER" ]; then
    echo "No username was entered. Nothing was installed." >&2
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
PY_VERSION=$(python3 -c 'import sys; print(f"{sys.version_info.major}.{sys.version_info.minor}")')
PY_LIB="/usr/local/lib/python$PY_VERSION/dist-packages"

echo
echo "Installing Episode Player for $PLAYER_USER."
echo "This will install the player, add it to the required device groups, configure the boot settings, and start playback."
if [ -t 0 ]; then
    printf "Continue? [Y/n] "
    IFS= read -r answer
    case "$answer" in n|N|no|NO) echo "Cancelled. Nothing was installed."; exit 0 ;; esac
fi
echo
echo "[1/5] Installing required playback and GPIO packages..."
apt-get update
apt-get install -y --no-install-recommends mpv python3-gpiozero python3-lgpio python3-pil network-manager dnsmasq-base python3-waitress
echo "[2/5] Preparing the boot splash..."
if command -v gcc >/dev/null 2>&1; then
    gcc -O2 -std=c11 -Wall -Wextra -D_DEFAULT_SOURCE \
        "$REPO_DIR/src/native/episode-player-splash.c" -o /usr/local/bin/episode-player-splash
else
    BUILD_BEFORE=$(mktemp)
    BUILD_AFTER=$(mktemp)
    dpkg-query -W -f='${binary:Package}\n' | sort > "$BUILD_BEFORE"
    apt-get install -y --no-install-recommends gcc libc6-dev
    gcc -O2 -std=c11 -Wall -Wextra -D_DEFAULT_SOURCE \
        "$REPO_DIR/src/native/episode-player-splash.c" -o /usr/local/bin/episode-player-splash
    dpkg-query -W -f='${binary:Package}\n' | sort > "$BUILD_AFTER"
    comm -13 "$BUILD_BEFORE" "$BUILD_AFTER" | xargs -r apt-get purge -y
    rm -f "$BUILD_BEFORE" "$BUILD_AFTER"
fi

echo "[3/5] Installing Episode Player files..."
install -d -m 755 "$PY_LIB" /usr/local/bin /usr/local/sbin /etc/episode-player
install -m 755 "$REPO_DIR/src/bin/episode-player" /usr/local/bin/episode-player
for program in episode-boot-wifi episode-usb-mount episode-usb-mount-all episode-usb-unmount episode-player-firstboot-user episode-player-network episode-player-network-monitor; do
    install -m 755 "$REPO_DIR/src/sbin/$program" "/usr/local/sbin/$program"
done
install -m 644 "$REPO_DIR/src/python/episode_player_config.py" "$PY_LIB/episode_player_config.py"
install -m 644 "$REPO_DIR/src/python/episode_player_sidebars.py" "$PY_LIB/episode_player_sidebars.py"
install -m 644 "$REPO_DIR/src/python/episode_player_web.py" "$PY_LIB/episode_player_web.py"

install -d -o "$PLAYER_UID" -g "$PLAYER_GID" -m 755 "$PLAYER_HOME/episodes" "$PLAYER_HOME/.config/episode-player" "$PLAYER_HOME/.local/state/episode-player"
install -o "$PLAYER_UID" -g "$PLAYER_GID" -m 644 "$REPO_DIR/src/lua/playlist.lua" "$PLAYER_HOME/.config/episode-player/playlist.lua"

echo "[4/5] Preparing the boot partition and settings file..."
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
python3 - <<'PYCONFIG'
from pathlib import Path
path = Path("/boot/firmware/episode-player/config.txt")
text = path.read_text()
if not any(line.strip().startswith("username=") for line in text.splitlines()):
    text += '\n# First-boot Linux account. Leave username blank to keep the installed account.\nusername=""\n'
if not any(line.strip().startswith("user_password=") for line in text.splitlines()):
    text += '# Optional first-boot password; cleared from this file after it is applied.\nuser_password=""\n'
if not any(line.strip().startswith("ap_ssid=") for line in text.splitlines()):
    text += '\n# Fallback setup AP defaults.\nap_ssid="Episode-Player"\nap_pass="playback"\n'
if not any(line.strip().startswith("display_ip=") for line in text.splitlines()):
    text += chr(10) + '# Show the current LAN or setup access point IP on the screen.' + chr(10) + 'display_ip="false"' + chr(10)
path.write_text(text)
PYCONFIG
hostnamectl set-hostname Player
python3 - <<'PYHOST'
from pathlib import Path
path=Path("/etc/hosts")
lines=path.read_text().splitlines()
updated=[]
found=False
for line in lines:
    parts=line.split()
    if parts and parts[0]=="127.0.1.1":
        updated.append("127.0.1.1\tPlayer")
        found=True
    else:
        updated.append(line)
if not found:
    updated.append("127.0.1.1\tPlayer")
path.write_text("\n".join(updated)+"\n")
PYHOST
if [ ! -e /boot/episode-player ]; then
    ln -s firmware/episode-player /boot/episode-player
fi

install -m 644 "$REPO_DIR/systemd/episode-player.service" /tmp/episode-player.service.in
sed -e "s|@PLAYER_USER@|$PLAYER_USER|g" -e "s|@PLAYER_GROUP@|$PLAYER_GROUP|g" -e "s|@PLAYER_HOME@|$PLAYER_HOME|g" /tmp/episode-player.service.in > /etc/systemd/system/episode-player.service
rm -f /tmp/episode-player.service.in
install -m 644 "$REPO_DIR/systemd/episode-player-firstboot-user.service" /etc/systemd/system/episode-player-firstboot-user.service
install -m 644 "$REPO_DIR/systemd/episode-player-network-fallback.service" /etc/systemd/system/episode-player-network-fallback.service
install -m 644 "$REPO_DIR/systemd/episode-player-web.service" /tmp/episode-player-web.service.in
sed -e "s|@PLAYER_USER@|$PLAYER_USER|g" -e "s|@PLAYER_GROUP@|$PLAYER_GROUP|g" /tmp/episode-player-web.service.in > /etc/systemd/system/episode-player-web.service
rm -f /tmp/episode-player-web.service.in
printf '%s ALL=(root) NOPASSWD: /usr/local/sbin/episode-player-network ""\n' "$PLAYER_USER" > /etc/sudoers.d/episode-player-network
chmod 440 /etc/sudoers.d/episode-player-network
visudo -cf /etc/sudoers.d/episode-player-network
if [ ! -e /etc/episode-player-firstboot-user.once ]; then printf 'pending\n' > /etc/episode-player-firstboot-user.once; fi
install -m 644 "$REPO_DIR/systemd/episode-player-splash.service" /tmp/episode-player-splash.service.in
sed -e "s|@PLAYER_USER@|$PLAYER_USER|g" -e "s|@PLAYER_GROUP@|$PLAYER_GROUP|g" -e "s|@PLAYER_HOME@|$PLAYER_HOME|g" /tmp/episode-player-splash.service.in > /etc/systemd/system/episode-player-splash.service
rm -f /tmp/episode-player-splash.service.in
install -m 644 "$REPO_DIR/systemd/episode-boot-wifi.service" /etc/systemd/system/episode-boot-wifi.service
install -m 644 "$REPO_DIR/systemd/episode-usb-mount-all.service" /etc/systemd/system/episode-usb-mount-all.service
install -m 644 "$REPO_DIR/systemd/episode-usb-mount@.service" /etc/systemd/system/episode-usb-mount@.service
install -m 644 "$REPO_DIR/udev/99-episode-usb.rules" /etc/udev/rules.d/99-episode-usb.rules
usermod -aG video,render,input,gpio,audio "$PLAYER_USER"
printf 'EPISODE_PLAYER_USER=%s\nEPISODE_PLAYER_GROUP=%s\nEPISODE_PLAYER_HOME=%s\n' "$PLAYER_USER" "$PLAYER_GROUP" "$PLAYER_HOME" > /etc/default/episode-player
chmod 644 /etc/default/episode-player
rm -f /etc/sudoers.d/episode-player-reboot
# Keep firmware and kernel status text off the HDMI console.
python3 - <<'PYBOOT'
from pathlib import Path
cmdline = Path("/boot/firmware/cmdline.txt")
tokens = cmdline.read_text().split()
for key, value in (("quiet", None), ("loglevel", "0"), ("logo.nologo", None),
                   ("vt.global_cursor_default", "0"), ("systemd.show_status", "false"),
                   ("udev.log_level", "0")):
    if not any(token == key or (value is not None and token.startswith(key + "=")) for token in tokens):
        tokens.append(key if value is None else key + "=" + value)
cmdline.write_text(" ".join(tokens) + "\n")
firmware = Path("/boot/firmware/config.txt")
lines = firmware.read_text().splitlines()
updated = []
found = False
for line in lines:
    if line.strip().startswith("disable_splash="):
        updated.append("disable_splash=1")
        found = True
    else:
        updated.append(line)
if not found:
    updated.append("disable_splash=1")
firmware.write_text("\n".join(updated) + "\n")
PYBOOT

echo "[5/5] Starting Episode Player..."
udevadm control --reload
systemctl daemon-reload
systemctl enable episode-boot-wifi.service episode-player-firstboot-user.service episode-player-network-fallback.service episode-player-web.service episode-player-splash.service episode-player.service
systemctl restart episode-boot-wifi.service
systemctl restart episode-player.service
systemctl restart episode-player-network-fallback.service
systemctl restart episode-player-web.service

echo
echo "Episode Player is installed for $PLAYER_USER."
echo "Add videos to: $PLAYER_HOME/episodes"
echo "Settings file: /boot/episode-player/config.txt"
echo "Edit the settings file, then reboot the Pi to apply Wi-Fi or button changes." 
