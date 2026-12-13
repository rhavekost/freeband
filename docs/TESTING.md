# Testing Freeband

How the tests on the `rob` branch are laid out, how to run them, and how to add to them. The design and its
reasoning are in `docs/superpowers/specs/2026-12-12-test-architecture-design.md`; the plan that built it is
`docs/superpowers/plans/2026-12-12-test-architecture.md`. `AGENTS.md` has the upstream test commands and the
rules for protocol work.

## Running things

Installing this fork on a phone that has the upstream app: see [FORK.md](FORK.md).

Needs Xcode (the CI image is Xcode 27.2), `xcodegen`, `python3`, and `uv` (for the `cryptography` package the
protocol cross-check uses). Install the tools once: `brew install xcodegen uv`.

| Command | What it runs |
|---|---|
| `make harness` | The upstream-source manifest check, the ten upstream programs in `ios/tests/` with their counts compared to the committed ones, the fixture freshness check, the coverage gate's own Python tests, and the pre-commit hook's test. No simulator needed. |
| `make test` | The `Unit` test plan (`FreebandTests` only) on an iOS simulator. About a minute: 68 s wall time measured on an M-series Mac with a warm build (a first, cold build takes longer). Cmd-U in Xcode runs the same plan. |
| `make test-ui` | The `Full` test plan: the unit tests plus the five UI smoke tests (`ios/FreebandUITests/SmokeTests.swift`, demo mode). |
| `make coverage` | `make test`, then `scripts/coverage_gate.py` on the result bundle (`ios/build/Unit.xcresult`). Prints the per-layer table and exits 1 when an enforced layer is below its floor. |
| `make ci` | `make harness` then `make coverage`: what CI runs on every push. |
| `make hooks` | Installs the pre-commit guard for `LocalRecordings` (see below). Once per clone. |

`make test` and `make test-ui` run `xcodegen generate` first, so the generated project is always current. The
simulator defaults to `iPhone 18 Pro`; pick another with
`make test SIM='platform=iOS Simulator,name=iPhone 17'`. Extra `xcodebuild` arguments go in `XCODEBUILD_FLAGS`
(CI sets `CODE_SIGNING_ALLOWED=NO`).

### In CI

`.github/workflows/ci.yml`, on the `xcode-27` runner label, GitHub-hosted only:

- `harness` runs `make harness`.
- `unit` runs `make coverage` after `harness` passes, and uploads `Unit.xcresult`.
- `ui` runs `make test-ui` after `unit` passes, **only on pull requests, the nightly schedule (09:00 UTC) and
  manual runs**. A plain push to `rob` does not run it; it is the slow job. GitHub fires scheduled workflows only
  from the repository's default branch, which is `rob` in this fork today; if the default branch changes, the
  nightly run changes with it.

CI reports only. It does not block merges. To run the UI job on a branch without a PR:
`gh workflow run ci.yml -R rhavekost/freeband --ref <branch>`. (In this checkout `gh` defaults to the upstream
repo, so always pass `-R`.)

### VS Code with SweetPad

