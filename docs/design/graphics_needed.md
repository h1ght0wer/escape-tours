# Graphics needed

The list of images the app needs, from the Android testing findings of 2026-12. Today every
pixel of UI is code-drawn (`UiStyle`, flat colours), the asset directories under `assets/` are
empty on purpose (OI-24), and the story schema carries no image fields - stories are text and
puzzle definitions only. This file is the shopping list for the first real art pass; when an
image lands, tick it here and wire it through the `UiStyle` helper that owns its place.

Palette the images must sit in (`ui/theme/ui_style.gd`): BG `#161C24`, panel `#232B36`,
panel edge `#384554`, text `#EDF2F7`, muted `#9EAEBD`, accent `#F2B840`, good `#73D98C`,
bad `#F2736B`. Dark theme: export icons as white-on-transparent SVG and let the theme tint
them, or bake the accent colour in - never bake the background.

## 1. Branding (blocker for shipping)

| Image | Where it appears | Suggested size / format | Notes |
|---|---|---|---|
| App icon - Android adaptive foreground | Phone home screen, Android 8+ | 432x432 PNG (108dp), transparent | Needs `res://android/` icon config or Gradle override; today the app wears the Godot default `icon.svg` |
| App icon - Android legacy | Android 7 and below, launcher lists | 192x192 PNG | Same export, scaled |
| App icon - iOS | App Store / home screen | 1024x1024 PNG, no alpha | Required by Apple, no transparency allowed |
| Splash / loading image | Between launch and first screen | 1080x1920 PNG or SVG | Godot boot splash can take it; keeps the dark BG colour so there is no flash |
| Logo / wordmark | Main menu heading area | ~800x240 SVG | Optional; today the heading is a text label |

## 2. Backgrounds

| Image | Where it appears | Suggested size / format | Notes |
|---|---|---|---|
| Screen background texture | Every screen (the new opaque `ColorRect` in `ScreenBase`) | 1080x1920 PNG, tileable or stretched | Optional: a flat `UiStyle.BG` is now correct behaviour; art would replace the ColorRect colour, one hook point |
| Story browser card backdrop | `ui/screens/story_browser.gd` cards | ~600x340 PNG each, one per story | See section 5 - the catalog schema needs an `image` field first |

## 3. Button and status icons

All small, white-on-transparent SVG, tinted by theme where possible. Each replaces or
sits beside the text on the control named in `UiStyle`.

| Image | Where it appears | Suggested size | Notes |
|---|---|---|---|
| Back arrow | `ScreenBase.back_button` on every screen | 48x48 | Could replace or precede the "Back" text |
| Close / cross | Problem screen, error states | 48x48 | |
| Check / tick | Puzzle answer accepted, story complete | 96x96 | Pairs with `UiStyle.GOOD` |
| Cross / wrong | Puzzle answer refused | 96x96 | Pairs with `UiStyle.BAD` |
| Location pin | Geo-gate puzzles, permission screen | 64x64 | `inside_radius` gates are the app's signature mechanic; worth one good icon |
| Footsteps / pedometer | `steps_at_least` gates, debug panel step block | 64x64 | |
| Refresh / sync | Story browser reload, catalog fetch | 48x48 | |
| Settings gear | Main menu -> settings | 48x48 | Optional, text button works today |

## 4. Play-screen and puzzle art

| Image | Where it appears | Suggested size / format | Notes |
|---|---|---|---|
| `count_entry` puzzle illustration | Puzzle view when the type is `count_entry` | ~800x450 PNG | Story-supplied in future; engine should show a neutral placeholder from `assets/placeholders/` when a story ships none |
| `text_entry` puzzle illustration | Puzzle view when the type is `text_entry` | ~800x450 PNG | Same placeholder rule |
| Step-type gate banner | Play screen gate panel | ~1080x300 PNG | Optional flavour per gate type (`inside_radius`, `steps_at_least`, `capability`) |

## 5. Story content images (needs a schema decision first)

`content/schema/story.schema.json` and `catalog.schema.json` have **no image fields**, so
story art cannot be referenced yet. Before any of these can ship: add optional `image`
fields to the schema, extend `StoryValidator`/`StoryLoader` to carry them, and extend
`tools/schema_lint.gd` so schema and engine constants stay in step (the OI-14 pattern).

| Image | Where it appears | Suggested size | Notes |
|---|---|---|---|
| Catalog thumbnail per story | Story browser list | ~600x340 PNG | One per story pack, e.g. `content/stories/<id>/art/thumbnail.png` (the empty `art/` dirs already exist) |
| Step image per story step | Play screen clue area | ~1080x600 PNG | Optional per step; `content/stories/harbour_windows/art/` is the first candidate |
| Join-code QR | Join game / lobby screens | generated at runtime, not an asset | Listed for completeness: a QR of the join code would need a QR generator, not an image file |

## 6. Placeholders policy

`assets/placeholders/` exists and is empty. Rule of thumb for the first art pass: ship a
neutral dark placeholder for every image above that a story or puzzle *may* omit, so no
screen ever shows a broken texture import. Placeholder filenames should match the final
filename (`thumbnail.png`, `count_entry.png`, ...) so the swap is a file replacement.

## Out of scope for this list

Fonts (`assets/fonts/`, OI-23 fixed text scale) and audio (`assets/audio/`, IDEAS #16) are
tracked by OI-24 and are not images.