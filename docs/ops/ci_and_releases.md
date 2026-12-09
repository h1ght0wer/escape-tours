# CI, releases and the Unraid install

Two workflows live in `.github/workflows/`; nothing else about the project changes
when they run.

## What runs, and when

| Trigger | Workflow | What it does |
| --- | --- | --- |
| push to `main`, pull request, manual dispatch | `ci.yml` | Runs `tools/run_checks.sh` - every headless suite (story lint, schema lint, engine, relay, TLS, UI, l10n) against the pinned Godot 4.6.3-stable binary, downloaded and sha256-verified in the job. |
| push of a `v*` tag | `release.yml` | The same checks first (`ci.yml` as a reusable workflow), then, only if they pass: builds the Android debug APK with `tools/build_android.sh`, builds and pushes the relay image to GHCR, and creates a GitHub release carrying the APK. |
| push to `main` or a pull request that touches the export half, manual dispatch | `ios.yml` | On an Apple runner: exports the iOS preset to an Xcode project and compiles it for the iOS simulator, unsigned. Path-filtered and not part of the release gate - see "The iOS job". |

The engine is pinned by sha256 in all three workflows and in
`services/ops/docker/Dockerfile`; the export templates are pinned by
`TEMPLATES_SHA256` in `release.yml` and reused by `ios.yml`, which pins the
macOS editor binary separately as `GODOT_MACOS_SHA256` because it is a different
asset of the same release. Bumping the engine means updating all of
them together - a mismatched digest fails the run rather than importing a
different engine than the tests ran against.

The Android job leans on what the `ubuntu-latest` runner image already ships
(Temurin 17, the Android SDK with build-tools) and caches the 1.2 GB export
templates by their digest; `tools/build_android.sh` gets `SKIP_CHECKS=1` there
because the checks job already ran the same suite. The APK is signed with the
debug keystore Godot generates on first export - same as a local build, same
caveat as `docs/ops/running_locally.md`: it proves the export path and the
signature, not a phone.

## The iOS job

`ios.yml` runs on `macos-15` - not `macos-14`, which left the GitHub Actions image list on 2 November
2026, and not `macos-26`, because this preset deploys to iOS 14 and the Godot 4.6 iOS template predates
the Xcode generation that image carries. Asking for a retired image does not fail loudly: the job is
cancelled a second after it is queued, with no steps and no log. It downloads the pinned macOS editor
binary (`GODOT_MACOS_SHA256`, the
digest of `Godot_v4.6.3-stable_macos.universal.zip`) and the same pinned export templates as
`release.yml`, but unpacks only `templates/ios.zip` and `templates/version.txt` - the iOS export needs
nothing else out of a 1.2 GB archive - and then runs `tools/build_ios.sh`, which does two things:

1. `godot --headless --export-debug iOS build/ios/escape-tours.xcode.project`, which writes an Xcode
   project (`escape-tours.xcode.xcodeproj`, its sources folder, the `.pck`, the Godot and MoltenVK
   xcframeworks, `Images.xcassets`, the launch screen and the `Info.plist`);
2. `xcodebuild -project ... -scheme escape-tours.xcode -sdk iphonesimulator -configuration Debug build`
   with `CODE_SIGNING_ALLOWED=NO`, which compiles it on the simulator without a signing identity.

The `.app` from that build is uploaded as the `ios-simulator-app` artifact, and the job prints the
exported plist's `NS*UsageDescription` keys, device family and minimum system version, because those
are the part the permission screen promises (OI-04).

What it proves is the export and the native compile. What it cannot prove is everything an Apple
account is: a build on a phone, an archive, an `.ipa`, an App Store submission. Those need the real
ten-character team id in `export_presets.cfg` (a placeholder `XXXXXXXXXX` today), a signing identity
and a provisioning profile - `application/export_project_only=false` makes Godot try the archive itself,
and the alternative is handing `build/ios/escape-tours.xcode.xcodeproj` to Xcode or fastlane.

