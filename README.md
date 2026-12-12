# Episode Player

A fullscreen episode player for the Raspberry Pi Zero 2 W, built for Raspberry Pi OS Trixie. It plays videos with mpv and runs without a desktop.

## Features

- Plays videos from `~/episodes` and connected USB drives.
- Remembers playback position, pause state, and playback mode.
- Supports keyboard controls and configurable GPIO buttons.
- Includes a WebUI and a fallback Wi-Fi setup access point.
- Shows animated TV static while starting and when no videos are available.

## Get started

### Use a prebuilt image

Download the [Episode Player image](https://github.com/NeonLightning/episode-player/releases/latest/download/episode-player.img.xz) and write it to a microSD card with [Raspberry Pi Imager](https://www.raspberrypi.com/documentation/computers/imager.html).

Raspberry Pi Imager accepts compressed .xz images; choose **Use custom** to select the downloaded file.

Defaults: hostname `Player`, Linux login `episode` / `playback`, setup Wi-Fi `Episode-Player` / `playback`.

The image includes a FAT32 partition mounted at `~/episodes/internal`, which Windows can read and write. FAT32 files must be smaller than 4 GB.

On first boot, Episode Player creates the internal FAT32 partition from the SD card space left after the system image and mounts it at `~/episodes/internal`. The screen shows a preparation message, then confirms that internal storage is ready before playback starts. The Pi may reboot once to reload the new partition table. Use an 8 GB or larger card; the remaining capacity becomes the internal episode drive.

The image is built for Raspberry Pi Zero 2 W. It should also boot on Raspberry Pi 3 B+, which is supported by 64-bit Raspberry Pi OS Trixie ([supported models](https://www.raspberrypi.com/software/operating-systems/)). The custom image has only been validated on Zero 2 W. Other models listed for 64-bit Raspberry Pi OS may boot, but video playback and GPIO accessories have not been verified on them.

### Install on Raspberry Pi OS Trixie

1. Download the latest `episode-player-*.tar.gz` package from the [releases page](https://github.com/NeonLightning/episode-player/releases).
2. Extract it, open a terminal in the extracted folder, and run:
   ```sh
   sudo ./install.sh
   ```
3. Reboot when the installer finishes.

The installer uses the Linux account that ran `sudo` and sets the hostname to `Player`. It keeps that account's current password unless you set `user_password` in the config.

## Wi-Fi and WebUI

The WebUI is available on port `8080` whenever the Pi is connected to Wi-Fi. It has no login and is intended for your local network.

Episode Player tries only the client Wi-Fi details in `config.txt`. If it cannot connect, it starts the protected setup access point:

- Wi-Fi name: `Episode-Player`
- Password: `playback`
- Setup page: [http://192.168.50.1:8080](http://192.168.50.1:8080)

The setup access point has no internet connection. Once connected, use the WebUI to enter the client Wi-Fi details. The Pi will try the new network and return to the setup access point if it cannot connect.

## Configuration

Edit `/boot/episode-player/config.txt` on the Pi. On Windows, open `episode-player\config.txt` on the SD card's boot drive. Leave the boot drive's top-level Raspberry Pi `config.txt` alone.

| Setting | Description and default |
| --- | --- |
| `ssid` | Client Wi-Fi name. Blank in the supplied images. |
| `pass` | Client Wi-Fi password. Blank in the supplied images. |
| `ap_ssid` | Setup access point name. Default: `Episode-Player`. |
| `ap_pass` | Setup access point password. Default: `playback`. |
| `display_ip` | Show the current LAN or access point address on screen. Default: `false`. |
| `username` | Linux username to apply on first boot. Image default: `episode`; blank keeps the current account. |
| `user_password` | Linux password to apply on first boot. Image default: `playback`; blank keeps the current password. Cleared after first boot. |
| `playpause` | BCM GPIO for play/pause. Default: `19`. |
| `next` | BCM GPIO for next episode. Default: `26`. |
| `prev` | BCM GPIO for previous episode. Default: `5`. |
| `random` | BCM GPIO for random mode. Default: `6`. |
| `newshow` | BCM GPIO for the next show folder. Default: `21`. |
| `allshows` | BCM GPIO for switching between one folder and all folders. Default: `20`. |
| `folderpicker` | BCM GPIO for the folder browser. Default: `16`. |
| `sidebars` | 4:3-video bars: `static`, a `#RRGGBB` color, or an image path. Default: `static`. |

GPIO numbers use BCM numbering. Sidebar image paths can be absolute or relative to the config file.

## Controls

| Action | Keyboard | Default BCM GPIO |
| --- | --- | ---: |
| Play or pause | Down | 19 |
| Next episode | Right | 26 |
| Previous episode | Left | 5 |
| Cycle random mode | Up | 6 |
| Next show folder | N | 21 |
| Switch one folder/all folders | A | 20 |
| Open or close folder browser | Escape | 16 |
| Open or close hotkey help | h | - |

The GPIO defaults match the Waveshare LCD HAT joystick and KEY1-KEY3. Buttons connect to ground and use internal pull-ups.

## More details

- Random mode cycles through off, random within the current folder, and random across all folders. The all-folders control switches between the current folder tree and every folder.
- The player remembers the last episode, position, pause state, and random mode between boots. In random mode, startup selects another random episode.
- The folder browser lists folders and video files in two panes. Press Left or Right to play the selected folder or video.
- The library refreshes as files change. New files are opened after their last write is at least three seconds old. If the library becomes empty, the player returns to the static NO SIGNAL screen.
- The sidebar setting applies to 4:3 video on a widescreen display. Static runs at 15 fps; a color or image can also be used.

### Sidebar image checklist

- Put the image beside the config or in a subfolder of `episode-player` on the SD card. For example, on Windows save it as `BOOT:\episode-player\images\bars.png`.
- Set `sidebars=images/bars.png` in `episode-player/config.txt`. Relative paths start from `/boot/firmware/episode-player/` on Linux. An absolute path such as `/boot/firmware/episode-player/images/bars.png` also works. Use forward slashes in the setting.
- Use PNG or JPEG for best compatibility. BMP, GIF, TIFF, and WebP may also work when supported by the installed Pillow build. For GIF, only the first frame is shown; SVG is not supported.
- Use the same aspect ratio as the TV. For a 16:9 1080p screen, 1920x1080 is a good target; 1280x720 also works. The player scales and center-crops the image to the screen, so dimensions do not have to match exactly.
- Keep the file a few megabytes or less for smoother loading on the Pi Zero 2 W. There is no fixed file-size setting. Only the left and right strips show in the 4:3 bars; the video covers the center.

### Playback and storage

- The boot splash generates TV static directly on the framebuffer. It uses no audio or media player. The same screen displays NO SIGNAL while waiting for videos.
- USB drives mount under `~/episodes/usb`. The internal image adds `~/episodes/internal`; other filesystems are mounted when the Pi's kernel supports them.

The optional boot-speed profile is in `optional/boot-speedup/`. It is not applied by the installer.

## Build the installer package

Run `./package.sh` to create a tarball in `dist/`.
