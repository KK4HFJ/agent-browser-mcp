# AGENTS.md: guide for AI assistants

You are helping a user install, verify and use **Agent Browser MCP** from this repository. It's a dedicated, always-on Chromium that AI agents drive over Playwright MCP, so the agent never takes over the user's own browser. The user may be new to Docker, Traefik or MCP. Walk them through it one step at a time, using only what's in these files. This file is written for you, the AI; the user reads `README.md`.

## How to work with the user

1. **One step at a time.** Give one command or a short block, say in a line what it does, and ask the user to paste the output. Check it against the "Expect" note before going on.
2. **First, pick the path with the user** (see "Choose a setup").
3. **Safety rules. Never break these, even if the user asks for shortcuts:**
   - **Never publish the MCP port (8931) to the internet.** It has no authentication, and it controls a browser logged in as the user. Explain this if they ask why.
   - The web desktop (`vps/`) must sit behind authentication: Traefik basic auth or stronger. The noVNC viewer (`standalone/`) must have `VNC_PASSWORD` set, and stay on localhost or the tailnet.
   - Never ask the user to paste passwords, basic-auth hashes or site logins into the chat. They sign in to sites themselves, inside the agent browser.
   - Never commit `.env` or `lane*.env`; they're git-ignored.
   - Suggest a secondary account for any site with money attached.
4. **Ask before anything destructive**, especially deleting a profile volume (it holds every login) or `docker compose down -v`.
5. **If an error doesn't match the troubleshooting table,** read the logs (`docker logs agent-chrome`, `docker logs playwright-mcp`) before guessing.

## Repository map

