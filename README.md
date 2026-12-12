# Agent Browser MCP

[![checks](https://github.com/KK4HFJ/agent-browser-mcp/actions/workflows/checks.yml/badge.svg)](https://github.com/KK4HFJ/agent-browser-mcp/actions/workflows/checks.yml) ![license: MIT](https://img.shields.io/badge/license-MIT-blue)

A dedicated, always-on Chromium that AI agents drive over MCP, so Claude, n8n or any MCP client can browse **by page elements**, not screenshots, **without taking over your own browser**. You log it into your sites once; it keeps those sessions in its own profile.

> **Setting this up with an AI assistant?** Point it at [AGENTS.md](AGENTS.md). That file walks it through checks, setup, verification and known faults, one step at a time.

```
   you ── https://browser.example.com ──► Traefik (basic auth) ──► chrome (web desktop :3000)
                                                                     │  same network namespace
   n8n / Claude ── lock flow ──► http://agent-chrome:8931/mcp ──► playwright-mcp ──CDP :9222──┘
```

### A real run of the lane lock

These are three calls through the n8n lock workflow on a live two-lane deployment (2026-12-12), trimmed for length:

```text
→ {"lane":2, "owner":"readme-demo", "tool":"browser_navigate", "args":{"url":"https://example.com"}}
← ### Ran Playwright code
  await page.goto('https://example.com');
  ### Page
  - Page URL: https://example.com/
  - Page Title: Example Domain                                      (2.6 s)

→ {"lane":2, "owner":"other-agent", "tool":"browser_snapshot", "args":{}}
← Error: Lane 2 is locked by readme-demo for another 585 s           (43 ms, browser untouched)

→ {"lane":2, "owner":"readme-demo", "tool":"__release"}
← {"released":"lane 2"}
```

The second agent is refused before it can touch the first agent's tab. That's the failure this design exists to prevent.

Two ways to run it:

| | `vps/` (what runs in production) | `standalone/` |
|---|---|---|
| Browser | `linuxserver/chromium`: real Chromium with a web desktop | Own image: Chromium under Xvfb with noVNC |
| MCP | Microsoft's `playwright/mcp` image attached over CDP | Playwright MCP 0.0.86 inside the same image |
| Access | Behind Traefik with basic auth; MCP stays on the Docker network | Ports on localhost, published with Tailscale Serve |
| Fits | A VPS that already runs n8n + Traefik | A Pi 5, a mini PC, or any Docker host |
| Several lanes | Yes, one env file per lane | Copy the service |

`n8n/` holds the **lanes + lock** workflow: a small relay that lets several agents share the browsers without stepping on each other.

## vps/: Traefik host (n8n VPS)

**Needs:** Docker with Compose v2, Traefik on an external Docker network (here `n8n_default`, the one n8n's stack creates), a Let's Encrypt cert resolver, and a **basic-auth middleware**. The web desktop is a browser logged in as you, so it must never be open.

1. **DNS:** point an A record (e.g. `browser.example.com`) at the server *before* the first start, so Traefik's first certificate request succeeds. Traefik doesn't retry a failed request on its own; if it fails, rename `ROUTER_NAME` and restart.
2. **Configure:**
   ```bash
   cd vps
   cp .env.example .env        # set BROWSER_HOST, and your Traefik names if they differ
   docker compose --env-file .env up -d
   ```
3. **Log the browser into your sites:** open `https://browser.example.com`, pass the basic-auth prompt, and sign in to each site in the Chromium on that desktop. The logins persist in the `CONFIG_VOLUME` volume.
4. **Second lane (optional):**
   ```bash
   cp lane2.env.example lane2.env     # browser2.example.com, agent-chrome-2, own profile volume
   docker compose --env-file lane2.env up -d
   ```

**MCP endpoints** (Docker network only, never published): `http://agent-chrome:8931/mcp`, and `http://agent-chrome-2:8931/mcp` for lane 2. Playwright MCP shares the `chrome` container's network, which is why its address is the chrome container's name.

**On Hostinger's Docker Manager**, which takes a single compose file with no `.env`, paste the compose with the `${...}` values filled in, or set them as project environment variables.

### Why the `unlock-profile` helper exists
Recreating the container left Chromium's `SingletonLock` in the profile, and the new container (with a new hostname) refused to start Chromium because it thought the profile was in use by another machine. The fix has two parts: a fixed `hostname:`, and a one-shot busybox step that deletes the three `Singleton*` files before Chromium starts.

## n8n/: lanes + lock relay

`agent-browser-lanes-lock.json` is a webhook → lock check → Playwright MCP Client workflow. Body:

```json
{ "lane": 1, "owner": "claude-instructables", "tool": "browser_navigate", "args": { "url": "https://example.com" } }
```

- A lane is held by one `owner` at a time. Each call renews a **10-minute sliding lease**; a call from a different owner is refused with "Lane N is locked by … for another N s".
- `{"lane": 1, "owner": "…", "tool": "__release"}` frees the lane.
- Lane 1 → `agent-chrome`, lane 2 → `agent-chrome-2`.

It came from a real incident: two sessions shared one browser tab, and one session's script edited the other's open draft. Locking plus a second lane made that impossible.

**Setup:** see [n8n/README.md](n8n/README.md) (one data table and one ID to paste). Keep the workflow **unpublished** and run it through n8n's MCP server or manually. A published webhook would let anyone on the internet drive a logged-in browser.

## standalone/: self-contained image (Pi 5 / any Docker host)

See [standalone/README.md](standalone/README.md). It's one image with headed Chromium on a virtual display, noVNC to watch it or sign in, and Playwright MCP on port 8931. It builds on arm64 and amd64.

## Connecting clients

- **n8n AI Agent:** add an **MCP Client Tool** with the endpoint above and transport **HTTP Streamable**. Under Tools, choose **All Except** `browser_run_code_unsafe` and `browser_evaluate`.
- **Claude Code** (standalone, or wherever the endpoint is reachable): `claude mcp add -s user --transport http agent-browser http://<host>:8931/mcp`

The agent mostly uses `browser_snapshot`, which returns the page's accessibility tree with a ref per element (`button "Submit" [ref=e42]`), and then clicks and types by ref. `browser_take_screenshot` is there for when it needs to see the page visually.

## Security

- **The MCP endpoint has no authentication.** Anything that can reach port 8931 can drive a browser logged in as you. In `vps/` it is reachable only from the Docker network; in `standalone/`, only through localhost and your tailnet. Never publish it.
- Basic auth (or better) on the web desktop is required, not optional.
- Log the agent only into accounts you'd trust it with. Use a secondary account for anything with money attached.
- `--blocked-origins` (standalone: `MCP_EXTRA_ARGS`) keeps it off sites you name. It's a guardrail, not a security boundary.
- The agent won't get past CAPTCHAs. If a site challenges it, solve the challenge yourself once in the web desktop or noVNC.

## Roadmap

### Planned: lane-lock MCP server (built-in locking, no n8n needed)
Today the lane lock lives in the n8n workflow, so agents that connect straight to Playwright MCP on port 8931 bypass it. The plan is a small MCP server of this project's own that sits in front of Playwright MCP and enforces the lock itself:

- **Same lock rules as the n8n workflow:** one owner per lane, a 10-minute sliding lease renewed by each call, and refusals that say "Lane N is locked by X for another N s".
- **Tools:** every Playwright MCP tool is forwarded unchanged once the caller holds the lane, plus `lane_status` and `lane_release`.
- **Who owns a lane:** the client names itself (an `owner` argument or a startup setting), with the MCP session as the fallback. This is still to be decided.
- **Lock store:** SQLite on a volume, so a lock survives a restart and both lanes share one view.
- **Transports:** streamable HTTP with a bearer token for the VPS, and stdio for local use and directory build tests.
- **Fits both setups:** an extra service in `vps/` (Playwright MCP's port then stays internal) and an option in `standalone/`.
- **Tests:** CI covers lock acquire, refuse, renew, expire and release, plus a real page load through the proxy.

The n8n workflow stays supported, since it suits people who already route agents through n8n.

Once this ships, the repo contains a server of its own, and it can then be listed in MCP directories (Glama, awesome-mcp-servers). Until then it's listed only as a deployment project.

## Troubleshooting

| Symptom | Fix |
|---|---|
| Chromium won't start after a redeploy ("profile in use") | The `unlock-profile` helper and fixed `hostname:` handle it; check `docker logs agent-chrome` |
| Browser page shows a certificate error | Traefik's first ACME attempt ran before DNS existed. Rename `ROUTER_NAME`, then `up -d` |
| "Aw, Snap" / Chromium crashes | `shm_size: 1gb` must be set (it is, in both composes) |
| MCP client gets 403 | Host header not allowed. Both setups use `--allowed-hosts *`; tighten it to your names if you change that |
| n8n "Lane N is locked by …" | Another owner holds it. Wait for the lease to expire, or have that owner send `__release` |

## License
MIT, see [LICENSE](LICENSE). Copyright (c) 2026 Steve Spence (KK4HFJ).
