#!/bin/bash
# Starts Lectern in a headless mutter on a private D-Bus session with the accessibility bus running,
# opens a deck, and inspects the accessibility tree (tools/a11y-check.py).
# It never touches the real session: its D-Bus, accessibility bus and runtime directory are private.
# Usage: tools/a11y-check.sh [deck]   (run in the toolbox; BUILD defaults to /tmp/cbuild)
set -u
BUILD=${BUILD:-/tmp/cbuild}
HERE=$(cd "$(dirname "$0")" && pwd)
DOC=${1:-$HERE/../test/fixtures/deck.deckcraft}
SOCKET=lectern-a11y-$$
# A runtime directory of its own, exported before the bus starts so the services it activates inherit it. With the
# live one, a second document portal mounts over /run/user/UID/doc and takes the live mount with it when it exits,
# and Flatpak apps stop opening.
# The accessibility bus socket lives there too (at-spi).
XDG_RUNTIME_DIR=$(mktemp -d) || exit
export XDG_RUNTIME_DIR
trap 'rm -rf --one-file-system "$XDG_RUNTIME_DIR"' EXIT
dbus-run-session -- bash -c '
    unset DISPLAY WAYLAND_DISPLAY GTK_A11Y NO_AT_BRIDGE
    mutter --headless --wayland --no-x11 --virtual-monitor 1280x800 --wayland-display='"$SOCKET"' \
        >/tmp/'"$SOCKET"'.log 2>&1 &
    mutter_pid=$!
    for _ in $(seq 50); do [ -S "$XDG_RUNTIME_DIR/'"$SOCKET"'" ] && break; sleep 0.2; done
    /usr/libexec/at-spi-bus-launcher --launch-immediately >/tmp/'"$SOCKET"'-atspi.log 2>&1 &
    /usr/libexec/at-spi2-registryd >/tmp/'"$SOCKET"'-registry.log 2>&1 &
    sleep 1
    export WAYLAND_DISPLAY='"$SOCKET"' GDK_BACKEND=wayland LECTERN_HEADLESS=1 GSETTINGS_BACKEND=memory GSETTINGS_SCHEMA_DIR='"$BUILD"'/data
    '"$BUILD"'/com.oculusdesktop.lectern "'"$DOC"'" >/tmp/'"$SOCKET"'-app.log 2>&1 &
    app_pid=$!
    python3 '"$HERE"'/a11y-check.py ${A11Y_ARGS:-}
    status=$?
    kill $(jobs -p) 2>/dev/null
    sleep 1
    exit $status
'
