#!/bin/bash
# Modes:
#   serve        - start display + noVNC + Playwright MCP server (default)
#   login [URL]  - start display + noVNC + plain Chromium on the agent's profile,
#                  so you can sign into sites by hand. Stop 'serve' first.
set -euo pipefail

export DISPLAY=:99
SCREEN="${SCREEN:-1600x1000x24}"
VNC_PASSWORD="${VNC_PASSWORD:-}"
MCP_PORT="${MCP_PORT:-8931}"
ALLOWED_HOSTS="${ALLOWED_HOSTS:-*}"
VIEWPORT="${VIEWPORT:-1600,950}"
PROFILE=/data/profile

start_display() {
    # Clear stale X lock from an unclean container stop
    rm -f /tmp/.X99-lock /tmp/.X11-unix/X99
    Xvfb :99 -screen 0 "$SCREEN" -nolisten tcp -ac >/tmp/xvfb.log 2>&1 &
    for _ in $(seq 1 50); do [ -S /tmp/.X11-unix/X99 ] && break; sleep 0.1; done
    [ -S /tmp/.X11-unix/X99 ] || { echo "Xvfb failed to start" >&2; exit 1; }

    fluxbox >/dev/null 2>&1 &

    # VNC listens on localhost only; the outside world reaches it through noVNC
    if [ -n "$VNC_PASSWORD" ]; then
        x11vnc -storepasswd "$VNC_PASSWORD" /tmp/vncpass >/dev/null
        VNC_AUTH=(-rfbauth /tmp/vncpass)
    else
        echo "WARNING: VNC_PASSWORD not set - noVNC is open to anyone who can reach port 6080" >&2
        VNC_AUTH=(-nopw)
    fi
    x11vnc -display :99 -forever -shared -localhost -rfbport 5900 \
        "${VNC_AUTH[@]}" -quiet -bg -o /tmp/x11vnc.log

    websockify --web /usr/share/novnc 6080 localhost:5900 >/tmp/novnc.log 2>&1 &
    echo "noVNC: http://<host>:6080/vnc.html"
}

# Chromium refuses to start if a previous run left its profile lock behind
clear_profile_lock() {
    rm -f "$PROFILE"/SingletonLock "$PROFILE"/SingletonSocket "$PROFILE"/SingletonCookie
}

mode="${1:-serve}"; shift || true

case "$mode" in
  serve)
    start_display
    clear_profile_lock
    echo "MCP:   http://<host>:${MCP_PORT}/mcp"
    exec node /opt/pwmcp/node_modules/@playwright/mcp/cli.js \
        --browser chromium \
        --port "$MCP_PORT" --host 0.0.0.0 \
        --allowed-hosts "$ALLOWED_HOSTS" \
        --user-data-dir "$PROFILE" \
        --shared-browser-context \
        --output-dir /data/output \
        --viewport-size "$VIEWPORT" \
        ${MCP_EXTRA_ARGS:-}
    ;;
  login)
    start_display
    clear_profile_lock
    CHROME=$(ls -d /ms-playwright/chromium-*/chrome-linux*/chrome 2>/dev/null | head -1)
    [ -x "$CHROME" ] || { echo "Chromium not found under /ms-playwright" >&2; exit 1; }
    echo "Log into your sites in the noVNC window, then close Chromium to save and exit."
    # Same cookie-store flags Playwright uses, so the agent can read these logins
    exec "$CHROME" --user-data-dir="$PROFILE" \
        --password-store=basic --use-mock-keychain \
        --no-sandbox --no-first-run --start-maximized \
        "${1:-about:blank}"
    ;;
  *)
    exec "$mode" "$@"
    ;;
esac
