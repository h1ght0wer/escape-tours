# ADR-0005: one persistent Main scene, screens as a Router stack

Status: accepted.

## Context

Godot's usual `change_scene_to_file()` throws away the current scene on every screen change. This
app has long-lived state that must survive a screen change: a `WebSocketMultiplayerPeer`, the log
ring buffer, the story runtime, and a group standing in the street mid-puzzle. On Android, a scene
reload also competes with activity pause and resize.

## Decision

`run/main_scene` is `res://main/main.tscn` and it is never swapped. It holds `Background` and a
`Screens` container; `main/main.gd` creates the `Lifecycle` node, calls `SafeArea.apply(screens)`,
binds `Router` to the container and calls `App.bootstrap()`.

`main/router.gd` (autoload `Router`) owns a stack of `Control` screens inside that container:

- `push()`, `replace()` (swap the top), `replace_all()` (wipe the stack, e.g. lobby to play),
  `pop()`, `can_go_back()`, `current_screen()`, `current_params()`, `clear()`.
- `_open()` loads the scene, calls `set_params(params)` **before** `add_child()`, so a screen can
  read its parameters while `ScreenBase._ready()` builds itself.
- Transitions are 0.16 s fades, honoured only when `Settings.motion_effects` is on.
- Fading-out screens are tracked in `_fading` and their tweens in `_screen_tweens`;
  `finish_fading()` kills the tweens and frees the screens synchronously at quit. Fade callbacks
  are bound by `get_instance_id()`, never by node reference, because a callback can arrive after
  the screen is gone and a freed node cannot be passed as an argument.
- Load failures set `Router.load_error` and return `null`; `App.go()` turns that into the problem
  screen. Headless tools use the same autoloads without a container, so "no container" is a
  warning rather than an error.

## What it buys

- A real back stack for the Android gesture (ADR-0006) and no session loss when a screen changes.
- Every screen is a standalone scene that can be instantiated in a test - `tests/ui_checks.gd`
  builds all nine registered screens without playing the app.
- The app never reloads a scene, so a screen change cannot interrupt a live relay connection.

## What it costs

- Screens are responsible for their own lifetime: a screen that leaves children behind leaks into
  the next screen.
- Godot renames a repeated screen node (`MainMenu`, `MainMenu2`), so nothing may depend on a
  screen's node name - checks match it against a pattern instead.
- No free scene-transition behaviour: fading, layering and `move_to_front()` are ours to get right.

## When to revisit

If the app needs true dialogs (modal pickers over a screen), add them as children pushed by
`Router` rather than reintroducing scene changes. If a screen ever needs its own scene tree
(e.g. a 3D view), keep it a child of `Screens` and let `Router` stay the only owner of the stack.
