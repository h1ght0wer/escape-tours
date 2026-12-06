# Code review - usability and stability (June 2026)

A read-only pass over the codebase, asked for as: *analyse the code and come up with optimisation and
improvement suggestions, write them down for review later. Focus on usability and stability, not new
features.* Nothing here is a rule and nothing has been changed in code; each finding names the file,
what is wrong, why it matters, and the suggested change. Findings are ordered by impact.

Method: full read of `main/`, `net/client/`, `net/server/`, `net/shared/`, `ui/screens/`,
`ui/widgets/`, `game/`, `engine/`, `platform/sensors/`, plus `l10n/ui.csv` and the checks baseline.
Every finding below was verified against file contents, not assumed.

## Baseline (verified)

- `tools/run_checks.sh` passes: the run logged to `/tmp/check_out.txt` ends with
  `ALL CHECKS PASSED`, `EXIT=0`.
- `l10n/ui.csv`: no duplicate keys (`cut -d, -f1 | sort | uniq -d` is empty) and no empty `en`/`da`
  cells.

## Findings, highest impact first

### 1. The join-code field wipes itself while the player types - usability

`net/shared/room_code.gd:26-31` - `normalize()` returns `""` if *any* character is outside
`ALPHABET`. `ui/screens/join_game.gd:47-52` - `_on_code_changed` assigns that result straight back to
`code_field.text` whenever it differs.

Consequence: the alphabet deliberately excludes `I`, `O`, `0` and `1` (spoken-aloud clarity), but a
player who types one of those excluded characters - or any punctuation, or a 7th character - sees the
entire field emptied mid-typing, with the caret reset. On a phone, where the code is "usually read
aloud by the host rather than typed" (the screen's own comment), a field that blanks itself when you
touch a wrong key reads as the app having lost your input.

Suggested change: make the in-field normalisation permissive and the validation strict, and keep them
separate. Filter character-by-character (drop characters outside the alphabet, keep the rest, upper-
case, strip spaces/dashes) instead of all-or-nothing; keep the exact-length check for `_on_join_pressed`
where it already is. If the field is still rewritten in place, preserve `caret_column` across the
assignment.

### 2. `RoomCode.generate()`'s collision fallback can only ever produce an invalid code - stability

`net/shared/room_code.gd:22-23`:

```gdscript
# Extremely unlikely with 30^6 codes, but never return a colliding code silently.
return _generate_once(rng) + str(rng.randi_range(2, 9))
```

The fallback appends one digit, producing a 7-character string. `normalize()` rejects anything whose
length is not `LENGTH` (6), so the one code path that exists to guarantee a usable code guarantees an
*unusable* one: the host would display it, every join would fail validation, and the room would be
dead on arrival. Probability is ~1 in 32^6 per pair of generations, so this will never be seen in
practice - but it is broken by construction, and "never return a colliding code silently" is the
stated intent of the line. The comment also says "30^6" while the alphabet has 32 characters.

Suggested change: retry the whole generation a bounded number of times against `avoid` and, if still
colliding, extend the *attempt loop* rather than the string - e.g. loop until a non-colliding code is
found with a generous cap, or fall back to `code + str(...)` truncated back to `LENGTH` by re-drawing
one character. Fix the comment's arithmetic while there.
### 3. No client-side watchdog for a silently dead connection - stability (group play)

