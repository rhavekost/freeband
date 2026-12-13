#!/bin/bash
# Runs the ten upstream test programs (the standalone harnesses under ios/tests/).
#
#   scripts/run-harnesses.sh           run all, print "PASS <name>" / "FAIL <name>", exit 1 on any failure
#   scripts/run-harnesses.sh --counts  same, but PASS/FAIL lines go to stderr and stdout carries only
#                                      "count <name> <n>" lines, so it can be redirected into a file
#   scripts/run-harnesses.sh --check-parity
#                                      run all (PASS/FAIL as usual), then compare the counts of the six
#                                      exact-parity programs (protocol, activity, ingest, store, analytics,
#                                      keystore) with ios/FreebandTests/Support/harness-counts.txt, from the
#                                      same run; exit 1 and say what to do when one differs. The other four
#                                      counts are group counts the Swift ports do not match one for one.
#
# Environment: HARNESS_LOGS=<dir> keeps each program's output as <dir>/<name>.out (default: discarded).
#              HARNESS_COUNTS_FILE=<file> makes --check-parity compare against another counts file.
#
# Pass/fail comes from exit status only (pipefail covers the protocol pipeline and the tee in
# activity). Each program fails with a non-zero status (explicit exit(1), sys.exit(1) or a
# trapping precondition); output is never grepped to decide success.
#
# Counting rule per program (--counts). The count is parsed from the program's own output:
#   protocol           number of lines starting with "OK" in check_vectors.py's output (85)
#   activity           N from the Swift program's final "N/N cases passed" line (169); the python
#                      --selftest (55) must also pass but is not part of the count
#   ingest             "N passed, M failed" line: N
#   store              "N passed, M failed" line: N
#   analytics          "N passed, M failed" line: N
#   keystore           number of lines starting with "OK" (one per check)
#   health-export      number of lines ending in "checks passed" (one per check group)
#   health-export-store  the program prints only "Health export store checks passed": recorded as 1
#   migration          number of lines ending in "migration passed" (one per store flavour run)
#   background-refresh the program prints nothing on success (it uses precondition()): recorded as 1
set -euo pipefail
# NOTE: each h_* function runs inside `if`, where bash ignores set -e. Every command that is not
# the last of a function therefore ends in "|| return 1"; the last one supplies the return status.

cd "$(dirname "$0")/.."
ROOT=$PWD
WANT_COUNTS=0
CHECK_PARITY=0
COUNTS_FILE=${HARNESS_COUNTS_FILE:-$ROOT/ios/FreebandTests/Support/harness-counts.txt}
PARITY_NAMES="protocol activity ingest store analytics keystore"
case "${1:-}" in
    --counts) WANT_COUNTS=1 ;;
    --check-parity) CHECK_PARITY=1 ;;
esac

T=$(mktemp -d "${TMPDIR:-/tmp}/freeband-harness.XXXXXX")
trap 'rm -rf "$T"' EXIT
F=$ROOT/ios/Freeband

