#!/bin/bash
# Generates the old-schema SwiftData stores used by ios/FreebandTests/Migration/MigrationTests.swift:
#
#   ios/FreebandTests/Fixtures/migration/store-v0.5.2.sqlite   the v0.5.2 schema (ten models)
#   ios/FreebandTests/Fixtures/migration/store-v0.5.3.sqlite   the v0.5.3 schema (the same plus Workout)
#   ios/FreebandTests/Fixtures/migration/expected-counts.json  rows per model, per version
#
# Run it by hand when a fixture must change, and commit the three files; `make test` only reads them.
# They are generated and committed (not built on the fly) because an old schema cannot be compiled next
# to the current models in one module, and an iOS test cannot run a compiler.
#
# The rows are synthetic (scripts/migration-fixtures/Seed.swift: made-up band address, values from the
# synthetic activity fixtures). The counts are read from each finished store with sqlite3, one
# SELECT COUNT(*) per SwiftData table (Z<MODEL>), so they do not depend on the Swift test code.
#
# The old schemas are ios/tests/health-export/migration/Models-v0.5.2.swift and Models-v0.5.3.swift;
# the compile steps are the ones in that directory's test.sh (upstream's three-step migration check,
# which `make harness` still runs). Upstream's files are only read here.
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT=$PWD
F=$ROOT/ios/Freeband
OLDMODELS=$ROOT/ios/tests/health-export/migration
OUT=${MIGRATION_FIXTURES_OUT:-$ROOT/ios/FreebandTests/Fixtures/migration}   # override: try the script without touching the fixtures
mkdir -p "$OUT"

tmp=$(mktemp -d "${TMPDIR:-/tmp}/freeband-migration-fixtures.XXXXXX")
trap 'rm -rf "$tmp"' EXIT

# Every model of the v0.5.2 schema; v0.5.3 adds Workout.
MODELS_V052="Band Sample Webhook ActivityBlob MinuteDay DaySummary SleepRecord SleepRR ManualReading DailyScore"
MODELS_V053="$MODELS_V052 Workout"

# build <flag> <old models file> <output store>
build() {
    local flag=$1 models=$2 store=$3
    local common=("$ROOT/ios/tests/ingest/store/stub.swift" "$F/Band/ActivityFiles.swift")
    swiftc -parse-as-library -D "$flag" -module-cache-path "$tmp/cache" "${common[@]}" "$F"/Analytics/*.swift \
        "$models" "$F/Data/HealthModels.swift" "$F/Data/IngestMapper.swift" "$F/Data/Calibration.swift" \
        "$ROOT/scripts/migration-fixtures/Seed.swift" -o "$tmp/seed-$flag"
    rm -f "$store" "$store-wal" "$store-shm"
    FREEBAND_MIGRATION_STORE=$store FREEBAND_FIXTURES=$ROOT/ios/tests/activity/fixtures "$tmp/seed-$flag"
    # One file per store: fold the write-ahead log in and drop it.
    sqlite3 "$store" "PRAGMA wal_checkpoint(TRUNCATE)" >/dev/null
    rm -f "$store-wal" "$store-shm"
}

# counts <store> <models...>: one JSON object, model name -> row count
counts() {
    local store=$1; shift
    local first=1 model table n
    printf '{'
    for model in "$@"; do
        table=Z$(echo "$model" | tr '[:lower:]' '[:upper:]')
        n=$(sqlite3 "$store" "SELECT COUNT(*) FROM $table")
        # An empty table means the seed no longer writes that model (or the table name changed): the
        # migration test would then compare nothing for it. Refuse to write such counts.
        if [ "$n" -eq 0 ]; then
            echo "make-migration-fixtures: $model has 0 rows in $store ($table); the seed must write every model." >&2
            exit 1
        fi
        [ "$first" -eq 1 ] || printf ', '
        printf '"%s": %s' "$model" "$n"
        first=0
    done
    printf '}'
}

build OLD "$OLDMODELS/Models-v0.5.2.swift" "$OUT/store-v0.5.2.sqlite"
build UPSTREAM "$OLDMODELS/Models-v0.5.3.swift" "$OUT/store-v0.5.3.sqlite"

{
    printf '{\n  "v0.5.2": '
    # shellcheck disable=SC2086
    counts "$OUT/store-v0.5.2.sqlite" $MODELS_V052
    printf ',\n  "v0.5.3": '
    # shellcheck disable=SC2086
    counts "$OUT/store-v0.5.3.sqlite" $MODELS_V053
    printf '\n}\n'
} > "$OUT/expected-counts.json"

# Reading the stores above made sqlite3 create -wal and -shm files again, and SwiftData left empty
# external-storage folders (every synthetic blob is small enough to stay inside the database file).
# None of them belongs in the fixtures: each store must be one file.
for store in "$OUT/store-v0.5.2.sqlite" "$OUT/store-v0.5.3.sqlite"; do
    rm -f "$store-wal" "$store-shm"
    rmdir "$OUT/.$(basename "$store" .sqlite)_SUPPORT/_EXTERNAL_DATA" "$OUT/.$(basename "$store" .sqlite)_SUPPORT"
done

echo "wrote $OUT/store-v0.5.2.sqlite, store-v0.5.3.sqlite and expected-counts.json"
