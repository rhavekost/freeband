# Local recordings

Real files from your own band, for the opt-in suite in `ios/FreebandTests/Activity/LocalRecordingTests.swift`.

**Everything in this folder except this README is ignored by git and refused by the pre-commit hook.**
The files are health data. Never commit, share or paste them, and do not add them to the test bundle.

## What it does

`make test` and `make test-ui` set `FREEBAND_LOCAL_RECORDINGS` to this folder (in `ios/Unit.xctestplan`
and `ios/Full.xctestplan`). With nothing here but this README, `LocalRecordingTests` is skipped, which is
what happens in CI and on a fresh clone. With files here it runs two checks over each one:

- every file parses with the app's own parser (`ActivityParser.parse`) without an error (a short file, a
  CRC mismatch or a malformed body fails);
- every sleep file (the parser says so from the file's id) yields at least one deep, light or REM
  segment, its segments overlap by less than a minute (whole-minute rounding), and what Apple Health
  export makes of them (`HealthExportMapping`) neither overlaps nor drops a stage that begins during the
  night. Export would cope with a bigger overlap too, but a minute or more means two of the file's packets
  overlap, which nobody has measured yet: the test fails so that it gets looked at. Files whose session comes only from fell-asleep and woke-up
  events (no stages by design) are skipped; a sleep file the mapper turns into no night at all fails.

A failure names the file and the problem, never its contents.

## Getting files here

Raw activity files are the whole file the band sent: id, body and the closing CRC. Either way, put them
straight in this folder (no sub-folders).

- **From the phone, in the app:** Band › Freeband settings › Diagnostics › "Share raw files". Each file
  is named `<type>-<subtype>-<detail>-v<version>_<id>.bin`. AirDrop them to the Mac and move them here.
- **From the database:** `sh ios/tools/device-pull.sh out/<date>/db <device name>` (a development-signed
  copy, phone unlocked) pulls `default.store`. A stored file in `ZACTIVITYBLOB` is the same bytes; a small
  `ZDATA` that starts with a `0x01` marker byte has that byte in front of the file, which is not part of
  it. Save the rest as a `.bin` here, or use `python3 ios/tests/activity/activity_ref.py parse FILE.bin` to
  look at one first.

Mi Fitness takes a band's files whenever Freeband is not holding the connection, so offload Mi Fitness
before a sync you want to keep (`docs/ACTIVITY.md` section 2.6).

## Rules

- `README.md` is the only file that may be committed from this folder, and it is force-added
  (`git add -f`) because the folder is ignored.
- Install the guard once per clone with `make hooks`. It links `scripts/hooks/pre-commit` into
  `.git/hooks`, and refuses a commit that stages anything else under this folder.
- A bug a recording shows belongs in the repo as a synthetic test built from the measured values, not
  as the recording itself (`AGENTS.md`, "Ground rules").
