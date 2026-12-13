#!/bin/bash
# Checks the upstream programs the Swift ports were copied from against a committed SHA-256 manifest:
#   ios/FreebandTests/Support/upstream-sources.sha256   (shasum -a 256 format, paths from the repo root)
# It lists every main.swift a port copies, the Swift sources the generated fixtures are compiled from, and
# the two Python oracles (check_vectors.py, activity_ref.py) the committed fixtures come from.
#
#   scripts/check-upstream-sources.sh           exit 1, naming each changed or missing file
#   scripts/check-upstream-sources.sh --update  rewrite the manifest from the files as they are now
#
# After an upstream merge changes one of them: re-port the change into ios/FreebandTests/, regenerate the
# counts / oracles (docs/TESTING.md), then run --update and commit the manifest with the port.
# UPSTREAM_MANIFEST=<file> checks against another manifest (for trying the check).
# The manifest file names are the only input; a file not listed here is not watched.
set -euo pipefail
cd "$(dirname "$0")/.."
MANIFEST=${UPSTREAM_MANIFEST:-ios/FreebandTests/Support/upstream-sources.sha256}

WATCHED="
ios/tests/protocol/main.swift
ios/tests/protocol/check_vectors.py
ios/tests/activity/swift/main.swift
ios/tests/activity/activity_ref.py
ios/tests/ingest/main.swift
ios/tests/ingest/store/main.swift
ios/tests/analytics/main.swift
ios/tests/keystore/main.swift
ios/tests/health-export/main.swift
ios/tests/health-export/store/main.swift
ios/tests/health-export/migration/main.swift
ios/tests/health-export/migration/Models-v0.5.2.swift
ios/tests/health-export/migration/Models-v0.5.3.swift
ios/tests/background-refresh/main.swift
"

if [ "${1:-}" = "--update" ]; then
    # shellcheck disable=SC2086
    shasum -a 256 $WATCHED > "$MANIFEST"
    echo "wrote $MANIFEST"
    exit 0
fi

changed=0
while read -r want path; do
    [ -n "$path" ] || continue
    if [ ! -f "$path" ]; then
        echo "MISSING $path (listed in $MANIFEST)" >&2
        changed=1
        continue
    fi
    got=$(shasum -a 256 "$path" | awk '{ print $1 }')
    if [ "$got" = "$want" ]; then
        echo "unchanged $path"
    else
        echo "CHANGED $path" >&2
        changed=1
    fi
done < "$MANIFEST"

if [ "$changed" -ne 0 ]; then
    echo "  An upstream source its port or oracle was copied from has changed. Re-port the change into" >&2
    echo "  ios/FreebandTests/, regenerate the counts and oracles (see docs/TESTING.md), then run:" >&2
    echo "    bash scripts/check-upstream-sources.sh --update" >&2
    exit 1
fi
