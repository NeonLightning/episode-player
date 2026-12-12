# Episode Player

A full-screen, keyboard and GPIO controlled episode player for a Raspberry Pi Zero 2 W running Raspberry Pi OS 13. It starts mpv directly on the DRM console without a desktop session.

## Features

- Plays video files under the selected Linux user's `~/episodes` directory and mounted USB drives.
- Updates the library every five seconds as files and folders change. Newly copied videos are added after they have stopped changing and their last write is at least 3 seconds old, so an in-progress network copy is not opened for playback. If all playable files are removed, the player returns to the static NO SIGNAL screen.
- Remembers episode, position, pause state, random mode, and selected folder.
- Cycles random mode through off, random within a folder, and random across all folders. The all-shows control toggles between all folders and the current episode folder (including subfolders), keeping the current episode and position. Random mode stays enabled and adapts between folder and all-folder random.
- Draws animated static (animated at 15 fps with more dark-gray pixels), a solid color, or an image in the side bars of 4:3 video on widescreen displays.
- Opens a full-screen, two-pane folder and file browser with its hotkeys listed on screen. Pick a folder to play its subtree or pick a video to start from that file.
- Reads Wi-Fi credentials and GPIO assignments from one config on the Windows-readable boot partition.
- Starts an early boot splash before networking using generated TV static. When the episodes folder is empty, it displays the same static with centered “NO SIGNAL” text and waits for videos to be added.

## Install

**You need:** a Raspberry Pi Zero 2 W running Raspberry Pi OS 13, an internet connection, and a Linux user account on the Pi.

1. Download `episode-player-0.1.4.tar.gz` from the [latest release](https://github.com/NeonLightning/episode-player/releases/latest).
2. On the Pi, open Terminal and go to the folder where the download is saved. For the usual Downloads folder, enter:
   ```sh
   cd ~/Downloads
   ```
3. Extract the download and enter its folder:
   ```sh
   tar -xzf episode-player-0.1.4.tar.gz
   cd episode-player-0.1.4
   ```
4. Start the installer:
   ```sh
   sudo ./install.sh
   ```
5. Read the short summary and press Enter to continue. When it finishes, reboot:
   ```sh
   sudo reboot
   ```

The installer automatically uses the Linux account you ran `sudo` from. It creates that account's `episodes` folder and installs the required player, GPIO, Wi-Fi, and boot files. If it cannot identify the account, it asks for the Linux username. The installer may take a few minutes while it downloads packages.

After reboot, copy videos into `~/episodes`. To set Wi-Fi or GPIO buttons, edit `/boot/episode-player/config.txt` (on Windows, open `episode-player\config.txt` on the SD card's boot drive).

## Configuration

**Config path:** `/boot/episode-player/config.txt` on Linux. In Windows, open `episode-player\config.txt` at the root of the SD card's boot volume. The boot volume root already has Raspberry Pi firmware's own `config.txt`; leave that file intact.

The installer copies `config.example.txt` only if no user config exists. Edit the config from Linux or Windows. The FAT mount is assigned to the selected user and keeps the config private on Linux while remaining editable on Windows.

The `sidebars` setting supports:

- `static` for animated TV snow, refreshed at 15 frames per second with more dark-gray pixels.
- `#RRGGBB` for a solid color.
- An image path. A relative path resolves beside the config. The image fills the screen behind the video; its two side sections appear in the bars.

This applies when media reports a 4:3 aspect ratio and the display is wider. Bar widths are calculated from both aspect ratios. Widescreen and other aspect ratios have no overlay.

Set `ssid="..."` and `pass="..."` for Wi-Fi setup at boot. Empty fields leave existing NetworkManager profiles available. Keep credentials out of Git.

## Boot splash and no-signal screen

The early splash service is a small native program that generates dark animated TV static directly in the Raspberry Pi framebuffer. It uses no Python, GIF decoder, media player, or audio. It stays visible while the episode player starts and releases the display once mpv reports its video output is ready. If no supported videos are found in the episodes folder, it keeps showing static with centered “NO SIGNAL” text and watches for videos to be added.

The installer suppresses firmware splash graphics, kernel messages, and systemd status text on the HDMI console. SSH remains available during boot.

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
| Show hotkey list | h | — |

The GPIO defaults match the Waveshare LCD HAT joystick and KEY1–KEY3. Buttons are active low and use internal pull-ups. Escape or KEY3 opens the browser. Folders appear on the left and their direct video files on the right. Up/Down browse the active pane. In the folder pane, Right opens its files and Left starts folder playback; in the file pane, Left returns to folders and Right starts the selected video. This contextual arrow guide appears in the browser footer. Escape or KEY3 closes the browser. Press lowercase h during playback to open or close the on-screen keyboard and GPIO hotkey list. Set BCM numbers in the config and restart `episode-player.service` after changing GPIO assignments.

## Services and files

- `episode-player.service`: fullscreen playback on tty1 as the selected Linux user.
- `episode-boot-wifi.service`: converts the boot config to a private NetworkManager profile.
- `episode-usb-mount@.service`: mounts USB filesystems read-only under `~/episodes/usb`.
- `episode-usb-mount-all.service`: scans USB devices before player startup.
- `99-episode-usb.rules`: starts a mount unit when a USB filesystem appears.

The optional `rpi/80-zram-only.conf` is packaged as a reference and is not installed automatically.

The optional boot speed profile is in `optional/boot-speedup/`. It disables the completed cloud-init stages and unneeded boot services, enables zram-only swap, checks that saved Wi-Fi and SSH are working first, and has a rollback script. It is not applied by the default installer.

## Package archive

Run the package script to create a tarball from the current worktree.
