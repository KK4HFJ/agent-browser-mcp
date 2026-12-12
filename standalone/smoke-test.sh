#!/usr/bin/env bash
# Smoke test for a running agent browser: MCP handshake, tool list, a REAL page load, noVNC.
# Usage: ./smoke-test.sh [mcp_host:port] [novnc_host:port]
#        defaults: localhost:8931 localhost:6080   (set NOVNC=skip to skip the noVNC check)
# Exit 0 = all checks passed, 1 = something failed.
set -uo pipefail
MCP="${1:-localhost:8931}"
VNC="${2:-localhost:6080}"
URL="${SMOKE_URL:-https://example.com}"
EXPECT="${SMOKE_EXPECT:-Example Domain}"
H=(-H "Content-Type: application/json" -H "Accept: application/json, text/event-stream")
fails=0
pass() { echo "PASS: $*"; }
fail() { echo "FAIL: $*"; fails=$((fails + 1)); }

hdr=$(mktemp)
init=$(curl -s --max-time 20 -D "$hdr" "${H[@]}" "http://$MCP/mcp" \
  -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"smoke-test","version":"1"}}}')
SID=$(grep -i '^mcp-session-id:' "$hdr" | awk '{print $2}' | tr -d '\r')
rm -f "$hdr"
if [[ "$init" == *serverInfo* && -n "$SID" ]]; then
  pass "MCP initialize ($(grep -o '"version":"[^"]*"' <<<"$init" | head -1))"
else
  fail "MCP initialize at http://$MCP/mcp -> ${init:0:200}"
  echo "SMOKE TEST FAIL"; exit 1
fi
curl -s --max-time 10 "${H[@]}" -H "mcp-session-id: $SID" "http://$MCP/mcp" \
  -d '{"jsonrpc":"2.0","method":"notifications/initialized"}' >/dev/null

tools=$(curl -s --max-time 20 "${H[@]}" -H "mcp-session-id: $SID" "http://$MCP/mcp" \
  -d '{"jsonrpc":"2.0","id":2,"method":"tools/list"}' | grep -o '"name":"browser_[a-z_]*"' | sort -u | wc -l)
if (( tools >= 20 )); then pass "tools/list returned $tools browser tools"; else fail "tools/list returned only $tools browser tools"; fi

# A real navigation: this is what proves Chromium itself launches.
nav=$(curl -s --max-time 120 "${H[@]}" -H "mcp-session-id: $SID" "http://$MCP/mcp" \
  -d "{\"jsonrpc\":\"2.0\",\"id\":3,\"method\":\"tools/call\",\"params\":{\"name\":\"browser_navigate\",\"arguments\":{\"url\":\"$URL\"}}}")
if [[ "$nav" == *"$EXPECT"* ]]; then pass "browser_navigate $URL shows \"$EXPECT\""; else fail "browser_navigate $URL -> ${nav:0:300}"; fi

if [[ "${NOVNC:-}" != "skip" ]]; then
  code=$(curl -s -o /dev/null --max-time 10 -w '%{http_code}' "http://$VNC/vnc.html")
  if [[ "$code" == 200 ]]; then pass "noVNC page at http://$VNC/vnc.html"; else fail "noVNC http://$VNC/vnc.html -> HTTP $code"; fi
fi

if (( fails )); then echo "SMOKE TEST FAIL ($fails)"; exit 1; fi
echo "SMOKE TEST PASS"
