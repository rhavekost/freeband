#!/bin/sh
# Installs scripts/hooks/pre-commit as .git/hooks/pre-commit (a symlink). `make hooks` runs it.
#
# It does not set core.hooksPath: a global one (a chain of hooks shared by every repository) would be
# cut off by a local one, and the chain already runs this repository's own .git/hooks/pre-commit.
#
# The hooks directory comes from `git rev-parse --git-common-dir`: in a linked git worktree that is the main
# repository's .git, which is where git looks for hooks (the worktree's own .git/worktrees/<name> has none).
# The link's target is absolute (from this working tree's root), so it resolves from there.
#
# Idempotent: nothing to do when the link already resolves to the script. An older relative link to
# the script is replaced. Refuses (exit 1) to replace anything else.
set -eu

top=$(git rev-parse --show-toplevel)
hooks="$(cd "$(git rev-parse --git-common-dir)" && pwd -P)/hooks"
link="$hooks/pre-commit"
script="$top/scripts/hooks/pre-commit"

# The directory a path resolves to, so two spellings of the same script compare equal.
resolve() { (cd "$(dirname "$1")" 2>/dev/null && printf '%s/%s\n' "$(pwd -P)" "$(basename "$1")"); }

if [ -L "$link" ]; then
    target=$(readlink "$link")
    case "$target" in /*) path=$target ;; *) path="$hooks/$target" ;; esac
    if [ "$(resolve "$path" || true)" = "$(resolve "$script")" ]; then
        if [ "$target" = "$script" ]; then
            echo "hooks: $link already points to $script"
            exit 0
        fi
        # Ours, spelled another way (the first version made a relative link): replace it.
        rm "$link"
    fi
fi
if [ -e "$link" ] || [ -L "$link" ]; then
    echo "hooks: $link exists and is not the link to $script; not replacing it." >&2
    echo "hooks: move it aside (or merge it into scripts/hooks/pre-commit), then run make hooks again." >&2
    exit 1
fi

mkdir -p "$hooks"
ln -s "$script" "$link"
echo "hooks: $link -> $script"
