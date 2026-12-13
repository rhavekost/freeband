#!/bin/sh
# Checks scripts/hooks/pre-commit in a throwaway repository (never touches this repo's index):
#   blocked (exit 1): a staged recording, a nested one, README.md.bak, a rename into the folder
#   allowed (exit 0): README.md alone
#   fail closed (exit 1): the hook cannot list the staged files (run outside a repository)
# Exits non-zero if any case misbehaves. Run by `make harness`.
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
folder=ios/FreebandTests/LocalRecordings
mkdir -p "$folder/sub" other
failed=0

# expect <status> <label> <message on success>: runs the hook on what is staged now.
expect() {
    ./pre-commit >/dev/null 2>&1
    status=$?
    if [ "$status" -eq "$1" ]; then
        echo "$3"
    else
        echo "FAIL: $2: hook exited $status (expected $1)" >&2
        failed=1
    fi
}

# unstage: empties the index again.
unstage() { git read-tree --empty; }

printf 'x' > "$folder/dummy.bin"
git add -f "$folder/dummy.bin"
expect 1 "staged recording" "hook blocked LocalRecordings/dummy.bin"
unstage

printf 'x' > "$folder/sub/x.bin"
git add -f "$folder/sub/x.bin"
expect 1 "nested recording" "hook blocked LocalRecordings/sub/x.bin"
unstage

printf 'x' > "$folder/README.md.bak"
git add -f "$folder/README.md.bak"
expect 1 "README.md.bak" "hook blocked LocalRecordings/README.md.bak"
unstage

# A rename into the folder: the file is committed elsewhere first, then moved in.
printf 'x' > other/moved.bin
git add other/moved.bin
git commit -q -m seed
git mv other/moved.bin "$folder/moved.bin"
expect 1 "rename into the folder" "hook blocked a rename into LocalRecordings/moved.bin"
unstage

printf '# notes\n' > "$folder/README.md"
git add -f "$folder/README.md"
expect 0 "README.md alone" "hook allowed LocalRecordings/README.md"
unstage

# Fail closed: outside a repository `git diff --cached` errors, and the hook must refuse.
mkdir "$tmp/not-a-repo"
( cd "$tmp/not-a-repo" && GIT_CEILING_DIRECTORIES="$tmp" "$tmp/pre-commit" >/dev/null 2>&1 )
status=$?
if [ "$status" -eq 1 ]; then
    echo "hook refused when git could not list the staged files"
else
    echo "FAIL: fail closed: hook exited $status (expected 1)" >&2
    failed=1
fi

exit "$failed"
