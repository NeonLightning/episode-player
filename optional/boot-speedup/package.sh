#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
REPO_DIR=$(CDPATH= cd -- "$SCRIPT_DIR/../.." && pwd)
VERSION=0.1.0
mkdir -p "$REPO_DIR/dist"
tar -czf "$REPO_DIR/dist/episode-player-boot-speedup-$VERSION.tar.gz" \
    --transform='s,^,episode-player-boot-speedup/,' \
    -C "$REPO_DIR" optional/boot-speedup rpi/80-zram-only.conf
echo "$REPO_DIR/dist/episode-player-boot-speedup-$VERSION.tar.gz"
