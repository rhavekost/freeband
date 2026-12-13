#!/bin/bash
# Fails when a committed fixture that Python generated no longer matches what its generator writes now:
#   ios/FreebandTests/Fixtures/protocol/expected-vectors.json   <- scripts/dump-protocol-vectors.py
#   ios/FreebandTests/Fixtures/activity/reference-dump.json     <- scripts/dump-activity-reference.sh
# Each generator runs into a temporary directory, so the committed files are never touched. Needs `uv`
# (for the `cryptography` package) and python3, as `make harness` does.
set -euo pipefail
cd "$(dirname "$0")/.."

T=$(mktemp -d "${TMPDIR:-/tmp}/freeband-fixtures.XXXXXX")
trap 'rm -rf "$T"' EXIT

stale=0
compare() {  # <committed file> <regenerated file> <command that regenerates the committed file>
    if cmp -s "$1" "$2"; then
        echo "fresh $1"
    else
        echo "STALE $1" >&2
        echo "  regenerate it with: $3" >&2
        stale=1
    fi
}

uv run -q --no-project --with cryptography python3 -I scripts/dump-protocol-vectors.py "$T/expected-vectors.json" > /dev/null
compare ios/FreebandTests/Fixtures/protocol/expected-vectors.json "$T/expected-vectors.json" \
    "uv run -q --no-project --with cryptography python3 -I scripts/dump-protocol-vectors.py"

bash scripts/dump-activity-reference.sh "$T/reference-dump.json"
compare ios/FreebandTests/Fixtures/activity/reference-dump.json "$T/reference-dump.json" \
    "bash scripts/dump-activity-reference.sh"

exit "$stale"