`net/client/net_client.gd:185-205` pings every 5 s while connected, and `:290-291` drops every PONG
on the floor. Nothing on the client tracks "last time the relay said anything". If the socket dies
quietly - Wi-Fi roaming, NAT expiry, a phone coming back from suspend with a half-open TCP connection -
`server_disconnected` may never fire, and the group stares at a connected UI while the server reaps the
member after `MEMBER_TIMEOUT_S` (30 s, per `net/client/reconnect_policy.gd`'s own header comment).
The reconnect machinery (`_handle_loss`, `ReconnectPolicy`) is good; it is simply never triggered for
this failure mode. The server side already has the symmetric detection (`room_snapshot.stale_peers`,
`net/server/room_manager.gd:125`), so the client is the only party that cannot see the problem.

Suggested change: record a monotonic timestamp on every inbound message (including PONG) in
`_on_data_received`; in `_process`, when connected and the gap exceeds a bound (e.g. 3x
`PING_INTERVAL` plus slack), call `_handle_loss("relay stopped answering")`. This reuses the existing
loss path, policy and UI - no new failure handling, just one more trigger for it.

### 4. Gate failures are detected by substring-matching human-readable reason text - stability

`game/play/play_screen.gd:246`:

```gdscript
if not bool(result["ok"]) and String(result.get("reason", "")).contains("gate"):
```

The reason string is produced in `engine/story/story_runtime.gd:192-204` from authored gate text
(`last_gate.get("unmet", ...)`) or the literal `"gate not satisfied"`. Any edit to that text - or a
future localisation of engine reasons - silently disables the gate-state panel on the play screen, with
no error anywhere. This is the same class of fragility the guidelines warn about for stringly-typed
contracts.

Suggested change: put a structured flag on the result dictionary at the source
(`result["gate_blocked"] = true` in `StoryRuntime.submit_answer`) and branch on that. The reason text
stays for display; the control flow stops reading it.

### 5. Player-name handling is inconsistent across the three places it is collected - usability

- `ui/screens/join_game.gd:64` stores the **raw** field text (`Settings.set_player_name(name_field.text)`)
  while the name actually used to join (`:57-59`) is stripped and falls back to `DevConfig`.
- `ui/screens/create_game.gd:71-76` stores the **cleaned** name (`_clean_name()`, truncated to
  `MAX_NAME_LENGTH`).
- `ui/screens/settings.gd:156-157` stores every keystroke, and `main/settings.gd:50-57` writes the
  whole settings JSON to disk on every `set_value` - so typing a name in Settings is one synchronous
  file write per character.

None of these break the game (the server sanitises again in `net/server/guard.gd:52-66`), but the
stored name can differ from the name the room sees, and the per-keystroke disk write is avoidable I/O
on the weakest devices in the group.

Suggested change: one shared name-cleaning helper (strip, truncate, fall back) used by all three
screens before storing; debounce or defer the settings write (e.g. on focus exit or a short timer)
rather than per keystroke.

### 6. `UiMetrics.MAX_CODE_LENGTH` is a magic number decoupled from the code format - usability

`ui/theme/metrics.gd:29` sets `MAX_CODE_LENGTH := 8` while `net/shared/room_code.gd:11` sets
`LENGTH := 6`. The extra 2 characters are presumably headroom for the `ABC-123` display form
(`RoomCode.for_display`), but nothing enforces that relationship: change `LENGTH` and the field limit
drifts silently. Suggested change: derive it - `const MAX_CODE_LENGTH := RoomCode.LENGTH + 2` - or
document the +2 at the definition.

### 7. Server rate limiting measures wall-clock time - stability (relay)

`net/server/guard.gd:22` uses `Time.get_unix_time_from_system()` for the sliding-window rate limit.
An NTP correction or a manual clock change on the relay host can collapse or stretch every window at
once. Suggested change: use monotonic time (`Time.get_ticks_usec() / 1_000_000.0`) for the guard's
window maths. Small, relay-side, but the guard is the only load-shedding the relay has.

## Checked and found sound (so the next reviewer does not re-investigate)

- **Signal leaks on screen rebuild**: screens connect autoload signals (`Session`, `Catalog`,
  `Sensors`) once in `build()`; when the `Router` frees a screen, Godot 4 disconnects its signals
  automatically. No leak found.
- **Guard `_timestamps` growth**: `guard.forget()` is called on every disconnect path
  (`net/server/room.gd:68`, `net/server/room_manager.gd:89`). Bounded.
- **Team feed memory**: capped at `MAX_TEAM_FEED = 6` lines (`game/play/play_screen.gd:11,199`).
- **l10n**: no duplicate keys, no empty translations (see baseline).
- **Reconnect policy**: bounded, documented against the server's own timeouts
  (`net/client/reconnect_policy.gd` header); the waits (1..16 s, 47 s total) sit sensibly under the
  120 s room idle reaping. Finding 3 is the missing trigger, not a flaw in the policy.

## Suggested disposition

Findings 1-3 are worth fixing before any group-play field test; 4-6 are cheap cleanups that fit the
existing guidelines; 7 is relay-only and can ride along with the next server change. If the owner
agrees with any of them, the ones that are *broken* (1, 2) arguably belong in
`outstanding_issues.md` as OI entries until they are fixed.

## Disposition (owner-approved 2026-06-12: fix all seven)

The owner directed that all seven findings be fixed in one pass, docs updated as the work went.
All seven are now fixed in the working tree; `tools/run_checks.sh` passes (engine 336, relay 181,
tls 17, ui 296, l10n 9 checks). No OI entries were added - every finding is fixed, so there is
nothing left to track - and nothing was deferred.

| # | Finding | What changed |
| --- | --- | --- |
| 1 | Join-code field self-clears | New `RoomCode.filter_typed()` (per-character: keeps alphabet members, drops the rest, uppercases). `join_game.gd` filters while typing and preserves the caret; the prefill path uses it too. `normalize()` stays the strict all-or-nothing join gate, so `_on_join_pressed` validation and the existing "ambiguous characters are rejected" test are unchanged. Regression tests added in `tests/engine_checks.gd::_check_codes`. |
| 2 | `generate()` collision fallback always invalid | The fallback no longer appends a digit (which made a 7-character string that `normalize()` rejects by length); it draws a fresh full code instead. The stale "30^6" comment now says 32^6 and explains why 20 misses in a row is unreachable in practice. |
| 3 | No client idle watchdog | `net_client.gd` gains `IDLE_TIMEOUT_SECONDS` (= 3 × `PING_INTERVAL`, 15 s) and a monotonic `_last_heard_usec` timestamp updated on every received byte (including the PONGs that were previously dropped) and on connect. `_process()` declares a loss through the existing `_handle_loss` path when a connected socket goes silent, so the reconnect policy engages before the relay evicts the member at 30 s. **Unproven on hardware**: the trigger fires in `_process` and routes through the already-tested loss path, but a real half-open socket (roaming, NAT expiry, suspend) has not been exercised - it joins the OI-21 device matrix when that opens. |
| 4 | Stringly-typed gate detection | `play_screen.gd::_on_answer` now branches on the gate dictionary the runtime already attaches (`result.get("gate")` non-empty) instead of `reason.contains("gate")`. The human-readable reason stays for the player; the structure is the contract. |
| 5 | Name handling drift + per-keystroke writes | `Settings.set_player_name()` is now the single cleaning rule for all three collection paths (join, create, settings): strip, fold newlines, truncate, re-strip - the same shape the relay's `guard.clean_name()` expects. Settings writes are coalesced: the first change starts a 0.5 s timer, later changes ride it out, and `_exit_tree()` flushes a pending write so shutdown cannot lose it. |
| 6 | `MAX_CODE_LENGTH` magic number | `UiMetrics.MAX_CODE_LENGTH` is now `RoomCode.LENGTH + 2` - derived, not copied. The +2 slack is deliberate: it lets a pasted display code (`ABC-DEF`) reach the filter with its dash intact instead of being truncated mid-string. Same value (8) as before, so no behaviour change. |
| 7 | Wall-clock rate limiting | `guard.allow_message()` measures its sliding window with `Time.get_ticks_usec()` (monotonic); an NTP correction or DST change on the relay host can no longer collapse or stretch every window at once. |

What was deliberately *not* changed: `normalize()`'s strict contract (the `is_valid` gate and its
tests depend on it), the reconnect policy itself (finding 3 was a missing trigger, not a policy
flaw - see "Checked and found sound"), and the server-side timeouts, which finding 3's client
watchdog is sized against rather than modified.