# Episode Player

A full-screen, keyboard and GPIO controlled episode player for a Raspberry Pi Zero 2 W running Raspberry Pi OS 13. It starts mpv directly on the DRM console without a desktop session.

## Features

- Plays video files under the selected Linux user's `~/episodes` directory and mounted USB drives.
- Updates the library every five seconds as files and folders change.
- Remembers episode, position, pause state, random mode, and selected folder.
- Cycles random mode through off, random within a folder, and random across all folders. The all-shows control toggles between all folders and the current episode folder (including subfolders), keeping the current episode and position. Random mode stays enabled and adapts between folder and all-folder random.
- Draws animated static (15 fps while playing, frozen while paused, with more dark-gray pixels), a solid color, or an image in the side bars of 4:3 video on widescreen displays.
- Opens a full-screen, two-pane folder and file browser with its hotkeys listed on screen. Pick a folder to play its subtree or pick a video to start from that file.
- Reads Wi-Fi credentials and GPIO assignments from one config on the Windows-readable boot partition.

## Install

The installer works with any existing Linux account that has a home directory. When run with `sudo`, it uses the invoking account automatically. Override it when needed:

```sh
sudo env PLAYER_USER=yourusername ./install.sh
```

The installer creates the episode folder and user configuration directories, adds that account to the required device groups, and installs mpv, gpiozero, lgpio, Pillow, and NetworkManager support from apt.

## Configuration

**Config path:** `/boot/episode-player/config.txt` on Linux. In Windows, open `episode-player\config.txt` at the root of the SD card's boot volume. The boot volume root already has Raspberry Pi firmware's own `config.txt`; leave that file intact.

The installer copies `config.example.txt` only if no user config exists. Edit the config from Linux or Windows. The FAT mount is assigned to the selected user and keeps the config private on Linux while remaining editable on Windows.

The `sidebars` setting supports:

- `static` for animated TV snow, refreshed at 15 frames per second with more dark-gray pixels.
- `#RRGGBB` for a solid color.
- An image path. A relative path resolves beside the config. The image fills the screen behind the video; its two side sections appear in the bars.

This applies when media reports a 4:3 aspect ratio and the display is wider. Bar widths are calculated from both aspect ratios. Widescreen and other aspect ratios have no overlay.

Set `ssid="..."` and `pass="..."` for Wi-Fi setup at boot. Empty fields leave existing NetworkManager profiles available. Keep credentials out of Git.

## Controls

| Action | Keyboard | Default BCM GPIO |
| --- | --- | ---: |
| Pause or play | Down | 19 |
| Next episode | Right | 26 |
| Previous episode | Left | 5 |
| Cycle random mode | Up | 6 |
| Next show folder | N | 21 |
| All shows | A | 20 |
| Open or close the folder browser | Escape | 16 |
| Show hotkey list | ? | — |

The GPIO defaults match the Waveshare LCD HAT joystick and KEY1–KEY3. Buttons are active low and use internal pull-ups. Escape or KEY3 opens the browser. Folders appear on the left and their direct video files on the right. Up/Down browse the active pane. In the folder pane, Right opens its files and Left starts folder playback; in the file pane, Left returns to folders and Right starts the selected video. This contextual arrow guide appears in the browser footer. Escape or KEY3 closes the browser. Press ? during playback for the on-screen keyboard and GPIO hotkey list. Set BCM numbers in the config and restart `episode-player.service` after changing GPIO assignments.

## Services and files

- `episode-player.service`: fullscreen playback on tty1 as the selected Linux user.
- `episode-boot-wifi.service`: converts the boot config to a private NetworkManager profile.
- `episode-usb-mount@.service`: mounts USB filesystems read-only under `~/episodes/usb`.
- `episode-usb-mount-all.service`: scans USB devices before player startup.
- `99-episode-usb.rules`: starts a mount unit when a USB filesystem appears.

The optional `rpi/80-zram-only.conf` is packaged as a reference and is not installed automatically.

## Package archive

After committing the repository, run `./package.sh` to create `dist/episode-player-0.1.0.tar.gz`.
