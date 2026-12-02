# ADR-0003: a story is data, validated before it can be played

Status: accepted.

## Context

Stories must be written by people who are not writing GDScript, must be downloadable later, and
must not be able to break the app. Authoring a story as Godot scenes would mean shipping code from
whoever wrote it and rebuilding the app for every story.

## Decision

A story is a JSON package:

```
content/stories/harbour_windows/
  story.json      schema_version 1, id, title {en,da}, min_app_version, entry, chapters, steps
  manifest.json   title, version, permissions the story needs, notes
  text/en.json    every text_id the story references
  text/da.json
```

`StoryLoader.load_from_dir(dir, locale)` turns it into `Story`, `StoryChapter` and `StoryStep`.
`StoryValidator` rejects the mistakes that would strand a group in a street: a missing required
key, a duplicate step id, a `next` that does not exist, a `text_id` with no entry in the locale
file, a `requires` rule outside `Conditions.KNOWN_RULES`, a `verify` method outside
`AnswerChecker.METHODS`, a `fallback` mode other than `manual_confirm`. `Session.load_story()`
refuses to start a story the validator rejects and reports the reasons through
`Log.story_problem()`.

Story JSON never contains a `res://` path. It names a puzzle type (resolved by `PuzzleRegistry`)
and a target id (resolved by `TargetRegistry` from `content/targets/real_world_targets.json`), so
coordinates stay in one reviewable file and an author cannot wire up something that does not exist.

Downloaded packages install through `StoryPack.install_from_folder()` into `user://stories/`, with
the sha256 of `story.json` recorded by `Checksum` and `LocalStoryStore`. A story that arrives over
HTTP must publish that checksum, and it is validated by this same validator **before** it is
installed, so a story this build cannot play is never registered - see ADR-0014 for the whole trust
rule and `content/schema/` for the formats an author may write.

`tools/story_lint.tscn` runs the validator over every story the app can see - bundled and installed
- and is the first gate in `tools/run_checks.sh`.

## What it buys

- An author needs a text editor, not Godot.
- A broken story fails in CI, not in front of a group standing outside the Customs House.
- Content ships as data: installing a story never executes an author's code.
- `text_id` indirection means story text is localised the same way UI text is, and lint proves no
  id is missing.

## What it costs

- The app carries the validator, and the schema and the app are coupled: a story that wants a new
  gate type or a new answer method needs the app to grow it first.
- `schema_version` and `min_app_version` are required fields, but nothing enforces them yet - the
  app has no version to compare against (see `docs/design/outstanding_issues.md`, OI-13).
- Two places define what a story may say: `story.json` and `StoryValidator`. They must change
  together, and lint is what keeps them honest.

## When to revisit

When authors need something the schema cannot express (branching dialogue, timers as data,
multi-part puzzles), version the schema as `schema_version: 2` and keep `StoryLoader` able to read
the previous version, so an installed story never becomes unplayable because the app moved on.
