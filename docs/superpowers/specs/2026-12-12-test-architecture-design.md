# Test architecture and coverage for the rhavekost/freeband fork

Date: 2026-12-12 · Branch: `rob` · Status: draft for Rob's approval (reviewed by a builder check)

## Intent and why

Rob forked Freeband (cobanov/freeband) to run it on his own Xiaomi Smart Band 10 (a plain Band 10, not a Pro).
He builds it on his own developer account, and it writes the band's sleep stages, heart rate, SpO2 and HRV
to Apple Health. From there the data goes to his HealthLog. Two reasons for a real test suite:

1. **Safe merging.** The `rob` branch is upstream main plus other people's work: PR #13 (Apple Health export)
   and rfivesix's background-sync branch. More merges will follow. A broken parser or export silently corrupts
   or drops health data, so every merge needs a gate.
2. **Coming back to iOS development.** The suite should use the standard Apple tooling Rob will reuse in his own
   apps: Xcode test targets, Swift Testing, test plans, coverage, CI. It should run from Xcode, the CLI and
   VS Code (SweetPad).

Today the repo has 10 standalone `swiftc` test programs: protocol, activity, ingest, store, analytics, keystore
from upstream main, plus health-export, health-export/store, health-export/migration (PR #13) and
background-refresh (rfivesix). They are good at checking correctness, but nothing
runs them automatically, there is no coverage, and the Bluetooth layer (`BandLink`), `HealthExportService`,
`AppModel` and the UI have no tests at all.

## Goals

- Add an Xcode unit-test target and a UI-test target, defined in `ios/project.yml` (XcodeGen) and driven by a
  `.xctestplan`.
- Bring all 10 existing test programs' checks into Swift Testing, so they count toward coverage.
- Add tests for the untested layers through small seams (fakes), not real hardware.
- Report coverage per layer, with a floor for each layer that CI enforces.
- Run CI on every push to the fork (GitHub Actions; the fork is public, so its macOS runners are free).
- Organize the tests so the later move to a Swift package (approach C, see below) is mechanical.

## Non-goals

- Moving source files into a package now. That is the later phase.
- Rewriting `BandLink` or `AppModel`. Seams are added, but behaviour stays the same.
- Tests against a real band in CI.
- Pixel-exact UI snapshot testing.
- App Store distribution.

## Anti-goals (a failure even if the suite technically works)

- **Real personal data or device identifiers in the repo.** Upstream's rule stands: fixtures are synthetic or
  come from Gadgetbridge vectors. Rob's real band recordings stay in a git-ignored local folder.
- **A slow or flaky suite that people learn to ignore.** The unit test plan must stay under about 2 minutes
  locally.
- **Large edits to upstream files** that turn every future merge into a conflict. Seams are minimal and are
  offered upstream as PRs where reasonable.
- **Adding third-party dependencies.** The project has none, and stays that way: Swift Testing and XCTest are
  built in.

## Constraints

- Xcode 27, iOS 17 deployment target, Swift 5 language mode, XcodeGen 2.49+.
- SwiftData model code needs the full Xcode toolchain. It can't be compiled with the Command Line Tools alone
  (this is why the `store` and `migration` programs fail on a CLT-only Mac).
- The protocol test's Python cross-check (`ios/tests/protocol/check_vectors.py`) needs `cryptography`.
  Run it with `uv run --no-project --with cryptography`.
- Gadgetbridge fixtures are AGPL. They stay test data only, and no Gadgetbridge code is translated.
- Fork identifiers (bundle ID prefix `dev.cobanov` → `com.rhavekost`, `DEVELOPMENT_TEAM`, BG task ID, Keychain
  service) change in a separate prerequisite commit. Test targets must use the same prefix.

## Approaches considered

| | Approach | Trade-off |
|---|---|---|
| A | Keep the 9 programs; add a runner script, CI and instrumented coverage | Smallest change. But there's no Xcode or VS Code integration, and the untested layers stay untested. |
| **B** | **Xcode test targets alongside the code; port the programs; add seams and fakes** | **Picked now.** Standard iOS tooling, real coverage, no files move, so upstream merges stay easy. |
| C | Extract the core (protocol, parsing, analytics, data mapping) into a local Swift package with `swift test` | Rob's preferred end state: fastest tests and the cleanest architecture. But it moves many files, so every upstream merge conflicts. **Later phase.** |

Decision (Rob, 2026-12-12): **B now, migrate to C later.** B's test layout must make that migration a move, not
a rewrite.

## Design

### Targets and files

```
ios/
  project.yml                 + FreebandTests (bundle.unit-test, host: Freeband)
                              + FreebandUITests (bundle.ui-testing)
  Freeband.xctestplan         configurations: "Unit" (default), "Full" (Unit + UI); coverage on, Freeband target only
  FreebandTests/
    Protocol/                 MiProtocol, MiProtocolV1, MiBind, crypto (AES-CCM, HKDF, HMAC) vectors
    Activity/                 ActivityFiles parsers, sync plan, fuzz
    Ingest/                   IngestMapper, Calibration, refile
    Store/                    SwiftData store, idempotent re-ingest, parserVersion re-parse
    Migration/                v0.5.2 → current, v0.5.3 → current schema migration
    Analytics/                scores, series, analysis
    HealthExport/             plan, mapping, HRV, service (with fake writer)
    KeyStore/                 manifest key reading, Keychain vault (fake)
    Background/               refresh policy, scheduling
    BandLink/                 session state machine over ScriptedBand
    AppModel/                 orchestration with fakes
    Support/                  fakes, fixture loading, builders
    Fixtures/                 synthetic + Gadgetbridge vectors (copied/linked from ios/tests)
  FreebandUITests/            smoke flows in demo mode
Makefile (repo root)          test, test-ui, coverage, harness, ci
.github/workflows/ci.yml
scripts/coverage-gate.sh      reads `xcrun xccov view --report --json`, enforces per-layer floors
```

The test folders map one-to-one onto the future package modules: Protocol + Activity → `FreebandProtocol`,
Analytics → `FreebandAnalytics`, Ingest + Store + Migration → `FreebandData`, HealthExport → `FreebandIntegrations`.
Tests use `@testable import Freeband` and only touch the API of their own layer. In phase C, the import becomes
the package module's.

### Porting the existing programs

The upstream programs in `ios/tests/` are **kept unchanged and still run** in CI (job `harness`). Upstream owns
them, and deleting them would cause merge conflicts. Their assertions are **ported** into Swift Testing, using
parameterized `@Test(arguments:)` for vector tables. A program counts as ported when its Swift Testing suite
covers every case it checks (the case counts must match: activity 169, analytics 285, ingest 481, and so on).
The Python cross-checks stay in the `harness` job.

### Seams (production-code changes; each is small and offered upstream where sensible)

1. **Apple Health:** a `HealthKitWriting` protocol already exists (`Integrations/HealthKitWriter.swift`).
   Inject it into `HealthExportService`, with the real writer as the default. Add `FakeHealthKitWriter`, which
   records samples, sync identifiers and deletions.
2. **Bluetooth:** add a `BandTransport` protocol for the slice of CoreBluetooth that `BandLink` uses: scan,
   connect, discover, write, notify and restore state. `CoreBluetoothTransport` wraps `CBCentralManager` with the
   current behaviour. `ScriptedBand` is a fake band that answers scripted byte exchanges. Those exchanges are
   generated from the protocol test vectors and the synthetic activity files, never from a real device.
   `BandLink` takes the transport in its initializer (default: CoreBluetooth). This seam is offered upstream as
   its own PR.
3. **Clock and scheduler:** inject a clock or timer provider for `BandLink`'s timeouts and
   `BackgroundRefreshPolicy` scheduling, so timeout and retry paths run instantly in tests.
4. **AppModel:** add initializer parameters with defaults for the link, the export service, the vault and a
   settings store. No behaviour change.
5. **Test-host launch guard** *(Claude's call)*: when the app is launched as the unit-test host (detected via the
   XCTest environment), `FreebandApp.init` skips `AppSession.shared`'s real store, `CBCentralManager` creation
   and background-task registration. Tests then build their own in-memory containers and fakes.
6. **Settings** *(Claude's call)*: `AppModel`'s ~20 direct `UserDefaults.standard` reads go through an injected
   `UserDefaults` instance (default `.standard`). Tests use a per-test suite name, so they don't share state and
   can run in parallel. This covers `clearBandAfterSync`, which decides acknowledgement.
7. **Vault** *(Claude's call)*: the static `Vault` enum (`Band/KeyStore.swift`) gets a `KeyVaulting` protocol
   and a default instance. `AppModel`/`BandView` call the instance, and tests use an in-memory vault.
8. **HealthKit mapping visibility** *(Claude's call)*: `HealthKitWriter`'s private sample-building function
   becomes `internal`, so the sleep-stage → `HKCategoryValueSleepAnalysis` mapping can be unit-tested directly.

### What each layer tests, and its coverage floor

| Layer | What it tests | Floor |
|---|---|---|
| Band protocol + crypto | vectors, framing, auth handshake, bad input | 90% |
| ActivityFiles | every file kind, truncated/half-fetched files, fuzz, sync plan acknowledge rules | 90% |
| Analytics | scores, contributors, confidence, edge days (no night yet) | 90% |
| Ingest / Data | mapping, idempotent re-ingest, re-parse on parserVersion bump, store recovery | 80% |
| Migration | old schemas open and migrate, with no data loss | (checked by tests, no line floor) |
| Health export | sleep stage → HK category mapping, sync IDs, dedup, reconcile/delete ranges, incremental export, export off | 85% (plan/mapping), 70% (service) |
| KeyStore | manifest parsing, missing key, vault failure surfaced | 80% |
| BandLink | connect/auth/fetch/ack/timeout/retry/reconnect; **never acknowledges unless "clear" is on and the file is final** | 60% to start, 75% target |
| AppModel + background | sync → ingest → export pipeline, background run within its time budget | 60% |
| UI | launch in demo mode (`DemoData.variant` launch argument): Today, Sleep, Trends, Settings; the Apple Health screen shows its "unavailable with demo data" message *(Claude's call: no extra launch mode; the toggle logic is unit-tested in HealthExport)* | smoke only, not counted |

Overall target for non-UI code: **≥ 80%** (Rob's standard). `scripts/coverage-gate.sh` fails CI when any layer
drops below its floor.

**Data-safety tests that must exist** (they protect Rob's health data):
- A file the band reports but that is half-fetched is never acknowledged, so the band never deletes it.
- Re-ingesting the same file gives identical rows.
- Health export never writes a duplicate for the same sync identifier.
- Deleting local data never deletes Apple Health entries outside Freeband's own rebuilt ranges.
- Migrating from every shipped schema keeps all rows.

### Running it

- **Xcode:** ⌘U runs the "Unit" plan; the "Full" plan adds the UI tests.
- **CLI:** `make test` runs `xcodegen` plus `xcodebuild test -testPlan Freeband -only-test-configuration Unit`
  on an iOS simulator. `make coverage` prints per-layer coverage. `make harness` runs the upstream programs
  and the Python cross-checks.
- **VS Code:** SweetPad's test runner, with `xcode-build-server` for code intelligence.
- **CI (GitHub Actions):** on push or PR to `rob`, run `harness` → `unit` (with the coverage gate) → `ui`
  (on PRs and nightly). **GitHub-hosted runners only** *(Claude's call: a self-hosted runner on Rob's M4 would
  let a stranger's pull request to a public repo run code on the machine that holds his signing setup and health
  data)*. Use the newest Xcode the runner image offers, pinned; Xcode 27 isn't required, because the app targets
  iOS 17. Xcode Cloud can be added once the paid account exists.
- **Default branch** *(Claude's call)*: make `rob` the fork's default branch, so scheduled (nightly) workflows
  run from it. `main` stays a pure mirror of upstream.
- **Local real-recording suite** *(Claude's call)*: an opt-in suite that runs when a git-ignored
  `ios/FreebandTests/LocalRecordings/` folder exists, and is skipped otherwise (always in CI). This is where Rob's
  plain-Band-10 files prove the parsers work on his model. A pre-commit check refuses commits that add files under
  that path.

### Phases

0. **Prerequisite:** install Xcode, change the fork identifiers, generate the project, and get all 10 programs
   green (including `store` and `migration` with full Xcode).
1. Targets, test plan, Makefile, CI skeleton and the `harness` job.
2. Port the pure layers (protocol, activity, analytics, ingest, health-export plan/mapping, keystore,
   background), then turn on the coverage gate.
3. Data layer: SwiftData store and migration, inside the test target.
4. Health export service, through the `HealthKitWriting` seam.
5. `BandTransport` seam, `ScriptedBand`, and the `BandLink` tests (offer the seam upstream).
6. AppModel orchestration and background tests.
7. UI smoke tests.
8. **Later (C):** extract the package modules along the test folders and move the tests with them.

## Open decisions (defaults until Rob decides)

1. **How deep the BandLink seam goes.** Default *(Claude's pick; Rob undecided, revisit before phase 5)*:
   pull out the decision logic (fetch queue, acknowledge rule, timeout/retry) into small pure functions, and
   leave the CoreBluetooth glue and state restoration untested. BandLink floor 40%, raised once the seam settles.
   Alternative: a full `BandTransport` value-type rework (~75% coverage, large diff to an upstream file).
   Either way, the no-early-acknowledge data-safety test is required. Phase 5 doesn't start until Rob confirms.
2. **Whether CI blocks merges.** Default *(Claude's pick; Rob undecided, revisit after the first CI runs)*: start
   report-only, so nothing changes in how Rob works. Branch protection (outside merges via pull request, owner
   bypass for his own pushes) can be switched on later without touching the workflow file.

## Left to the builder

- Exact names and shapes of the fakes, builders and fixture loaders.
- How scripted BLE exchanges are encoded, as long as they are synthetic.
- Test naming and suite organization within each folder.
- Whether fixtures are copied or referenced from `ios/tests/`, as long as upstream files stay untouched.
- The specific simulator device for CI.
