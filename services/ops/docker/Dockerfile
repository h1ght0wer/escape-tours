# Escape Tours relay image (OI-10).
#
# The relay is a headless Godot process running this project's own code
# (ADR-0001): net/server/server_boot.tscn, listening on ws://0.0.0.0:9000,
# wss:// when ESCAPE_TOURS_TLS_CERT + ESCAPE_TOURS_TLS_KEY are set. It writes
# no room state anywhere (ADR-0017), so the container needs no persistent
# volume to be correct - a restart is a "restart the room, not the game".
#
# Build (from the repo root):
#   docker build -f services/ops/docker/Dockerfile -t escape-tours-relay .
#
# The Godot binary is pinned by version and sha256 (the same 4.6.3 the project
# targets); bump both together when the engine is upgraded.
FROM debian:bookworm-slim

ARG GODOT_VERSION=4.6.3-stable
ARG GODOT_SHA256=d0bc2113065e481c9c2c2b2c37daa4e8be3fe9e27f0ab9ab0b6096e9a37907f3

RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates curl unzip \
    && rm -rf /var/lib/apt/lists/*

# Pinned engine binary. The sha256 is the GitHub release digest of
# Godot_v${GODOT_VERSION}_linux.x86_64.zip.
RUN curl -fsSL -o /tmp/godot.zip \
        "https://github.com/godotengine/godot/releases/download/${GODOT_VERSION}/Godot_v${GODOT_VERSION}_linux.x86_64.zip" \
    && echo "${GODOT_SHA256}  /tmp/godot.zip" | sha256sum -c - \
    && unzip -j /tmp/godot.zip "Godot_v${GODOT_VERSION}_linux.x86_64" -d /usr/local/bin/ \
    && mv "/usr/local/bin/Godot_v${GODOT_VERSION}_linux.x86_64" /usr/local/bin/godot \
    && chmod +x /usr/local/bin/godot \
    && rm /tmp/godot.zip

# The whole project ships: the relay runs it in place (res:// scripts, project.godot,
# l10n). .git/.godot/build/tmp are excluded via .dockerignore at the repo root.
COPY . /app

# Import once at build time so the first start does not pay for it: this generates
# the .godot cache and compiles l10n/*.translation from l10n/ui.csv, exactly what
# tools/run_checks.sh step 1 does.
RUN godot --headless --path /app --import > /tmp/import.log 2>&1 || true

ENV PORT=9000
EXPOSE 9000
# Read-only monitoring endpoint (docs/ops/monitoring.md); MONITOR_PORT=0 disables it.
ENV MONITOR_PORT=9001
EXPOSE 9001

COPY services/ops/docker/entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh

ENTRYPOINT ["/entrypoint.sh"]