# CI, releases and the Unraid install

Two workflows live in `.github/workflows/`; nothing else about the project changes
when they run.

## What runs, and when

| Trigger | Workflow | What it does |
| --- | --- | --- |
| push to `main`, pull request, manual dispatch | `ci.yml` | Runs `tools/run_checks.sh` - every headless suite (story lint, schema lint, engine, relay, TLS, UI, l10n) against the pinned Godot 4.6.3-stable binary, downloaded and sha256-verified in the job. |
| push of a `v*` tag | `release.yml` | The same checks first (`ci.yml` as a reusable workflow), then, only if they pass: builds the Android debug APK with `tools/build_android.sh`, builds and pushes the relay image to GHCR, and creates a GitHub release carrying the APK. |

The engine is pinned by sha256 in both workflows (`GODOT_SHA256`) and in
`services/ops/docker/Dockerfile`; the export templates are pinned by
`TEMPLATES_SHA256` in `release.yml`. Bumping the engine means updating all of
them together - a mismatched digest fails the run rather than importing a
different engine than the tests ran against.

The Android job leans on what the `ubuntu-latest` runner image already ships
(Temurin 17, the Android SDK with build-tools) and caches the 1.2 GB export
templates by their digest; `tools/build_android.sh` gets `SKIP_CHECKS=1` there
because the checks job already ran the same suite. The APK is signed with the
debug keystore Godot generates on first export - same as a local build, same
caveat as `docs/ops/running_locally.md`: it proves the export path and the
signature, not a phone.

## One-time GitHub setup

The `origin` remote is `git@github.com:h1ght0wer/escape-tours.git` (SSH -
GitHub rejected password auth over HTTPS in 2021). To authenticate from this
machine, add the generated key once: copy the contents of
`~/.ssh/id_ed25519.pub` into https://github.com/settings/ssh/new (any title),
then verify with `ssh -T git@github.com` (it greets you by name once the key
is accepted). If the repository does not exist on GitHub yet, create it first
(https://github.com/new, name `escape-tours`, no README - GitHub does not
auto-create on push). `gh` is not installed here; if you install it later,
`gh auth login` is the alternative to the SSH key.

After the first `v*` tag push, GHCR creates the package **private**. Make it
public once so Unraid can pull it without credentials: repo → Packages →
`escape-tours-relay` → Package settings → Change visibility → Public. If the
GitHub owner is not `h1ght0wer`, the workflow image paths adapt automatically
(`github.repository_owner`), but the literal `<Repository>` in
`services/ops/unraid/escape-tours-relay.xml` must be edited to match.

## Cutting a release

```bash
git tag v0.2.0 && git push origin v0.2.0
```

That produces a GitHub release with `android-debug.apk` attached and the image
at `ghcr.io/<owner>/escape-tours-relay:v0.2.0` (plus `:latest`). The relay
image is linux/amd64 only - Unraid is x86_64; add `linux/arm64` to the
`platforms` line in `release.yml` if an ARM NAS ever appears.

## Installing the relay on Unraid

With the image public, either:

- Docker tab → **Add Container** → paste
  `https://raw.githubusercontent.com/h1ght0wer/escape-tours/main/services/ops/unraid/escape-tours-relay.xml`
  as the template URL, or
- copy the same file to `/boot/config/plugins/dockerMan/templates-user/` on the
  server and pick it in the Template dropdown.

The template exposes ports 9000 (relay) and 9001 (monitor, 0 disables), the
optional monitor token, and the TLS cert/key pair (both or neither - the relay
fails closed, OI-08). The relay is stateless (ADR-0017); no appdata volume is
needed for correctness.

## Updating the relay from the Unraid GUI

Unraid's Docker tab offers an update action for containers whose template
carries a `<Repository>`: it queries the registry for that repository and,
when the running image is older than the registry's tag, offers to pull and
recreate the container. Three things make that work here:

1. The template's `<Repository>` is `ghcr.io/h1ght0wer/escape-tours-relay`
   with **no tag** - Unraid then tracks `:latest`. Do not pin it to a version
   tag; that would freeze the container on one release.
2. `release.yml` always pushes `:latest` alongside the version tag, so every
   release moves the tag Unraid compares against.
3. The GHCR package is public, so Unraid needs no registry credentials.

Flow for a new release: push/move the `v*` tag → workflow publishes a new
`:latest` → the Docker tab shows the container as updatable (reload the page
or use the tab's check-for-updates if the badge lags) → click update → Unraid
pulls and recreates the container. Recreation is the documented recovery path
for a stateless relay (ADR-0017); live rooms drop and the room code changes.

Prerequisite: the running container must have been created **from the corrected
template**. A container added from an older cached template keeps that old
`<Repository>` and will never be seen as updatable - overwrite
`/boot/config/plugins/dockerMan/templates-user/escape-tours-relay.xml` and
re-add the container once.

Caveat: Unraid's native update check is Docker-Hub-centric and its behaviour
for third-party registries is not documented; verify the badge actually
appears after the next release. If it does not, the fallbacks are the CA Auto
Update plugin (dcflachs) pointed at the template, or a User Scripts cron that
recreates the container from the template after `docker pull`.

## What is not proven yet

The workflows have never run on GitHub - they are committed ahead of the first
push, and the first `v*` tag is the real test. The static parts that can be
checked locally are: the checksums (verified against the GitHub release asset
list), `templates.tpz` being a zip with a `templates/` prefix (verified), and
`bash -n tools/build_android.sh`.