#!/bin/sh
set -eu
REPO_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
VERSION=$(cat "$REPO_DIR/VERSION")
mkdir -p "$REPO_DIR/dist"
git -C "$REPO_DIR" archive --format=tar.gz --prefix="episode-player-$VERSION/" --output="$REPO_DIR/dist/episode-player-$VERSION.tar.gz" HEAD
echo "$REPO_DIR/dist/episode-player-$VERSION.tar.gz"

