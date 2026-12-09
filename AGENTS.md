# Agent context for this repository

Rules for AI coding agents working in this repo. These are hard constraints,
not preferences.

## Git: never push automatically

**Never push to any remote automatically** (`git push`, `gh repo create
--push`, pushing tags, `docker push`, `gh release create`). Always ask the
user first and wait for explicit approval before any command that changes
remote state. Local commits are fine only when the user has asked for them;
when in doubt, ask.

## Current git state (as of 2026-06-12)

- `origin` = `git@github.com:h1ght0wer/escape-tours.git` (SSH; the key
  `~/.ssh/id_ed25519` is registered with GitHub). GitHub owner is
  **h1ght0wer**, not `lassep` - the local username only appears in
  filesystem paths.
- `main` is pushed with the full working tree: CI workflows, `.dockerignore`,
  `services/ops/docker/` + `services/ops/unraid/`, the monitor endpoint,
  `net/debug/`, the two new stories, docs and this file. An earlier push
  (`4773224`) had carried only previously-tracked files, which is why GitHub
  showed zero CI runs until the follow-up commit.
- Tag `v0.2.0` is pushed but was first created on the stale commit `4773224`
  (pre-workflows), so it triggered nothing; it has been force-moved to
  `cf82628` (user-approved), which triggered Release run `47679104574`:
  checks/android/relay-image green, `github-release` failed because `gh`
  needs a git repo or `GH_REPO` to infer the target - fixed in `release.yml`.
  Any workflow fix requires moving the tag again to re-trigger.
- GHCR package `h1ght0wer/escape-tours-relay` now exists (created private by
  the first successful push); it must be made public once via
  github.com/users/h1ght0wer/packages -> Package settings -> Change visibility
  before Unraid can pull it anonymously. The Unraid template references the
  two-segment path `ghcr.io/h1ght0wer/escape-tours-relay` (no `/escape-tours/`).

## Where things live

- CI: `.github/workflows/ci.yml` (checks), `.github/workflows/release.yml`
  (tag-driven: APK + GHCR image + GitHub release) and `.github/workflows/ios.yml`
  (Apple runner: iOS export plus an unsigned simulator compile; path-filtered and
  deliberately outside the release gate). See `docs/ops/ci_and_releases.md`.
- Godot's export templates are OS-specific: `~/Library/Application Support/Godot/export_templates/<ver>/`
  on macOS, `$XDG_DATA_HOME/godot/export_templates/<ver>/` on Linux (`ios.yml` symlinks per OS,
  `tools/build_ios.sh` resolves the same two). The macOS runner label is `macos-15`; `macos-14` was
  retired in November 2026 and asking for it cancels the job before any step runs.
- On macOS the engine is installed as `Godot.app` and ad-hoc signed. A bare copy of the executable taken
  out of the bundle is SIGKILLed at launch on Apple Silicon (`Killed: 9`, exit 137) with no message, and
  that is indistinguishable from a broken export unless the install step probes it - `ios.yml` runs
  `--headless --version` there and records the result in `.godot-bin/probe.txt`.
- Godot 4.6.3's iOS template simulator slice is x86_64-only in practice: the folder is called
  `ios-arm64_x86_64-simulator`, its `libgodot.a` has no arm64 members. `tools/build_ios.sh` derives the
  link arch from the archive instead of trusting the name (`IOS_ARCH` overrides); asking Xcode for arm64
  against that archive gives "found architecture 'x86_64', required architecture 'arm64'" and an
  undefined `_main`.
- Engine pinned to Godot 4.6.3-stable by sha256 in four places (`ci.yml`,
  `release.yml`, `ios.yml` and `services/ops/docker/Dockerfile`); bump them
  together. `ios.yml` pins the macOS editor binary as `GODOT_MACOS_SHA256` and
  shares `TEMPLATES_SHA256` with `release.yml`.
- Full headless suite: `tools/run_checks.sh` (this is what CI runs).
- Export presets carry the platform declarations the permission layer promises
  (`PermissionFlow` in `platform/sensors/permissions.gd`); `tests/engine_checks.gd`
  fails when a preset stops declaring one, so an Android manifest entry or an iOS
  `Info.plist` key is never added in only one place.