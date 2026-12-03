# ADR-0014: a downloaded story is verified or refused, and the refusal is shown

Status: accepted.

## Context

`story_store/` could already download a story, but nothing had ever done one (OI-11), a missing
checksum warned and passed (OI-12), no author could read the format anywhere except in
`StoryValidator`'s error strings (OI-14), and a story whose only way past a gate was a sensor the
phone refused to allow was refused by nobody until a group walked into it (OI-15).

Two things make this dangerous. A story id arrives from a hosted catalog or a relay message, and a
story id is a folder name the app builds paths from. And content that arrives over HTTP is a
stranger's bytes: a story that half-installs is worse than one that refuses, because it lands in
`user://stories/`, gets listed in the browser, and half-plays.

## Decision

**Verify, or refuse - and say why.**

1. **A checksum or no download.** A remote entry must publish `checksum_sha256`, the sha256 of its
   own `story.json`. Missing, malformed, or not matching the bytes that arrived is a refusal
   (`Checksum.verify_download()`). Content that ships inside the app may omit it and gets a warning
   instead, because the app signature is its guarantee.
2. **A story id is untrusted.** `LocalStoryStore.STORY_ID_PATTERN` is
   `^[a-z0-9][a-z0-9_-]{0,31}$`. `installed_dir()`, `pack_path()` and `Catalog.scratch_dir_for()`
   answer `""` for an id that fails it, so `../evil` never becomes a path - it becomes a refusal
   with the pattern quoted back at whoever published it.
3. **Two pack shapes, one rule each.** `"pack": "pck"` is one verified file carrying art and audio.
   `"pack": "files"` is a folder of JSON served from any web server, and it carries **JSON only** -
   anything else is reported, not installed. A listed file path may not be absolute and may not
   contain `..`.
4. **Scratch is scratch.** A download lands in `user://tmp/` and nowhere else. Bytes are verified
   against the published digest, then the story is validated by the same `StoryValidator` a phone
   uses at load time, then it is installed into `user://stories/<id>/` and registered in
   `user://stories/index.json`. A verified `.pck` moves to `user://stories/packs/<id>.pck` so it
   survives the next launch. A refusal clears the scratch folder: no half-install is ever registered.
5. **Refusing is not deleting.** A refusal is a refusal to download, install or start. Installed
   stories are never destroyed by a later rule; `Catalog.remove_installed()` is a thing a person asks
   for, not something the store does to content it no longer likes.
6. **A refusal reaches a human, and says what to do about it.** `Session.load_story()` answers
   `refused: true` with a sentence *and a kind* - `REFUSAL_APP_VERSION`, `REFUSAL_DOWNLOAD` or
   `REFUSAL_CATALOG` - because a reason with nothing to press is a dead end.
   `ScreenBase.report_load_failure()` puts it on the problem screen (ADR-0009), which offers the one
   thing that could help: a Download button when the catalog can supply the story, an "update the app"
   line when the story needs a newer build, or "this relay's catalog does not carry it" when it cannot.
   The story browser keeps `Refused: <id>: <reason>` on its status line, and every refusal is recorded in
   `Catalog.rejected_entries()` and `Log.story_problem()` for whoever published the catalog. A story a
   player cannot get is never only a log line.
7. **The format is written down, and checked against the code.** `content/schema/
   {story,manifest,catalog}.schema.json` documents what an author may write.
   `tools/schema_lint.tscn` fails if a schema enum and the engine constant it copies
   (`StoryStep.KNOWN_KINDS`, `StoryConditions.KNOWN_RULES` and `SENSOR_RULES`, `AnswerChecker.METHODS`,
   `PuzzleRegistry.kinds()`, `Catalog.PACK_KINDS` and `REQUIRED_REMOTE_FIELDS`,
   `LocalStoryStore.STORY_ID_PATTERN`, `Checksum.DIGEST_PATTERN`,
   `StoryRuntime.FALLBACK_MODE_MANUAL_CONFIRM`) stop agreeing, and runs the real validator over the
   bundled story and the fixtures so a schema cannot describe a story the engine would refuse.
8. **Both halves are proven.** `tools/engine_checks` (`tests/engine_checks.gd`) covers the rules
   offline; `tools/download_smoke.sh` serves `tests/fixtures/remote/` with a plain HTTP server and
   runs `tests/download_checks.tscn` against it - a good pack installs and plays, a wrong or missing
   digest refuses, an unsafe id and an unsafe file path refuse, a story this build cannot play is
   refused before it is installed, and no scratch survives the run.

## What it buys

- A hosted catalog cannot strand a group: a story that would leave them with no way past never
  reaches their phone, and the author is told which step is at fault.
- The gate is one rule with one shape - published digest matches received bytes - which an author can
  satisfy with `sha256sum story.json`.
- Story folders cannot be escaped through a catalog entry, which is the only remote input that names a
  path today.
- An author without Godot can publish: a folder of JSON, a catalog, and a web server.

## What it costs

- A story authored for a newer build is refused by an older one, at download time, and the fix is the
  app rather than the story. `min_app_version` is now compared against the app's own version
  (ADR-0015), so the refusal is precise, and the refusal now says which kind it is: `Session._refusal`
  marks it `REFUSAL_APP_VERSION` and the problem screen says "update the app" instead of offering a
  download that would only be refused again.
- Installing a `.pck` mounts it with `load_resource_pack()`, and this engine build has no way to unmount.
  The mount is therefore provisional: `StoryPack.record_mount()` refuses to remember a mount with no pack
  file behind it, and `Catalog.reap_gone_stories()` stops offering a story whose mount lost its file - the
  file is deleted, the listing and the story path both stop lying about it (was OI-28). `res://` itself
  still shows the mounted folder until the app restarts; nothing in the app may treat that as a story.
- A loose JSON pack cannot carry art or audio. That is deliberate, but it means the pretty version of a
  story needs a Godot export (OI-27).
- `tools/download_smoke.sh` needs `python3` to stand in for a web server, and `--user-data-dir` cannot
  be used to isolate `user://` in this engine build - it swallows the scene argument, so the script
  sets `XDG_DATA_HOME` instead (ADR-0013).

## When to revisit

When a hosted catalog is real (signed by a key the app ships, or served by `services/`), the checksum
rule should become a signature rule; keep the refusal shape and the reported reason, because those are
what a player and an author read. If a `.pck` becomes the normal pack shape, decide how a pack is
unmounted or replaced without a restart (OI-27). The provisional-mount rule is the workaround, not an
unmount: it stops the app offering what it can no longer back, it does not give `res://` back.
