# Exposing the relay to the web

Short guide for the network side of running the relay (OI-10) beyond a LAN.
The container and its ports are defined in `services/ops/docker/` and
`services/ops/unraid/escape-tours-relay.xml`; this file is about *reachability*
and *transport safety*, which are separate problems.

## What the relay needs from the network

- One TCP port, **9000** by default (`PORT` env / template variable). The relay
  binds `0.0.0.0` inside the container, so a bridge-network port publish is all
  it takes: `-p 9000:9000`.
- Nothing else: no database, no second port, no outbound connections. The relay
  writes no state (ADR-0017), so nothing needs a volume or a firewall rule
  beyond the one publish.

## LAN only (today's default)

Phones join at `ws://<server-ip>:9000` (Settings -> Developer -> Relay address,
or `--server`). Plain `ws://` on a private network is the accepted posture
(OI-08): the room code is the only gate, and that is fine behind a router that
does not forward 9000. Do **not** port-forward this setup.

## Exposing it to the web

Two things change when 9000 is reachable from the internet:

1. **Transport.** Plain `ws://` over the public internet is readable by anyone
   on the path. Serve `wss://` instead: generate a certificate (Let's Encrypt or
   your CA), mount it at `/certs`, and set both `ESCAPE_TOURS_TLS_CERT` and
   `ESCAPE_TOURS_TLS_KEY`. The relay fails closed on a half-configured pair -
   it would rather not start than quietly serve plaintext. Clients then need to
   trust the certificate: a real CA cert verifies against the system trust
   store with no client-side configuration; a self-signed one needs
   `--tls-trust <file>` or the explicit `--tls-insecure` escape hatch on each
   phone.
2. **Policy.** OI-08's open half: whether release builds should default to
   `wss://`, and per-room tokens. Until then, treat a public relay as
   "anyone who learns the port can probe it" - the guard limits (20 messages
   per 2 s per peer, 40 rooms, 8 members per room, `net/server/guard.gd`) are
   availability protection, not authentication.

### Router port forwarding (simplest)

Forward TCP 9000 (or whatever `PORT` is) from the router to `<unraid-ip>:9000`,
and put the Unraid host's own firewall in front of it. Prefer a non-standard
external port if the ISP blocks 9000; the container-side port stays 9000 and
only the mapping changes (`-p 49100:9000`).

### Reverse proxy (recommended for wss://)

Put Caddy/Traefik/nginx in front so TLS is terminated where certificates are
managed, and the relay can stay plain `ws://` behind it:

```
phone --wss://relay.example.com:443--> reverse proxy --ws://127.0.0.1:9000--> relay
```

The proxy must pass the `Upgrade`/`Connection` headers through (Caddy and
Traefik do this for WebSocket automatically; nginx needs
`proxy_set_header Upgrade $http_upgrade;` and
`proxy_set_header Connection "upgrade";`). With a proxy in front, the relay's
own TLS variables can stay empty - the connection is still encrypted end to
end from the phone's point of view, and the client verifies a real CA
certificate with no extra configuration.

## What a restart costs

A relay restart loses every room (ADR-0017): the phone that started a room
re-hosts the same story under a new code and seeds it from its own progress
(OI-32). That is the designed recovery, not a bug - but it means an Unraid
"apply updates" or a crash-looping container is visible to players as rooms
disappearing, so watch the container log (`docker logs -f escape-tours-relay`)
after any change rather than assuming a silent restart was free.