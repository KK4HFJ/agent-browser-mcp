# Standalone agent browser (Pi 5 / any Docker host)

One image: headed Chromium on a virtual display (Xvfb), noVNC so you can watch it or sign in through a web page, and Playwright MCP exposing it to agents. It builds on arm64 (Pi 5, Mac Mini) and amd64.

| Port | What |
|------|------|
| 8931 | MCP endpoint: `http://<host>:8931/mcp` (streamable HTTP; legacy SSE at `/sse`) |
| 6080 | noVNC viewer: `http://<host>:6080/vnc.html` |

## 0. Fresh Pi OS Lite 64-bit setup

Needs a Pi 5, or a Pi 4 with 4 GB or more, on a **64-bit** OS (`uname -m` prints `aarch64`). Playwright has no 32-bit ARM Chromium. An SSD or NVMe is better than an SD card, because the profile writes constantly.

```bash
sudo apt update && sudo apt full-upgrade -y
curl -fsSL https://get.docker.com | sh
sudo usermod -aG docker $USER && newgrp docker
curl -fsSL https://tailscale.com/install.sh | sh
sudo tailscale up
```

## 1. Build and start

```bash
cd standalone
nano docker-compose.yml                         # set VNC_PASSWORD
mkdir -p data && sudo chown 1000:1000 data      # the container runs as uid 1000
docker compose up -d --build
docker compose logs -f                          # wait for "Listening on http://localhost:8931"
```

The first build downloads Chromium (about 170 MB) and takes a few minutes on a Pi 5.

Compose binds both ports to `127.0.0.1`. To publish them to your tailnet only:

```bash
sudo tailscale serve --bg --tcp=8931 tcp://localhost:8931
sudo tailscale serve --bg --tcp=6080 tcp://localhost:6080
tailscale serve status            # undo everything with: sudo tailscale serve reset
```

`--bg` keeps the forwards in place across reboots. For plain-LAN use instead, drop the `127.0.0.1:` prefix from the ports.

## 2. Sign the agent into your sites (once per site)

The MCP server holds the profile while it runs, so stop it first:

```bash
docker compose stop browser
docker compose run --rm --service-ports browser login https://accounts.google.com
```

Open `http://<host>:6080/vnc.html`, enter the VNC password, and sign in. Close Chromium when you're done; the cookies stay in `./data/profile`. Then run `docker compose up -d`.

`login` mode starts Chromium with the same cookie-store flags Playwright uses (`--password-store=basic --use-mock-keychain`). Without them, the agent couldn't read logins made by hand.

## Notes

- **Version pin:** Playwright MCP 0.0.86 carries its own Playwright build (1.66 alpha). The Dockerfile installs Chromium with *that* copy's installer, `npx playwright` run inside `/opt/pwmcp`. A separately installed Playwright would download a mismatched browser. To update, change `PW_MCP_VERSION`, then run `docker compose build --no-cache && docker compose up -d`.
- **`ALLOWED_HOSTS`:** Playwright MCP rejects Host headers it doesn't know with a 403. `*` accepts any; tighten it to e.g. `agentpi:8931,agentpi.your-tailnet.ts.net:8931`.
- **Check a running instance:** run `./smoke-test.sh` (defaults to `localhost:8931` and `localhost:6080`). It runs the MCP handshake and tool list, **loads a real page** (example.com by default; override with `SMOKE_URL` and `SMOKE_EXPECT`) and checks noVNC. It prints `SMOKE TEST PASS` or the failed checks, and exits 1 on any failure.
- **CI:** GitHub Actions builds this image and runs `smoke-test.sh` on every push (`.github/workflows/checks.yml`).

| Symptom | Fix |
|---|---|
| Client gets 403 | Host header not in `ALLOWED_HOSTS` |
| "Aw, Snap" / crashes | `shm_size: 1gb` must be in compose |
| "Profile in use" | Only one of `serve` / `login` at a time; the script clears stale locks on start |
| Permission denied on /data | `sudo chown -R 1000:1000 data` |
