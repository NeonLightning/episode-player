# Episode Player

A full-screen, keyboard and GPIO controlled episode player for a Raspberry Pi Zero 2 W running Raspberry Pi OS 13. It starts mpv directly on the DRM console without a desktop session.

## Features

- Plays video files under `/home/bartman/episodes` and mounted USB drives.
- Updates the library every five seconds as files and folders change.
- Remembers episode, position, pause state, random mode, and selected folder.
- Cycles random mode through off, random within a folder, and random across all folders.
- Draws animated static, a solid color, or an image in the side bars of 4:3 video on a widescreen display.
- Reads Wi-Fi credentials and GPIO assignments from one config on the Windows-readable boot partition.

## Install

The installer targets the `bartman` account with UID/GID 1000 and Raspberry Pi OS 13. It installs mpv, gpiozero, lgpio, and Pillow from apt.

```sh
sudo ./install.sh
```

Put videos in `/home/bartman/episodes`. The installer creates `/boot/episode-player/config.txt` only if absent. Edit it on the Pi or from Windows at `episode-player/config.txt` on the boot volume. The boot volume root already has Raspberry Pi firmware's own `config.txt`; leave that file intact.

The Wi-Fi service reads the config before NetworkManager starts. Empty Wi-Fi fields leave other NetworkManager profiles available. Keep actual credentials out of Git. The sample file contains blanks.

## Controls

| Action | Keyboard | Default BCM GPIO |
| --- | --- | ---: |
| Pause or play | Down | 19 |
| Next episode | Right | 26 |
| Previous episode | Left | 5 |
| Cycle random mode | Up | 6 |
| Next show folder | N | 21 |
| All shows | A | 20 |
| Reboot | Escape | 16 |

The GPIO defaults match the Waveshare LCD HAT joystick and KEY1–KEY3. Buttons are active low and use internal pull-ups. Edit BCM numbers in `config.txt` for another setup. Restart the player after changing GPIO assignments.

## Configuration

`config.example.txt` documents every setting. The `sidebars` line accepts:

- `static` for animated TV snow.
- `#RRGGBB` for a solid color.
- A PNG, JPEG, or other Pillow supported image path. A relative path resolves beside the config file. The image fills the screen behind the video; only its side sections are drawn.

The effect applies when media reports a 4:3 aspect ratio and the display is widescreen. It leaves other aspect ratios alone. Side-bar changes are picked up while the player runs.

The boot config lives on FAT, so Windows can edit it. Linux stores it as mode 600. Runtime state is in `/home/bartman/.local/state/episode-player/`.

## Services and files

- `episode-player.service`: fullscreen playback on tty1.
- `episode-boot-wifi.service`: converts the boot config to a private NetworkManager profile.
- `episode-usb-mount@.service`: mounts USB filesystems read-only under `episodes/usb`.
- `episode-usb-mount-all.service`: scans USB devices before player startup.
- `99-episode-usb.rules`: starts a mount unit when a USB filesystem appears.
- `episode-player-reboot`: permits only the player account to run `systemctl reboot` without a password.

The optional `rpi/80-zram-only.conf` matches the current Pi's zram swap setup. It is packaged for reference and is not installed automatically.

## Source archive

After committing the repository, run `./package.sh` to create `dist/episode-player-0.1.0.tar.gz`.