[SweetPad](https://sweetpad.hyzyla.dev) is a VS Code extension that builds, runs and tests Xcode projects. No
editor settings for it are committed here (there is no `.vscode/`). Open the repo in VS Code with SweetPad
installed, generate the project with `cd ios && xcodegen generate`, then build, run and test the `Freeband`
scheme from SweetPad's panel. The `Freeband` scheme's default test plan is `Unit`. `ios/Freeband.xcodeproj` is
generated and git-ignored; regenerate it after pulling changes to `ios/project.yml`.

## Layers and coverage floors

`scripts/coverage-floors.json` is the source of truth: the gate reads it, and this table is a copy. Coverage is
line coverage of `Freeband.app` from the `Unit` run, per layer (the globs are relative to `ios/Freeband/`).

| Layer | Source it covers | Floor | Enforced |
|---|---|---|---|
| Protocol | `Band/MiProtocol*.swift`, `Band/MiBind.swift` | 90% | yes |
| Activity | `Band/ActivityFiles.swift` | 90% | yes |
| Analytics | `Analytics/*` | 90% | yes |
| Data | `Data/*` | 80% | yes |
| KeyStore | `Band/KeyStore.swift` | 80% | yes |
| ExportCore | `Integrations/HealthExportPlan.swift`, `HealthExportMapping.swift`, `HealthKitWriter.swift` | 85% | yes |
| ExportService | `Integrations/HealthExportService.swift` | 70% | yes |
| AppModel | `App/AppModel*.swift`, `App/BackgroundRefreshPolicy.swift` | 60% | yes |
| BandLink | `Band/BandLink.swift` | 0% | no, until phase 5 |
| Overall | every file in `Freeband.app`: the layers above plus everything outside them, including all of `UI/` | 80% | no, report-only |

**Overall is the whole app, not the non-UI code.** `scripts/coverage_gate.py` adds every file to Overall, and the
files no layer claims (the gate lists them as "Other", which is all of `UI/` and the app entry points) count in
the denominator with their near-zero coverage. That is why Overall reads about 28.6% while every enforced layer
is above its floor. The spec's target is "overall non-UI 80%", so enforcing it needs the gate to exclude `UI/`
and the other non-layer files from Overall first. That is a separate follow-up, not part of phase 5: the roughly
15k SwiftUI lines under `UI/` stay in the denominator whether or not `BandLink` is tested.

Never lower a floor to get a build green; raise it when a layer improves. Add a layer by adding an entry to the
JSON file. Migration has no line floor: `MigrationTests` opens real old-schema stores and checks row counts.

Test folders under `ios/FreebandTests/` mirror the layers: `Protocol`, `Activity`, `Analytics`, `Ingest`,
`Store`, `Migration`, `HealthExport`, `KeyStore`, `Background`, `AppModel`, plus `Support` (shared fakes,
builders and the harness bridge), `Fixtures` and `LocalRecordings` (the opt-in suite, see below).

## Porting pattern, and `ios/tests/` is upstream's

`ios/tests/` holds the upstream standalone programs (plain `swiftc` executables). **They are upstream-owned.
Never edit, move or delete anything in there**; it would turn every upstream merge into a conflict. `make
harness` keeps running them unchanged.

Their checks are also **ported** into Swift Testing, so they run under `make test` with coverage. The pattern
(header comment of `ios/FreebandTests/Analytics/AnalyticsHarness.swift`, and the plan's Task 4):

1. Copy the program's `main.swift` to `ios/FreebandTests/<Layer>/<Name>Harness.swift`.
2. Make every file-scope declaration `fileprivate`, helpers and counters included, so copies don't collide.
3. Put the top-level statements in `enum <Name>Harness { static func run() -> HarnessResult }`.
4. Replace fixture-directory lookups (`#filePath`, `CommandLine.arguments`) with `Fixtures.url(_:)`.
5. Leave assertions, vectors and values unchanged.
6. Add a `<Name>HarnessTests.swift` that calls `run()`, expects no failures, and expects
   `passed == HarnessCounts.expected("<name>")`.

The expected counts live in `ios/FreebandTests/Support/harness-counts.txt`, recorded from the upstream programs
(`bash scripts/run-harnesses.sh --counts > ios/FreebandTests/Support/harness-counts.txt`; stdout carries only
the `count <name> <n>` lines). A port that drops or adds an assertion fails on the count.

Two checks in `make harness` catch a port that went stale after an upstream merge:

- `scripts/check-upstream-sources.sh` compares `ios/FreebandTests/Support/upstream-sources.sha256` (SHA-256
  of every upstream `main.swift` a port was copied from, the migration models, and the two Python oracles
  `check_vectors.py` and `activity_ref.py`) with the files now. It fails with `CHANGED <file>`.
- `scripts/run-harnesses.sh --check-parity` runs the programs once and compares the counts of the six
  exact-parity ones (protocol, activity, ingest, store, analytics, keystore) with `harness-counts.txt`. It fails
  with `DRIFT <name>`. The other four counts are group counts the ports do not match one for one.

On either failure: re-port the change into `ios/FreebandTests/`, regenerate the counts and the oracles
(`scripts/check-fixtures-fresh.sh` names the command), then run `bash scripts/check-upstream-sources.sh --update`
and commit the manifest with the port.

New behaviour tests (the `*Tests.swift` files that are not harness ports) are plain Swift Testing, use
`@testable import Freeband`, and touch only their own layer.

## Generated fixtures and oracles

Some tests compare Swift with an independent Python computation. The iOS test host cannot run Python, so the
expected output is generated here and committed. Swift's own output is never copied into an expectation.

| Committed file (`ios/FreebandTests/Fixtures/`) | Generated by |
|---|---|
| `protocol/expected-vectors.json` | `uv run -q --no-project --with cryptography python3 -I scripts/dump-protocol-vectors.py` |
| `activity/reference-dump.json` | `bash scripts/dump-activity-reference.sh` |
| `migration/store-v0.5.2.sqlite`, `store-v0.5.3.sqlite`, `expected-counts.json` | `bash scripts/make-migration-fixtures.sh` (synthetic rows; compiles the old schemas from `ios/tests/health-export/migration/`) |

`scripts/check-fixtures-fresh.sh` (part of `make harness`) regenerates the first two into a temp directory and
fails with `STALE <file>` and the regenerate command when the committed file differs. Re-run the generator and
commit the result after changing `ios/tests/activity/fixtures`, `activity_ref.py` or the vector dump. The
migration fixtures are not checked for freshness; regenerate them by hand only when a fixture must change.

## Real band recordings (`LocalRecordings`)

`ios/FreebandTests/LocalRecordings/` is where you put raw activity files from your own band so
`LocalRecordingTests` can check the app's parser and the Health export mapping against them. Details are in that
folder's `README.md`.

**Those files are health data.** Never commit, share or paste them, and never add them to the test bundle.

- Everything in the folder except `README.md` is git-ignored.
- `make hooks` installs `scripts/hooks/pre-commit`, which refuses a commit that stages anything else under that
  path (this catches `git add -f`). Run it once per clone.
- The suite is skipped when the folder holds only the README, which is the case in CI and on a fresh clone. The
  test plans point `FREEBAND_LOCAL_RECORDINGS` at the folder.
- A bug a recording reveals goes into the repo as a synthetic test built from the measured values, not as the
  recording (`AGENTS.md`, "Ground rules"). Device identifiers stay out of tests and commit messages too.

## Known issues pinned with `withKnownIssue`

A test that wraps an expectation in `withKnownIssue("<why>") { ... }` passes while the bug exists and records it
as a known issue. There are none at the moment. The last one, off-minute sleep phase changes overlapping in
Apple Health (`HealthKitMappingTests.offMinuteSleepStagesStayContiguousInHealth`), was fixed in
`HealthExportMapping.sleep`; `SleepExportTimelineTests` covers the sleep timeline Health gets, including random
nights in the shapes the band's files take.

When the bug is fixed, Swift Testing reports `withKnownIssue` blocks that no longer record an issue as a
failure, which is the signal to **remove the `withKnownIssue` wrapper and keep the plain `#expect`**, so the
test guards the fix. Don't delete the test, and don't loosen it to silence the failure. If the fix changes what
a stored file yields, bump `ActivityIngest.parserVersion` (`AGENTS.md`, step 9).

## What comes next

Neither of these is started.

**Phase 5: the `BandLink` seam.** `Band/BandLink.swift` (CoreBluetooth) has no tests and a 0% non-enforced floor,
which holds the Overall figure down. The spec adds a `BandTransport` protocol for the slice
of CoreBluetooth `BandLink` uses (scan, connect, discover, write, notify, state restoration), a
`CoreBluetoothTransport` wrapper with today's behaviour as the default, a `ScriptedBand` fake that answers
byte exchanges generated from the protocol vectors and synthetic activity files, and an injected clock for
timeouts and retries. The required test is the data-safety one: `BandLink` never acknowledges a file (which makes
the band delete it) unless "clear" is on and the file is complete. The depth of the seam is an open decision:
the default is to pull the fetch-queue, acknowledge and timeout/retry decisions into small pure functions and
leave the CoreBluetooth glue untested (floor around 40%); the alternative is the full transport rework (about
75%, a large diff to an upstream file). It does not start until the maintainer confirms. When it lands, set the
BandLink floor and enforce it. Enforcing Overall is a separate step (change the gate to leave `UI/` out of
it first).

**Phase C: package extraction.** Split the source into Swift package modules that follow the test folders:
Protocol + Activity become `FreebandProtocol`, Analytics becomes `FreebandAnalytics`, Ingest + Store + Migration
become `FreebandData`, HealthExport becomes `FreebandIntegrations`. The tests move with their modules and their
`@testable import Freeband` becomes the module's. Expect the layer globs in `scripts/coverage-floors.json` and
the target definitions in `ios/project.yml` to change with it. This is a large refactor of upstream files, so
merge or offer upstream changes first.