Two choices worth keeping:

- **Path-filtered.** The native compile depends on `export_presets.cfg`, `project.godot`, `platform/`,
  `ios/` and this pipeline. A GDScript change is compiled into the `.pck`, which the check suites
  already run; Apple minutes cost ten times Linux minutes, so they are spent where they can fail. A
  `workflow_dispatch` runs it regardless of what changed.
- **Outside the release gate.** `release.yml` does not depend on this job. A red Apple runner must not
  be able to hold back an Android APK or the relay image; the gate on a tag is `ci.yml`.

### The first runs

The push that added this workflow also showed what it does not do yet. On `8a9abdf`: `ci.yml` green
(`checks` job, all five headless suites), `ios.yml` **cancelled a second after it was queued** - zero
steps, no log - because it asked for `macos-14`, an image retired in November 2026. A job whose runner
label no longer exists never reaches a step, so the symptom is a cancelled run rather than an error in a
log; `macos-15` is the label that reaches one.

On `93c5fe9`, with the label fixed, the job reached every step and failed in the export step. Reading the
reason was the actual obstacle: on a public repository with no signed-in session,
`GET /actions/runs/<id>/logs` answers `403`, the artifact zip answers `401` and the job summary endpoint
answers `404`. Annotations are the one part of a run a signed-out browser sees, so a failed job now prints
its own diagnosis as a `::error::` annotation and keeps the whole `build/ios-build.log` in an artifact for
someone who can sign in. Two guesses went in with that: the template directory resolved per OS (macOS reads
`$HOME/Library/Application Support/Godot/export_templates`, the engine's macOS `get_user_data_dir()` in
`platform/macos/os_macos.mm`; Linux reads `$XDG_DATA_HOME/godot/export_templates`) and an import pass when
`SKIP_CHECKS=1`. Neither made it green.

The annotation then said what happened, on `48363332531`:

```
ios job failed on 85066af (Xcode 16.4)
== import ==
tools/build_ios.sh: line 46: 1706 Killed: 9 "$@"
== templates: /Users/runner/Library/Application Support/Godot/export_templates/4.6.3.stable ==
== export-debug iOS -> build/ios/escape-tours.xcode.xcodeproj ==
tools/build_ios.sh: line 46: 1719 Killed: 9 "$@"
iOS export failed with exit code 137
```

So the templates were in the right place and neither Godot process ever printed a line: the engine was
SIGKILLed at launch. On Apple Silicon an executable whose signature does not validate is killed at launch
instead of reported, and the job had been running a bare copy of `Godot.app/Contents/MacOS/Godot` pulled out
of the bundle. The install step now keeps the bundle whole, clears any quarantine attribute, signs it
ad-hoc, and probes it with `--headless --version` before anything depends on it; the probe travels with the
cache and appears in the annotation and the artifact. The runner's Xcode is 16.4 - the fact `macos-15` was
chosen to keep, since this preset deploys to iOS 14.

The Apple half stayed unproven through all of it: each run got further, none reached an app bundle.

### What the compile then found

The next run (`48366564232`) exported successfully - the engine ran, `build/ios` filled up, the Xcode
project existed - and failed at the link instead:

```
ld: warning: ignoring file '.../libgodot.a(popup_menu.ios.template_debug.x86_64.simulator.o)':
    found architecture 'x86_64', required architecture 'arm64'
Undefined symbols for architecture arm64:  "_main"
ld: symbol(s) not found for architecture arm64
** BUILD FAILED **   (2 failures)   xcodebuild failed with exit code 65
```

