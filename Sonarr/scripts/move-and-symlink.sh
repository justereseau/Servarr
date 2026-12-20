#!/bin/sh
# "Import Using Script" for Sonarr/Radarr: move the download into the library,
# then leave a symlink at the source so the torrent keeps seeding.
# The app reads the exit code and the [MoveStatus] line on stdout: any non-zero
# exit fails the import, and exit 0 alone counts as a completed move.

set -u

src="$1"
dst="$2"

# Script stdout is captured by the app (debug-only): log to the container's stdout.
if [ -w /proc/1/fd/1 ] && exec 3>> /proc/1/fd/1; then
  :
else
  exec 3>&2
fi
exec 2>&3

log() {
  echo "[move-and-symlink] $*" >&3
}

fail() {
  log "ERROR: $*"
  exit 1
}

log "Moving \"$src\" to \"$dst\""

# A symlink source is a file already imported by this script: moving the link
# would replace the library file with a link to itself.
if [ -L "$src" ]; then
  fail "source is a symlink (already imported?): \"$src\" -> \"$(readlink "$src")\""
fi
[ -f "$src" ] || fail "source is not a regular file: \"$src\""

if [ -L "$dst" ]; then
  log "Removing stale symlink at destination: \"$dst\" -> \"$(readlink "$dst")\""
  rm -f "$dst" || fail "cannot remove stale symlink: \"$dst\""
elif [ -e "$dst" ]; then
  fail "destination already exists: \"$dst\""
fi

mv "$src" "$dst" || fail "mv failed"

if [ -L "$dst" ] || [ ! -f "$dst" ]; then
  fail "destination is not a regular file after mv: \"$dst\""
fi

# The library file is safe from here: a missing link only stops seeding.
if ln -s "$dst" "$src"; then
  log "Linked \"$src\" -> \"$dst\""
else
  log "WARNING: cannot link \"$src\" -> \"$dst\", the torrent will stop seeding"
fi

echo "[MoveStatus] MoveComplete"
exit 0
