#!/bin/bash
# Checks scripts/archlinux/push-aur.sh against a local bare repository standing in for the AUR.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
fail=0
expect() { if [[ "$2" == "$3" ]]; then echo "ok   $1"; else echo "FAIL $1: want '$2', got '$3'" >&2; fail=1; fi; }

script=$PWD/scripts/archlinux/push-aur.sh
fixture=$PWD/scripts/tests/fixtures/arch-7.3-9
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export AUR_REMOTE="$tmp/aur.git"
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

# The AUR has the 7.3.6.lqx1-1 release, as the hand process left it
git init -q --bare -b master "$tmp/aur.git"
input "$tmp/seed" 7.3.6.lqx1 1
git -C "$tmp/seed" init -q -b master
git -C "$tmp/seed" add -A
git -C "$tmp/seed" -c user.name=test -c user.email=test@localhost commit -qm 7.3.6.lqx1-1
git -C "$tmp/seed" push -q "$tmp/aur.git" master
seed=$(head_of aur)

input "$tmp/new" 7.3.7.lqx1 1
expect "a dry run succeeds" "0" "$(push "$tmp/new" DRY_RUN=true)"
expect "a dry run says what it would push" "1" "$(grep -c 'would push .* (7.3.7.lqx1-1)' "$tmp/log")"
expect "a dry run pushes nothing" "$seed" "$(head_of aur)"

expect "a new version is pushed" "0" "$(push "$tmp/new")"
expect "the AUR gets one commit" "2" "$(commits aur)"
expect "its subject is the version" "7.3.7.lqx1-1" "$(subject aur)"
expect "its author is the maintainer" "Steven Barrett <steven@liquorix.net>" \
    "$(git -C "$tmp/aur.git" log -1 --format='%an <%ae>' master)"
expect "the commit has the four files" ".SRCINFO .gitignore PKGBUILD linux-lqx.install" \
    "$(git -C "$tmp/aur.git" ls-tree --name-only master | paste -sd' ')"
expect "the .gitignore is the template's" "$(cat scripts/archlinux/pkg/gitignore)" \
    "$(git -C "$tmp/aur.git" show master:.gitignore)"
expect "the PKGBUILD is the input" "$(cat "$tmp/new/PKGBUILD")" "$(git -C "$tmp/aur.git" show master:PKGBUILD)"
released=$(head_of aur)

expect "the same input again succeeds" "0" "$(push "$tmp/new")"
expect "it says the version is there" "1" "$(grep -c 'already on the AUR' "$tmp/log")"
expect "it commits nothing" "$released" "$(head_of aur)"

input "$tmp/old" 7.3.6.lqx1 1
expect "an older version fails" "1" "$(push "$tmp/old")"
expect "the error names both versions" "1" "$(grep -c 'The AUR has 7.3.7.lqx1-1, refusing to go back to 7.3.6.lqx1-1' "$tmp/log")"
expect "the older version leaves the AUR alone" "$released" "$(head_of aur)"
input "$tmp/older-pkgrel" 7.3.7.lqx1 0
expect "an older pkgrel fails" "1" "$(push "$tmp/older-pkgrel")"

input "$tmp/bad" 7.3.8.lqx1 1
sed -i 's/^pkgver=.*/pkgver=7.3.9.lqx1/' "$tmp/bad/PKGBUILD"
expect "a .SRCINFO from another PKGBUILD fails" "1" "$(push "$tmp/bad")"
rm "$tmp/bad/linux-lqx.install"
expect "a missing file fails" "1" "$(push "$tmp/bad")"
expect "no directory fails" "2" "$(push "")"

# Someone pushed to the AUR by hand since the last run
git clone -q "$tmp/aur.git" "$tmp/other"
echo '# by hand' >> "$tmp/other/.gitignore"
git -C "$tmp/other" -c user.name=test -c user.email=test@localhost commit -qam 'by hand'
git -C "$tmp/other" push -q origin master
byhand=$(head_of aur)
input "$tmp/next" 7.3.8.lqx1 1
expect "a release after a hand push succeeds" "0" "$(push "$tmp/next")"
expect "it goes on top of the hand push" "$byhand" "$(git -C "$tmp/aur.git" rev-parse master^)"
expect "its subject is the version" "7.3.8.lqx1-1" "$(subject aur)"

# The same version built from something else: a version is published once
head=$(head_of aur)
input "$tmp/changed" 7.3.8.lqx1 1
echo '# another build' >> "$tmp/changed/PKGBUILD"
expect "the published version with other content fails" "1" "$(push "$tmp/changed")"
expect "the error asks for a higher package release" "1" "$(grep -c 'build again with a higher package release' "$tmp/log")"
expect "it leaves the AUR alone" "$head" "$(head_of aur)"

# Compared as numbers: 10 comes after 9
input "$tmp/ten" 7.3.10.lqx1 1
expect "sublevel 10 after 8 is pushed" "0" "$(push "$tmp/ten")"
input "$tmp/nine" 7.3.9.lqx9 9
expect "sublevel 9 after 10 fails" "1" "$(push "$tmp/nine")"
input "$tmp/lqx10" 7.3.10.lqx10 1
expect "lqx10 after lqx1 is pushed" "0" "$(push "$tmp/lqx10")"
input "$tmp/lqx9" 7.3.10.lqx9 1
expect "lqx9 after lqx10 fails" "1" "$(push "$tmp/lqx9")"
input "$tmp/odd" 7.3.011.lqx1 1
expect "a version with a leading zero fails" "1" "$(push "$tmp/odd")"

# A rebuild of the same release with a new pkgrel
input "$tmp/rebuild" 7.3.10.lqx10 2
expect "a new pkgrel is pushed" "0" "$(push "$tmp/rebuild")"
expect "its subject is the new pkgrel" "7.3.10.lqx10-2" "$(subject aur)"

exit "$fail"