That is not a bug in this project: Godot 4.6.3 ships an iOS simulator slice named
`ios-arm64_x86_64-simulator` whose `libgodot.a` contains x86_64 object members only - 2158 members named
`*.ios.template_debug.x86_64.simulator.o`, none for arm64, checked against the downloaded `ios.zip` and
against the exported framework. An arm64 simulator link therefore has nothing to link against. The script
now derives the architecture from what the exported framework actually holds - arm64 if its simulator
archive really has arm64 members, x86_64 otherwise - prints the choice, and takes `IOS_ARCH` as an
override. The count behind the choice is printed too (`== simulator archive: 2158 .x86_64.simulator.o ==`)
and carried by the failure annotation, so a link failure reports what the archive holds and not only what
the linker complained about. The consequence is worth knowing before you try to run the artifact: on an
Apple Silicon Mac the x86_64 simulator app runs under Rosetta, and the device build (`-sdk iphoneos`,
arm64) is the slice the template supports natively.

### The run that never ran

Three attempts in a row (`48369004592`, `48374746021`, `48379223761`) produced no annotation and no
artifact, because there was no build. Each waited fifteen minutes and then failed with `The job was not
acquired by Runner of type hosted even after multiple attempts` and an `Internal server error` annotation,
beside the standing runner notice *"Due to capacity constraints, jobs targeting macOS arm64 runners may
experience longer queue times"*. A step list of nothing and a failure with no log is infrastructure, not the
pipeline: the diagnostics steps belong to a job that started, so the one failure mode they cannot report is
this one. Re-running is the fix - `Actions → iOS → Run workflow` (`workflow_dispatch`) is enough, and the
path filter means a docs-only commit will not spend a queue slot. Until such a run exists, the iOS compile
is unproven, and the pipeline's own claim stops where the export does: export and plist are known good on
`macos-15`, the compile step has not had a machine since the `-destination`/`-arch` conflict was removed.

### The flag conflict

The next run (`48373108223`, 1m 37s) did reach a runner and did what it was asked. The engine probe in the
annotation shows an ad-hoc signed universal bundle (`Format=app bundle with Mach-O universal
(x86_64 arm64)`, `Signature=adhoc`) that runs, the export step wrote the 440 MB project, and the compile
asked for the architecture the template's archive actually holds. Xcode then refused the command:

```
Build settings from command line:  ARCHS = x86_64  SDKROOT = iphonesimulator18.5
xcodebuild: error: destination implies architecture, architecture must not also be specified.
xcodebuild failed with exit code 70
```

`-destination 'generic/platform=iOS Simulator'` and `-arch` are mutually exclusive on Xcode 16.4, so the
destination is gone: the build is named by `-sdk iphonesimulator -arch "$IOS_ARCH" ONLY_ACTIVE_ARCH=NO`.
The project's own `ARCHS` is `arm64` in the exported `project.pbxproj`, which is why the override has to be
explicit rather than left to Xcode. The remaining unknown is the link itself - the earlier arm64 attempt
also reported that the SDK's `SwiftUICore.tbd` is not an allowed client of this product, and whether that
matters for an x86_64 link is what this run will show.

## One-time GitHub setup

The `origin` remote is `git@github.com:h1ght0wer/escape-tours.git` (SSH -
GitHub rejected password auth over HTTPS in 2021). To authenticate from this
machine, add the generated key once: copy the contents of
`~/.ssh/id_ed25519.pub` into https://github.com/settings/ssh/new (any title),
then verify with `ssh -T git@github.com` (it greets you by name once the key
is accepted). If the repository does not exist on GitHub yet, create it first
(https://github.com/new, name `escape-tours`, no README - GitHub does not
auto-create on push). `gh` is not installed here; if you install it later,
`gh auth login` is the alternative to the SSH key.

After the first `v*` tag push, GHCR creates the package **private**. Make it
public once so Unraid can pull it without credentials: repo → Packages →
`escape-tours-relay` → Package settings → Change visibility → Public. If the
GitHub owner is not `h1ght0wer`, the workflow image paths adapt automatically
(`github.repository_owner`), but the literal `<Repository>` in
`services/ops/unraid/escape-tours-relay.xml` must be edited to match.