h_protocol() {
    local d=$ROOT/ios/tests/protocol
    swiftc "$F/Band/MiProtocol.swift" "$F/Band/MiProtocolV1.swift" "$F/Band/MiBind.swift" "$d/main.swift" -o "$T/mitest" || return 1
    TZ=UTC "$T/mitest" | (cd "$d" && uv run -q --no-project --with cryptography python3 check_vectors.py)
}
h_activity() {
    local d=$ROOT/ios/tests/activity
    swiftc "$F/Band/ActivityFiles.swift" "$d/swift/main.swift" -o "$T/act" || return 1
    (cd "$d/swift" && "$T/act" | tee "$T/activity-swift.out") || return 1
    (cd "$d" && python3 activity_ref.py --selftest)
}
h_ingest() {
    local d=$ROOT/ios/tests/ingest
    swiftc "$F/Band/ActivityFiles.swift" "$F"/Analytics/*.swift "$F/Data/IngestMapper.swift" "$F/Data/Calibration.swift" "$d/main.swift" -o "$T/ingest" || return 1
    (cd "$d" && "$T/ingest")
}
h_store() {
    local d=$ROOT/ios/tests/ingest/store
    swiftc -D DEBUG "$d/stub.swift" "$F/Band/ActivityFiles.swift" "$F"/Analytics/*.swift "$F"/Data/*.swift \
        "$F/App/DemoData.swift" "$F/Integrations/HealthExportPlan.swift" "$d/main.swift" -o "$T/store" || return 1
    (cd "$d" && "$T/store")
}
h_analytics() {
    local d=$ROOT/ios/tests/analytics
    swiftc "$F"/Analytics/*.swift "$d/main.swift" -o "$T/an" || return 1
    (cd "$d" && "$T/an")
}
h_keystore() {
    local d=$ROOT/ios/tests/keystore
    swiftc "$F/Band/KeyStore.swift" "$d/main.swift" -o "$T/kstest" || return 1
    (cd "$d" && "$T/kstest")
}
h_health_export() {
    local d=$ROOT/ios/tests/health-export
    swiftc "$F"/Analytics/*.swift "$F/Integrations/HealthExportPlan.swift" "$F/Integrations/HealthExportMapping.swift" "$d/main.swift" -o "$T/health-export" || return 1
    (cd "$d" && "$T/health-export")
}
h_health_export_store() {
    swiftc -parse-as-library -D DEBUG "$ROOT/ios/tests/ingest/store/stub.swift" "$F/Band/ActivityFiles.swift" \
        "$F"/Analytics/*.swift "$F"/Data/*.swift "$F/App/DemoData.swift" \
        "$F/Integrations/HealthExportPlan.swift" "$F/Integrations/HealthExportMapping.swift" \
        "$F/Integrations/HealthKitWriter.swift" "$F/Integrations/HealthExportService.swift" \
        "$ROOT/ios/tests/health-export/store/main.swift" -o "$T/health-export-store" || return 1
    "$T/health-export-store"
}
h_migration() {
    sh "$ROOT/ios/tests/health-export/migration/test.sh"
}
h_background_refresh() {
    local d=$ROOT/ios/tests/background-refresh
    swiftc "$F/App/BackgroundRefreshPolicy.swift" "$d/main.swift" -o "$T/bgrefresh" || return 1
    "$T/bgrefresh"
}

NAMES="protocol activity ingest store analytics keystore health-export health-export-store migration background-refresh"
failed=0
STATUS_FD=1
[ "$WANT_COUNTS" -eq 1 ] && STATUS_FD=2
for name in $NAMES; do
    out=$T/$name.out
    fn=h_${name//-/_}
    if "$fn" >"$out" 2>&1; then
        echo "PASS $name" >&$STATUS_FD
    else
        echo "FAIL $name" >&$STATUS_FD
        failed=1
        sed 's/^/    | /' "$out" | tail -n 40 >&$STATUS_FD
    fi
done
[ -n "${HARNESS_LOGS:-}" ] && { mkdir -p "$HARNESS_LOGS"; cp "$T"/*.out "$HARNESS_LOGS"/ 2>/dev/null || true; }

if [ "$failed" -ne 0 ]; then
    exit 1
fi

print_counts() {
    n_ok() { grep -c '^OK' "$1" || true; }
    n_passed() { sed -n 's/.*[^0-9]\([0-9][0-9]*\) passed, [0-9][0-9]* failed.*/\1/p;s/^\([0-9][0-9]*\) passed, [0-9][0-9]* failed.*/\1/p' "$1" | tail -n 1; }
    n_cases() { sed -n 's#^\([0-9][0-9]*\)/[0-9][0-9]* cases passed.*#\1#p' "$1" | tail -n 1; }
    echo "count protocol $(n_ok "$T/protocol.out")"
    echo "count activity $(n_cases "$T/activity-swift.out")"
    echo "count ingest $(n_passed "$T/ingest.out")"
    echo "count store $(n_passed "$T/store.out")"
    echo "count analytics $(n_passed "$T/analytics.out")"
    echo "count keystore $(n_ok "$T/keystore.out")"
    echo "count health-export $(grep -c 'checks passed$' "$T/health-export.out" || true)"
    echo "count health-export-store 1"
    echo "count migration $(grep -c 'migration passed$' "$T/migration.out" || true)"
    echo "count background-refresh 1"
}

if [ "$WANT_COUNTS" -eq 1 ]; then
    print_counts
fi

if [ "$CHECK_PARITY" -eq 1 ]; then
    print_counts > "$T/counts.now"
    drift=0
    count_of() { awk -v n="$2" '$1 == "count" && $2 == n { print $3 }' "$1"; }
    for name in $PARITY_NAMES; do
        want=$(count_of "$COUNTS_FILE" "$name")
        got=$(count_of "$T/counts.now" "$name")
        if [ "$want" = "$got" ] && [ -n "$got" ]; then
            echo "parity ok $name ($got)"
        else
            echo "DRIFT $name: the upstream program now reports ${got:-nothing}; the committed count is ${want:-missing}" >&2
            drift=1
        fi
    done
    if [ "$drift" -ne 0 ]; then
        echo "  The upstream program (ios/tests/) changed, so its Swift port may be stale. Re-port the change into" >&2
        echo "  ios/FreebandTests/, then record the counts again:" >&2
        echo "    bash scripts/run-harnesses.sh --counts > ios/FreebandTests/Support/harness-counts.txt" >&2
        echo "  and update the source manifest: bash scripts/check-upstream-sources.sh --update" >&2
        exit 1
    fi
fi
