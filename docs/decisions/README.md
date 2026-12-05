# Decisions

Short ADRs for the choices that are expensive to undo. Numbering follows the order the
decisions were taken; each file states the context, the decision, what it costs and what
would make us revisit it.

| ADR | Decision |
| --- | --- |
| [ADR-0001](ADR-0001-one-godot-project-for-app-and-relay.md) | One Godot project holds both the app and the headless relay. |
| [ADR-0002](ADR-0002-client-side-answers.md) | Answers are checked client-side; the relay only shares room state. |
| [ADR-0003](ADR-0003-a-story-is-data-validated-before-it-can-be-played.md) | A story is a JSON package, validated before it can be played. |
| [ADR-0004](ADR-0004-a-puzzle-type-is-a-registered-string-never-a-script-path.md) | A puzzle type is a registered string, never a script path. |
| [ADR-0005](ADR-0005-one-persistent-main-scene-screens-as-a-router-stack.md) | One persistent Main scene; screens are a Router stack. |
| [ADR-0006](ADR-0006-app-owns-navigation-and-the-back-gesture-belongs-to-the-screen.md) | App owns navigation; the back gesture belongs to the screen. |
| [ADR-0007](ADR-0007-sensors-are-capabilities-and-the-simulated-provider-answers-by-default.md) | Sensors are capabilities; the simulated provider answers by default. |
| [ADR-0008](ADR-0008-a-step-the-device-cannot-measure-has-an-authored-fallback.md) | A step the device cannot measure needs an authored fallback. |
| [ADR-0009](ADR-0009-one-translation-csv-both-locales-checked-against-the-code.md) | One translation CSV, both locales, checked against the code. |
| [ADR-0010](ADR-0010-checks-are-headless-godot-scenes-not-a-test-framework.md) | Checks are headless Godot scenes, not a test framework. |
| [ADR-0011](ADR-0011-everything-the-app-writes-goes-to-user-storage.md) | Everything the app writes goes to `user://`; saves are per story. Amended: a re-hosted room is resumed from its host's save, so a save is read by group recovery too. |
| [ADR-0012](ADR-0012-group-progress-is-last-write-wins-and-the-relay-is-dumb.md) | Group progress is last-write-wins; the relay is deliberately dumb. |
| [ADR-0013](ADR-0013-an-engine-api-is-used-only-after-this-engine-build-has-been-shown-to-have-it.md) | Verify a Godot API against this engine build before using it. |
| [ADR-0014](ADR-0014-a-downloaded-story-is-verified-or-refused-and-the-refusal-is-shown.md) | A downloaded story is verified or refused, and the refusal is shown to the player. |
| [ADR-0015](ADR-0015-the-groups-story-cursor-has-one-writer.md) | The group's story cursor has one writer: the host publishes progress, members publish facts. Supersedes ADR-0012. |
| [ADR-0016](ADR-0016-a-lost-connection-is-retried-and-the-room-is-asked-for-by-code.md) | A lost connection is retried on a bounded schedule, and the room is asked for by the code it remembers - never re-created by whoever happens to come back. |
| [ADR-0017](ADR-0017-a-room-lives-as-long-as-its-members-and-a-relay-restart-is-not-a-save-system.md) | A room lives as long as its members: the relay keeps no room state on disk, and a relay restart is recovered by room code, not by a save. Amended: the phone that re-hosts a room seeds it from its own progress, so the step survives even though the relay still stores nothing. |
| [ADR-0018](ADR-0018-a-permission-is-explained-before-it-is-asked.md) | A permission is explained before this phone is asked for it, once per story; a phone that already refused is not nagged, and Settings is where a refusal is found again. |
| [ADR-0019](ADR-0019-a-check-with-a-listener-runs-it-in-its-own-process-and-dials-for-readiness.md) | A check with a listener runs it in its own process - one `MultiplayerAPI` holds one peer - and proves readiness by dialling through the production client, because headless `StreamPeerTCP` never leaves `STATUS_CONNECTING`. |

Write a new ADR when a decision changes how a feature is built, not merely how it looks.
Keep each one under a page and keep the code comments pointing at it.

Something unfinished, unproven or deliberately deferred is not an ADR: it goes in
[`../design/outstanding_issues.md`](../design/outstanding_issues.md). The rules to follow when
changing code are in [`../design/guidelines.md`](../design/guidelines.md).