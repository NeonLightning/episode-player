#!/bin/sh
set -eu
REPO_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
VERSION=$(cat "$REPO_DIR/VERSION")
mkdir -p "$REPO_DIR/dist"
LIST=$(mktemp)
ARCHIVE="$REPO_DIR/dist/episode-player-$VERSION.tar.gz"
trap 'rm -f "$LIST"' EXIT HUP INT TERM
git -C "$REPO_DIR" ls-files -co --exclude-standard -z > "$LIST"
(cd "$REPO_DIR" && tar --null --files-from="$LIST" --transform="s|^|episode-player-$VERSION/|" -czf "$ARCHIVE")
echo "$ARCHIVE"
