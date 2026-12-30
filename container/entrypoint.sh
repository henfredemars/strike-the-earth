#!/bin/bash
# Start the virtual display, noVNC bridge, and Dwarf Fortress + DFHack.
set -euo pipefail

export DISPLAY=:99
export HOME=/opt/df-home
export PATH="/opt/df:${PATH}"

RUN_DIR=/opt/df-run
LOG_DIR=/opt/df-logs
CFG_DIR=/opt/df/dfhack-config
INIT_DIR=/opt/df/data/init
INIT_DEFAULTS=/opt/df/data/init.defaults

mkdir -p "$RUN_DIR" "$LOG_DIR" "$CFG_DIR/scripts" "$HOME" /opt/df/save

# Seed persistent config/init directories on first run. Copy contents only:
# keeping permissions fails where the host folder carries access lists.
if [ -d "$INIT_DEFAULTS" ]; then
    for f in "$INIT_DEFAULTS"/*; do
        [ -e "$f" ] || continue
        base=$(basename "$f")
        if [ ! -e "$INIT_DIR/$base" ]; then
            cp -r "$f" "$INIT_DIR/$base"
        fi
    done
fi
if [ ! -e "$INIT_DIR/init.txt" ] && [ -e "$INIT_DIR/init_default.txt" ]; then
    cp -r "$INIT_DIR/init_default.txt" "$INIT_DIR/init.txt"
    sed -i \
        -e 's/^\[SOUND:.*/[SOUND:NO]/' \
        -e 's/^\[WINDOWED:.*/[WINDOWED:NO]/' \
        -e 's/^\[PRINT_MODE:.*/[PRINT_MODE:2D]/' \
        -e 's/^\[USE_CLASSIC_ASCII:.*/[USE_CLASSIC_ASCII:YES]/' \
        -e 's/^\[TEXTURE_PARAM:.*/[TEXTURE_PARAM:NEAREST]/' \
        "$INIT_DIR/init.txt"
fi

# Speed: cap the game at 50 real frames a second and let DFHack's timestream
# simulate up to 200. Set in the running game on each map load, because DF does
# not take FPS_CAP from data/init/init.txt.
printf '%s\n' ':lua df.global.init.fps_cap=50; df.global.enabler.fps=50' \
    'enable timestream' 'timestream set fps 200' >"$INIT_DIR/onMapLoad.df-speed.init"

# DFHack config defaults are normally seeded by DFHack itself; make sure the
# critical files exist even if the mounted config directory is empty.
if [ ! -e "$CFG_DIR/script-paths.txt" ] && [ -d /opt/df/hack/data/dfhack-config-defaults ]; then
    cp -rn /opt/df/hack/data/dfhack-config-defaults/. "$CFG_DIR/" 2>/dev/null || true
fi
if [ ! -e "$CFG_DIR/remote-server.json" ]; then
    printf '%s\n' '{"allow_remote": false, "port": 5000}' > "$CFG_DIR/remote-server.json"
fi
mkdir -p "$CFG_DIR/scripts"
# Seeded defaults come from the image with uid 1000; normalize to container root
# (the host ai user) so the mounted directories stay editable on the host.
chown -R 0:0 "$CFG_DIR" "$INIT_DIR" "$HOME" 2>/dev/null || true
chmod -R u+rwX,g+rX,o+rX "$CFG_DIR" "$INIT_DIR" 2>/dev/null || true

# Clean stale X lock from an unclean container stop.
rm -f /tmp/.X99-lock /tmp/.X11-unix/X99

# Xvfb: software-rendered virtual display.
Xvfb :99 -screen 0 "1200x800x24" -nolisten tcp -ac +extension GLX +render -noreset \
    >"$LOG_DIR/xvfb.log" 2>&1 &
XVFB_PID=$!
for _ in $(seq 1 600); do
    [ -S /tmp/.X11-unix/X99 ] && break
    sleep 0.1
done
if [ ! -S /tmp/.X11-unix/X99 ]; then
    echo "Xvfb failed to start" >&2
    exit 1
fi

# Silence the X bell/screensaver on the virtual display (noVNC has no audio
# channel, but X bell events can still surface as browser/desktop beeps).
xset -b s off -dpms >/dev/null 2>&1 || true

# Openbox manages focus, but its per-app rules disable decorations and make DF
# a fullscreen top-level window matching the 1200x800 Xvfb screen.
openbox --config-file /opt/df-container/openbox-rc.xml --sm-disable \
    >"$LOG_DIR/openbox.log" 2>&1 &

# VNC is reachable only on container loopback and bridged to the browser by
# websockify. The host publishes only 127.0.0.1:6080. Local-only, no password.
x11vnc -display :99 -localhost -rfbport 5900 -forever -shared -noxdamage -quiet \
    >"$LOG_DIR/x11vnc.log" 2>&1 &
for _ in $(seq 1 600); do
    (echo >/dev/tcp/127.0.0.1/5900) 2>/dev/null && break
    sleep 0.1
done

websockify --web=/usr/share/novnc 0.0.0.0:6080 127.0.0.1:5900 \
    >"$LOG_DIR/websockify.log" 2>&1 &

echo "=== Dwarf Fortress + DFHack starting at $(date -Is) ===" >>"$LOG_DIR/dfhack.out"
exec /opt/df/dfhack >>"$LOG_DIR/dfhack.out" 2>&1