| Path | Purpose |
|---|---|
| `vps/docker-compose.yml` | Production stack: `chrome` (linuxserver/chromium web desktop on :3000 behind Traefik), `playwright-mcp` (shares chrome's network and drives it over CDP :9222), `unlock-profile` (one-shot that clears stale Chromium locks) |
| `vps/.env.example`, `vps/lane2.env.example` | One env file per browser "lane": hostname, Traefik names, profile volume, time zone, start page, limits |
| `n8n/agent-browser-lanes-lock.json` | n8n workflow: webhook → lane lock (10-minute lease) → Playwright MCP call. Lets several agents share the lanes safely |
| `n8n/README.md` | Lock table setup and import steps |
| `standalone/` | Self-contained image: Chromium under Xvfb + noVNC + Playwright MCP 0.0.86, with Tailscale Serve. Builds on arm64 and amd64. `smoke-test.sh` checks a running instance end to end |
| `.github/workflows/checks.yml` | CI: renders both VPS lanes, validates the n8n JSON, and builds the standalone image and smoke-tests it with a real page load |
| `README.md` | User-facing overview, security notes, troubleshooting |

## Choose a setup

Ask the user:

1. **"Do you already run Traefik with HTTPS, for example in front of n8n on a VPS?"** If yes, use **`vps/`**. They'll get a web desktop at `https://browser.<their-domain>`, and MCP stays on the Docker network.
2. **"Is this a home server or Pi, reached over Tailscale or your LAN?"** If yes, use **`standalone/`**.
3. **"Will more than one agent, or you plus an agent, use the browser at the same time?"** If yes, use `vps/` with two lanes plus the n8n lock workflow.

Before you start, check the basics:
```bash
uname -m                        # aarch64 or x86_64
docker --version && docker compose version
free -h; nproc                  # each lane needs about 2 GB RAM and 1 CPU
```

## Path A: `vps/` (Traefik host)

### A1: prerequisites

```bash
docker network ls                                     # the network Traefik and n8n share (often n8n_default)
T=$(docker ps --format '{{.Names}}' | grep -i traefik | head -1); echo "traefik container: $T"
docker inspect "$T" --format '{{json .Config.Cmd}}' | tr ',' '\n' | grep -iE "entrypoints\.|certificatesresolvers\."
docker ps -q | xargs docker inspect --format '{{.Name}} {{json .Config.Labels}}' | tr ',' '\n' | grep -iE "middlewares\.[^.]+\.basicauth"
```

**Expect:**
- The Traefik container's name.
- Its HTTPS entrypoint (often `websecure`) and cert resolver (often `letsencrypt`), from its command-line flags.
- At least one `...middlewares.<name>.basicauth.users=...` label. That `<name>` goes into `TRAEFIK_MIDDLEWARES` as `<name>@docker`.

Middlewares are often defined on another container (for example n8n's), which is why the last command searches every container's labels.

**No basic-auth middleware yet?** Help the user create one *before* deploying. Hand them `htpasswd -nb <user> <password>` to run themselves; in a compose label the `$` signs must be doubled to `$$`. Never deploy the web desktop without one.

### A2: DNS first

Create an A record for the browser's hostname (e.g. `browser.example.com`) pointing at the server, then check that it resolves **before** starting:
```bash
getent hosts browser.example.com     # must print the server's IP
```
Traefik asks for the TLS certificate on first start. If DNS isn't live yet, the request fails and Traefik doesn't retry (see troubleshooting).

### A3: configure and start lane 1

```bash
git clone https://github.com/KK4HFJ/agent-browser-mcp.git
cd agent-browser-mcp/vps
cp .env.example .env
nano .env        # BROWSER_HOST, DOCKER_NETWORK, TRAEFIK_* names from A1, TZ, START_URL
docker compose --env-file .env config | grep -E "container_name|Host\(|middlewares|name: "   # sanity check
docker compose --env-file .env up -d
docker ps --format '{{.Names}}\t{{.Status}}' | grep -E "agent-chrome|playwright-mcp"
```

**Expect:**
- The rendered config shows `agent-chrome`, the right `Host(...)` rule and the auth middleware.
- Both containers show `Up`. `unlock-profile` exits right after printing "profile unlocked", which is normal.

**On Hostinger's Docker Manager** (or any UI that takes only a compose file, with no `.env`): render it first with `docker compose --env-file .env config`, and paste that output.

### A4: verify

1. **Web desktop:** the user opens `https://<BROWSER_HOST>`, gets a basic-auth prompt, and then sees Chromium on a desktop.
2. **MCP endpoint, from the Docker network only:**
   ```bash
   docker run --rm --network <DOCKER_NETWORK> curlimages/curl -s -X POST http://agent-chrome:8931/mcp \
     -H 'Content-Type: application/json' -H 'Accept: application/json, text/event-stream' \
     -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"check","version":"1"}}}'
   ```
   **Expect:** an `event: message` / `data: {...}` reply containing `"serverInfo"`. A connection error means `playwright-mcp` isn't attached, so check `docker logs playwright-mcp`.
3. **Not public:** from outside the server, `http://<server-ip>:8931` must **not** answer.

### A5: sign the browser into sites

The user signs in themselves, inside the web desktop's Chromium. The profile lives in the `CONFIG_VOLUME` volume and survives restarts and updates. Suggest they do any "verify it's you" checks there too, and solve any CAPTCHA themselves; agents should not.

### A6: second lane (optional)

```bash
cp lane2.env.example lane2.env && nano lane2.env      # browser2 hostname (DNS first!), same Traefik names
docker compose --env-file lane2.env up -d
```

Each lane has its own containers (`agent-chrome-2`, `playwright-mcp-2`), its own profile and its own logins. **Taking over an existing lane 2:** set `CONFIG_VOLUME` to that lane's existing volume name (`docker volume ls`), or it starts with an empty profile.

### A7: n8n lock workflow

Follow `n8n/README.md`:
1. Create the `browser_lock` data table with a row for each lane.
2. Import the JSON.
3. Pick the table in the two data-table nodes.
4. **Keep the workflow unpublished.**

Then test, running it from n8n's MCP server or manually:
```json
{ "lane": 1, "owner": "setup-test", "tool": "browser_navigate", "args": { "url": "https://example.com" } }
{ "lane": 1, "owner": "setup-test", "tool": "__release" }
```

**Expect:**
- The navigate call returns page text that mentions "Example Domain".
- While `setup-test` holds the lane, a call with a different `owner` is refused with "Lane 1 is locked by setup-test …".
- `__release` frees the lane.

## Path B: `standalone/` (Pi or home server)

Follow `standalone/README.md`. The checkpoints:
1. **64-bit OS:** `uname -m` must print `aarch64` on a Pi; 32-bit has no Playwright Chromium.
2. Set `VNC_PASSWORD` in `standalone/docker-compose.yml` (never leave `change-me`), then run `mkdir -p data && sudo chown 1000:1000 data`.
3. Run `docker compose up -d --build`. The first build takes several minutes on a Pi 5 (it downloads Chromium, about 170 MB). `docker compose logs -f` should end with `Listening on http://localhost:8931`.
4. Publish to the tailnet only, with `tailscale serve --bg --tcp=8931 ...` and the same for 6080. The compose file already binds to 127.0.0.1.
5. **Sign in:** run `docker compose stop browser`, then `docker compose run --rm --service-ports browser login <url>`. Open `http://<host>:6080/vnc.html`, sign in, close Chromium, then run `docker compose up -d`.
6. **Verify:** run `./standalone/smoke-test.sh` on the Pi, or `./standalone/smoke-test.sh <pi-name>:8931 <pi-name>:6080` from a tailnet device. It runs an MCP handshake, lists the tools (about 25), **loads a real page** (example.com) and checks noVNC. The last line must be `SMOKE TEST PASS`; a failure names the check that broke.

## Connecting clients

- **n8n AI Agent:** add an **MCP Client Tool** with transport HTTP Streamable.
  - Endpoint: `http://agent-chrome:8931/mcp` (`vps/`, from n8n on the same Docker network) or `http://<pi-name>:8931/mcp` (`standalone/`).
  - Tools: **All Except** `browser_run_code_unsafe` and `browser_evaluate`.
- **Several agents sharing lanes:** send all calls through the lock workflow instead of the raw endpoint.
- **Claude Code** (`standalone/` over the tailnet): `claude mcp add -s user --transport http agent-browser http://<pi-name>:8931/mcp`

**How agents should drive it:** call `browser_snapshot` to get the accessibility tree with element refs (`button "Submit" [ref=e42]`), then `browser_click` or `browser_type` by ref. Use `browser_take_screenshot` only when the agent needs to see the page visually. Always release a lane when done.

## Troubleshooting: real faults seen in production

| Symptom | Cause | Fix |
|---|---|---|
| Chromium won't start after a redeploy ("profile in use") | A stale `SingletonLock` from the previous container | The `unlock-profile` helper plus the fixed `hostname:` handle it; check `docker logs agent-chrome` |
| HTTPS page shows a certificate error | Traefik's first ACME request ran before DNS existed, and it doesn't retry | Fix DNS, change `ROUTER_NAME` in `.env` (forces a new request), then `up -d` |
| 401 at the web desktop with `Basic realm="traefik"` | That's the auth prompt working | Sign in with the basic-auth user |
| "Aw, Snap" or tabs crash | Not enough shared memory | Keep `shm_size: "1gb"`; both compose files set it |
| MCP client gets 403 | Host header not allowed | Both setups use `--allowed-hosts *`; if you tightened it, add the name the client uses |
| Two agents edit each other's pages | Both drove one lane directly | Use the lock workflow, or a second lane |
| "Lane N is locked by …" | Another owner holds the lease | Wait up to 10 minutes, or have that owner send `__release` |
| Sites show CAPTCHAs or bot checks | Datacenter IP or a new profile | The user solves the challenge once in the desktop; agents must not |
| Standalone: permission denied on `/data` | Wrong owner | `sudo chown -R 1000:1000 data` |

## Planned, not built yet

A lane-lock MCP server that enforces the lock without n8n is on the roadmap (see README, "Roadmap"). **It does not exist yet.** Today the lock works only through the n8n workflow. A client that connects directly to port 8931 is not locked, so if the user needs locking, route them through n8n (A7). Don't offer the planned server as an option.

## Maintenance

- **Update `vps/`:** `docker compose --env-file .env pull && docker compose --env-file .env up -d`. The images are `:latest`, and the profile volume keeps the logins.
- **Update `standalone/`:** change `PW_MCP_VERSION` in the Dockerfile, then run `docker compose build --no-cache && docker compose up -d`. Install Chromium only through that pinned package's Playwright, as the Dockerfile does.
- **Sign out everywhere:** ask first. Stop the lane, then delete its `CONFIG_VOLUME` volume.
