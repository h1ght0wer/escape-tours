# ADR-0006: App owns navigation, and the back gesture belongs to the screen

Status: accepted.

## Context

Ten screens, three ways to enter play (menu, hosted room, joined room), a relay that can move a
phone from lobby to play without the player touching anything, and an Android back gesture that by
default kills the app mid-story. Something has to own which screen is showing - and something has
to decide what "back" means when there is nothing behind you.

## Decision

`main/app_state.gd` (autoload `App`) is the only navigator. `App.SCENES` maps each `State`
(`BOOT, MENU, STORY_BROWSER, CREATE_GAME, JOIN_GAME, LOBBY, PLAY, SETTINGS, COMPLETE, ERROR`) to a
screen path. Screens never instantiate or call each other; they call a named helper
(`App.browse_stories()`, `App.open_settings()`, `App.open_lobby(story_id)`, `App.enter_menu()`) so
screen scripts do not depend on how App stores its states.

Session events navigate too: `story_started` to PLAY, `story_completed` to COMPLETE, a lost relay
connection to ERROR. A group member's phone follows the group without the UI knowing about the
relay.

`App.go()` always uses `Router.replace()`, so the stack stays one screen deep by design: back from
a sub-screen means "go home", not "back to where I came from".

`application/quit_on_go_back` is `false` in `project.godot`, so `main/lifecycle.gd` receives
`NOTIFICATION_WM_GO_BACK_REQUEST` and calls `App.handle_back()`, which tries, in order:

1. the current screen's `on_back_request()` - a screen may handle the gesture itself and return
   `true`;
2. `Router.pop()` if there is a stack to unwind;
3. `App.enter_menu()`;
4. `false` only at the menu, which is what lets the gesture end the app.

`PlayScreen.on_back_request()` requires two presses: the first shows `GAME_BACK_CONFIRM` and keeps
the story open, the second calls `App.enter_menu()`, which saves progress. `ScreenBase` routes its
own Back button through `App.handle_back()` as well, so a tap and a swipe cannot behave differently.
`ScreenBase.go_back()` remains the fallback for screens that override it (the problem screen).

## What it buys

- A stray back gesture cannot cost a group its place in a story, and there is no state where the
  player is trapped: play leaves on the second press, every other screen goes home, the menu quits.
- One place lists every screen (`App.SCENES`), which is what `tests/ui_checks.gd` walks and what a
  reviewer can check against `docs/ops/testing.md`.
- Rules are testable headlessly: `ui_checks` asserts each of the four back outcomes.

## What it costs

- `App` is a hub: adding a screen means adding a state, a scene path and a helper there.
- No deep stack today. A flow that genuinely needs "back to where I came from" (create game → story
  picker → back to create game) would need `App.go()` to push for forward navigation, and the back
  checks in `tests/ui_checks.gd` rewritten to match (tracked as OI-05).
- `handle_back()` reaching the *screen* means a screen can silently swallow the gesture. Only
  `PlayScreen` does, and only for one press.

## When to revisit

If a screen needs a confirmation dialog rather than a repeated press, add it to `on_back_request()`
rather than special-casing a state in `App` or `Router` - that is the reason the hook exists.
