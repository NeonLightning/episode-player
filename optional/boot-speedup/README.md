# Optional boot speed profile

This add-on applies the boot reductions used on the Episode Player Pi. It is
separate from the player installer and does not remove packages.

## Safety checks

Run it only after first-boot provisioning is complete. It refuses to proceed
unless NetworkManager and SSH are active, SSH is enabled, a saved Wi-Fi profile
exists, Wi-Fi is currently connected, and a persistent NetworkManager keyfile
is present. It never edits Wi-Fi credentials, Netplan, the Pi firmware config,
or SSH settings.

## Changes

The installer:

- installs the zram-only swap setting from rpi/80-zram-only.conf;
- disables cloud-init boot stages after provisioning;
- disables Bluetooth, Avahi, UDisks, and NetworkManager wait-online when present;
- disables systemd-networkd wait-online only when systemd-networkd itself is not active;
- records each unit's previous enabled and active state for rollback.

It does not disable NetworkManager, wpa_supplicant, SSH, the player, USB episode
mounting, or GPIO support. It does not install or remove apt packages.

Boot time depends on the Pi, SD card, Wi-Fi, and connected devices. The current
Pi, with these settings already applied, measured 26.1 seconds to startup.

## Install

From the source checkout:

    cd optional/boot-speedup
    sudo ./install.sh

Or extract the optional archive, then run the same script under
episode-player-boot-speedup/optional/boot-speedup.

## Roll back

    sudo ./uninstall.sh

Rollback restores only service states recorded by this add-on. It removes the
zram file only if this installer created it and the file has not since changed.
