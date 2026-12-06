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
- Tag `v0.2.0` exists locally only; it has not been pushed. Pushing a `v*`
  tag is the next step and triggers `.github/workflows/release.yml` - it must
  be user-approved first (see the rule above).

## Where things live

- CI: `.github/workflows/ci.yml` (checks), `.github/workflows/release.yml`
  (tag-driven: APK + GHCR image + GitHub release). See
  `docs/ops/ci_and_releases.md`.
- Engine pinned to Godot 4.6.3-stable by sha256 in three places (both
  workflows and `services/ops/docker/Dockerfile`); bump them together.
- Full headless suite: `tools/run_checks.sh` (this is what CI runs).