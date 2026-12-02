# ADR-0009: one CSV for UI strings, both locales, checked against the code

Status: accepted.

## Context

The app is written for a Danish audience with English as the development language. Two locales from
the start is cheaper than retrofitting localisation later, and the failure mode of localisation is
always the same: somebody adds a string, forgets a translation, and a raw key appears on a phone in
front of a group.

## Decision

`l10n/ui.csv` (`key,en,da`) is the authorable source for every UI string. Keys are ALL_CAPS and
every string in code goes through `tr("KEY")`.

`project.godot` lists the generated `res://l10n/ui.en.translation` and `res://l10n/ui.da.translation`
rather than the CSV, because in this engine build the runtime cannot load a `.csv` directly. The
`--import` step at the top of `tools/run_checks.sh` regenerates them. Author the CSV, re-import;
never hand-edit a `.translation` file.

`tests/l10n_checks.gd` (6 checks) asserts that the CSV imported, that both locales resolve, and
that every `tr("KEY")` found in the codebase has an `en` **and** a `da` row. Adding a UI string
without a CSV row fails CI on purpose.

Formatted text keeps the format in the CSV row and fills it in code:

```gdscript
return tr("PUZZLE_DIRECTION_STEPS") % [side, int(round(magnitude / 45.0))]
```

A literal English sentence in code is a bug - that exact bug shipped in `text_entry.gd` and printed
"turn left about 2%s" until it became a CSV row.

Story text is a separate system: `content/stories/<id>/text/<locale>.json`, resolved by
`Story.text(text_id)` and guarded by `tools/story_lint.gd` (a step whose `text_id` has no entry
fails the lint). `Session.text()` falls back to the key itself when no story is loaded, so a UI bug
shows a key rather than an empty label.

## What it buys

- One file to hand a translator, one diff to review.
- A missing translation is a build failure, not a support ticket.
- `tests/ui_checks.gd` additionally checks that screen headings are translated text and not a raw
  key, which catches the "forgot to call `tr()`" case the key scan cannot.

## What it costs

- Adding a string is a two-file change plus a re-import.
- CSV quoting: any row containing a comma (`"%s about %d steps"`) must be quoted.
- The l10n check proves a key exists in both locales; it does not prove the placeholders match, that
  the Danish wording is right, or that a formatted string survives a longer translation (OI-22).
- Only `en` and `da` exist; a third locale is a new column plus a new `.translation` entry in
  `project.godot`.

## When to revisit

When translators want tooling rather than a CSV, keep the CSV as the interchange format and generate
from it. When a string needs plural or gender rules, that is a Godot `Translation` plural decision -
do it before adding locale-specific branching in GDScript, which is how localisation normally rots.
