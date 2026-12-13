#!/bin/sh
# Installs scripts/hooks/pre-commit as .git/hooks/pre-commit (a relative symlink). `make hooks` runs it.
#
# It does not set core.hooksPath: a global one (a chain of hooks shared by every repository) would be
# cut off by a local one, and the chain already runs this repository's own .git/hooks/pre-commit.
#
# Idempotent: nothing to do when the same link is there. Refuses (exit 1) to replace anything else.
set -eu

cd "$(git rev-parse --show-toplevel)"
hooks="$(git rev-parse --git-dir)/hooks"
link="$hooks/pre-commit"
target='../../scripts/hooks/pre-commit'

if [ -L "$link" ] && [ "$(readlink "$link")" = "$target" ]; then
    echo "hooks: $link already points to $target"
    exit 0
fi
if [ -e "$link" ] || [ -L "$link" ]; then
    echo "hooks: $link exists and is not the link to $target; not replacing it." >&2
    echo "hooks: move it aside (or merge it into scripts/hooks/pre-commit), then run make hooks again." >&2
    exit 1
fi

mkdir -p "$hooks"
ln -s "$target" "$link"
echo "hooks: $link -> $target"
