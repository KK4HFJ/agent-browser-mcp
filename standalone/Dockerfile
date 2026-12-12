# Agent browser: headed Chromium on a virtual display, driven over MCP.
# Builds on arm64 (Pi 5, Mac Mini via Docker) and amd64 (VPS).
FROM node:22-bookworm-slim

ENV DEBIAN_FRONTEND=noninteractive \
    PLAYWRIGHT_BROWSERS_PATH=/ms-playwright

# Virtual display (Xvfb), tiny window manager, VNC server, and noVNC web client
RUN apt-get update && apt-get install -y --no-install-recommends \
        xvfb fluxbox x11vnc novnc websockify tini procps ca-certificates \
        fonts-liberation fonts-noto-color-emoji fonts-dejavu-core \
    && rm -rf /var/lib/apt/lists/*

# Playwright MCP, pinned. It carries its own Playwright build, so install the
# browser with THAT copy's CLI or the revisions won't match.
ARG PW_MCP_VERSION=0.0.86
ARG SKIP_BROWSER=0
WORKDIR /opt/pwmcp
RUN npm init -y >/dev/null \
    && npm install --omit=dev @playwright/mcp@${PW_MCP_VERSION} \
    && if [ "$SKIP_BROWSER" != "1" ]; then \
         npx playwright install --with-deps chromium; \
       fi \
    && rm -rf /var/lib/apt/lists/* /root/.npm

COPY entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod +x /usr/local/bin/entrypoint.sh \
    && mkdir -p /data/profile /data/output \
    && chown -R node:node /data

# Run as the unprivileged 'node' user (uid 1000) that the base image provides
USER node
ENV HOME=/home/node
VOLUME ["/data"]
EXPOSE 8931 6080

ENTRYPOINT ["/usr/bin/tini", "--", "/usr/local/bin/entrypoint.sh"]
CMD ["serve"]
