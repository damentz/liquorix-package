#!/bin/bash
# Checks scripts/archlinux/push-aur.sh against two local bare repositories standing in for the AUR and GitHub.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
fail=0
expect() { if [[ "$2" == "$3" ]]; then echo "ok   $1"; else echo "FAIL $1: want '$2', got '$3'" >&2; fail=1; fi; }

script=$PWD/scripts/archlinux/push-aur.sh
fixture=$PWD/scripts/tests/fixtures/arch-7.3-9
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export AUR_REMOTE="$tmp/aur.git" GITHUB_REMOTE="$tmp/github.git"
unset DRY_RUN

# Usage: input <dir> <pkgver> <pkgrel>.  The 7.3.7.lqx1-1 release with its version changed
input() {
    mkdir -p "$1"
    sed "s/^pkgver=.*/pkgver=$2/; s/^pkgrel=.*/pkgrel=$3/" "$fixture/PKGBUILD" > "$1/PKGBUILD"
    sed "s/^\tpkgver = .*/\tpkgver = $2/; s/^\tpkgrel = .*/\tpkgrel = $3/" "$fixture/SRCINFO" > "$1/.SRCINFO"
    cp scripts/archlinux/pkg/linux-lqx.install "$1/"
}
# Usage: push <dir> [env...].  Prints the exit status, the output goes to $tmp/log
push() { local dir=$1; shift; env "$@" "$script" "$dir" > "$tmp/log" 2>&1 && echo 0 || echo "$?"; }
head_of() { git -C "$tmp/$1.git" rev-parse master; }
subject() { git -C "$tmp/$1.git" log -1 --format=%s master; }
commits() { git -C "$tmp/$1.git" rev-list --count master; }

# Both remotes have the 7.3.6.lqx1-1 release, as the hand process left them
git init -q --bare -b master "$tmp/aur.git"
git init -q --bare -b master "$tmp/github.git"
input "$tmp/seed" 7.3.6.lqx1 1
git -C "$tmp/seed" init -q -b master
git -C "$tmp/seed" add -A
git -C "$tmp/seed" -c user.name=test -c user.email=test@localhost commit -qm 7.3.6.lqx1-1
git -C "$tmp/seed" push -q "$tmp/aur.git" master
git -C "$tmp/seed" push -q "$tmp/github.git" master
seed=$(head_of aur)

input "$tmp/new" 7.3.7.lqx1 1
expect "a dry run succeeds" "0" "$(push "$tmp/new" DRY_RUN=true)"
expect "a dry run says what it would push" "1" "$(grep -c 'would push .* (7.3.7.lqx1-1)' "$tmp/log")"
expect "a dry run pushes nothing to the AUR" "$seed" "$(head_of aur)"
expect "a dry run pushes nothing to GitHub" "$seed" "$(head_of github)"

expect "a new version is pushed" "0" "$(push "$tmp/new")"
expect "the AUR gets one commit" "2" "$(commits aur)"
expect "its subject is the version" "7.3.7.lqx1-1" "$(subject aur)"
expect "its author is the maintainer" "Steven Barrett <steven@liquorix.net>" \
    "$(git -C "$tmp/aur.git" log -1 --format='%an <%ae>' master)"
expect "GitHub gets the same commit" "$(head_of aur)" "$(head_of github)"
expect "the commit has the four files" ".SRCINFO .gitignore PKGBUILD linux-lqx.install" \
    "$(git -C "$tmp/aur.git" ls-tree --name-only master | paste -sd' ')"
expect "the .gitignore is the template's" "$(cat scripts/archlinux/pkg/gitignore)" \
    "$(git -C "$tmp/aur.git" show master:.gitignore)"
expect "the PKGBUILD is the input" "$(cat "$tmp/new/PKGBUILD")" "$(git -C "$tmp/aur.git" show master:PKGBUILD)"
released=$(head_of aur)

expect "the same input again succeeds" "0" "$(push "$tmp/new")"
expect "it says the version is there" "1" "$(grep -c 'already on the AUR' "$tmp/log")"
expect "it commits nothing" "$released" "$(head_of aur)"

# A restart after the AUR push went through but the GitHub push did not
git -C "$tmp/github.git" update-ref refs/heads/master "$seed"
expect "a rerun with GitHub behind succeeds" "0" "$(push "$tmp/new")"
expect "GitHub is fast-forwarded" "$released" "$(head_of github)"
expect "the AUR is left alone" "$released" "$(head_of aur)"

input "$tmp/old" 7.3.6.lqx1 1
expect "an older version fails" "1" "$(push "$tmp/old")"
expect "the error names both versions" "1" "$(grep -c 'The AUR has 7.3.7.lqx1-1, refusing to go back to 7.3.6.lqx1-1' "$tmp/log")"
expect "the older version leaves the AUR alone" "$released" "$(head_of aur)"
expect "the older version leaves GitHub alone" "$released" "$(head_of github)"
input "$tmp/older-pkgrel" 7.3.7.lqx1 0
expect "an older pkgrel fails" "1" "$(push "$tmp/older-pkgrel")"

input "$tmp/bad" 7.3.8.lqx1 1
sed -i 's/^pkgver=.*/pkgver=7.3.9.lqx1/' "$tmp/bad/PKGBUILD"
expect "a .SRCINFO from another PKGBUILD fails" "1" "$(push "$tmp/bad")"
rm "$tmp/bad/linux-lqx.install"
expect "a missing file fails" "1" "$(push "$tmp/bad")"
expect "no directory fails" "2" "$(push "")"

# Someone pushed to GitHub only
git clone -q "$tmp/github.git" "$tmp/other"
echo x >> "$tmp/other/PKGBUILD"
git -C "$tmp/other" -c user.name=test -c user.email=test@localhost commit -qam 'by hand'
git -C "$tmp/other" push -q origin master
diverged=$(head_of github)
input "$tmp/next" 7.3.8.lqx1 1
expect "a diverged GitHub fails" "1" "$(push "$tmp/next")"
expect "the error says they diverged" "1" "$(grep -c 'the two diverged' "$tmp/log")"
expect "a diverged GitHub keeps the AUR from moving" "$released" "$(head_of aur)"
expect "a diverged GitHub is not forced" "$diverged" "$(head_of github)"

# A rebuild of the same release with a new pkgrel
git -C "$tmp/github.git" update-ref refs/heads/master "$released"
input "$tmp/rebuild" 7.3.7.lqx1 2
expect "a new pkgrel is pushed" "0" "$(push "$tmp/rebuild")"
expect "its subject is the version" "7.3.7.lqx1-2" "$(subject aur)"
expect "and GitHub has it too" "$(head_of aur)" "$(head_of github)"

exit "$fail"