`ios.yml` needs no secret and no repository variable today: it compiles for the
simulator with signing switched off. Turning it into a device build is not a
secrets problem - the team id lives in `export_presets.cfg`, and the certificate
and provisioning profile belong to an Apple account, which a runner cannot
invent. Expect that step to happen in Xcode or fastlane on a Mac that has the
account, not here.

## Cutting a release

```bash
git tag v0.2.0 && git push origin v0.2.0
```

That produces a GitHub release with `android-debug.apk` attached and the image
at `ghcr.io/<owner>/escape-tours-relay:v0.2.0` (plus `:latest`). The relay
image is linux/amd64 only - Unraid is x86_64; add `linux/arm64` to the
`platforms` line in `release.yml` if an ARM NAS ever appears.

## Installing the relay on Unraid

With the image public, either:

- Docker tab → **Add Container** → paste
  `https://raw.githubusercontent.com/h1ght0wer/escape-tours/main/services/ops/unraid/escape-tours-relay.xml`
  as the template URL, or
- copy the same file to `/boot/config/plugins/dockerMan/templates-user/` on the
  server and pick it in the Template dropdown.

The template exposes ports 9000 (relay) and 9001 (monitor, 0 disables), the
optional monitor token, and the TLS cert/key pair (both or neither - the relay
fails closed, OI-08). The relay is stateless (ADR-0017); no appdata volume is
needed for correctness.

## Updating the relay from the Unraid GUI

Unraid's Docker tab offers an update action for containers whose template
carries a `<Repository>`: it queries the registry for that repository and,
when the running image is older than the registry's tag, offers to pull and
recreate the container. Three things make that work here:

1. The template's `<Repository>` is `ghcr.io/h1ght0wer/escape-tours-relay`
   with **no tag** - Unraid then tracks `:latest`. Do not pin it to a version
   tag; that would freeze the container on one release.
2. `release.yml` always pushes `:latest` alongside the version tag, so every
   release moves the tag Unraid compares against.
3. The GHCR package is public, so Unraid needs no registry credentials.

Flow for a new release: push/move the `v*` tag → workflow publishes a new
`:latest` → the Docker tab shows the container as updatable (reload the page
or use the tab's check-for-updates if the badge lags) → click update → Unraid
pulls and recreates the container. Recreation is the documented recovery path
for a stateless relay (ADR-0017); live rooms drop and the room code changes.

Prerequisite: the running container must have been created **from the corrected
template**. A container added from an older cached template keeps that old
`<Repository>` and will never be seen as updatable - overwrite
`/boot/config/plugins/dockerMan/templates-user/escape-tours-relay.xml` and
re-add the container once.

Caveat: Unraid's native update check is Docker-Hub-centric and its behaviour
for third-party registries is not documented; verify the badge actually
appears after the next release. If it does not, the fallbacks are the CA Auto
Update plugin (dcflachs) pointed at the template, or a User Scripts cron that
recreates the container from the template after `docker pull`.

## What is not proven yet

The workflows have never run on GitHub - they are committed ahead of the first
push, and the first `v*` tag is the real test. The static parts that can be
checked locally are: the checksums (verified against the GitHub release asset
list), `templates.tpz` being a zip with a `templates/` prefix (verified), and
`bash -n tools/build_android.sh`.

`ios.yml` is parsed as YAML and its macOS digest was computed from the downloaded
`Godot_v4.6.3-stable_macos.universal.zip`, but the job itself has never run: `xcodebuild` needs an
Apple machine, and there is none here. What was verified locally is the export half - `tools/build_ios.sh`
on Linux wrote `build/ios/escape-tours.xcode.xcodeproj` with the `.pck`, both xcframeworks and the
`Info.plist` holding the two `NS*UsageDescription` keys - and that the engine's own copy of the Godot
templates contains `ios.zip`. The compile, the simulator run and the artifact upload are unproven until
the first run.