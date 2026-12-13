#!/bin/sh
# Checks scripts/hooks/pre-commit in a throwaway repository (never touches this repo's index):
#   1. a staged ios/FreebandTests/LocalRecordings/dummy.bin must make the hook exit 1
#   2. a staged ios/FreebandTests/LocalRecordings/README.md alone must let it exit 0
# Exits non-zero if either case misbehaves. Run by `make harness`.
set -u

here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT INT TERM

cd "$tmp" || exit 1
git init -q . || exit 1
git config user.email test@example.invalid
git config user.name test
cp "$here/pre-commit" ./pre-commit
chmod +x ./pre-commit
mkdir -p ios/FreebandTests/LocalRecordings
failed=0

# Case 1: a recording is staged -> blocked.
printf 'x' > ios/FreebandTests/LocalRecordings/dummy.bin
git add -f ios/FreebandTests/LocalRecordings/dummy.bin
./pre-commit >/dev/null 2>&1
status=$?
if [ "$status" -eq 1 ]; then
    echo "hook blocked LocalRecordings/dummy.bin"
else
    echo "FAIL: hook exited $status for a staged recording (expected 1)" >&2
    failed=1
fi
git rm -q --cached ios/FreebandTests/LocalRecordings/dummy.bin

# Case 2: only the README is staged -> allowed.
printf '# notes\n' > ios/FreebandTests/LocalRecordings/README.md
git add -f ios/FreebandTests/LocalRecordings/README.md
./pre-commit >/dev/null 2>&1
status=$?
if [ "$status" -eq 0 ]; then
    echo "hook allowed LocalRecordings/README.md"
else
    echo "FAIL: hook exited $status for a staged README.md (expected 0)" >&2
    failed=1
fi

exit "$failed"
