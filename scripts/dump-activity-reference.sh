#!/bin/bash
# Writes ios/FreebandTests/Fixtures/activity/reference-dump.json: the Python reference's complete output
# (`activity_ref.py --dump`) for the shared activity fixtures. The unit-test harness (ActivityHarness)
# compares Swift's parse of every fixture file against it. The iOS test host cannot start python3, so
# the oracle is run here and its output committed; Swift's output is never copied into it.
# Rerun after changing ios/tests/activity/fixtures or activity_ref.py (the unit test fails if they differ).
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p ios/FreebandTests/Fixtures/activity
python3 -I ios/tests/activity/activity_ref.py --dump ios/tests/activity/fixtures > ios/FreebandTests/Fixtures/activity/reference-dump.json
