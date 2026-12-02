#!/bin/bash
# Checks scripts/archlinux/check-tag-archive.sh: an archive is accepted only when it holds the release of the tree.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
fail=0
expect() { if [[ "$2" == "$3" ]]; then echo "ok   $1"; else echo "FAIL $1: want '$2', got '$3'" >&2; fail=1; fi; }

check=$PWD/scripts/archlinux/check-tag-archive.sh
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# Usage: tree NAME KERNEL PKGREV SUBLEVEL LQX [PATCH-SUBLEVEL] [PATCH-LQX].  A linux-liquorix tree in $tmp/NAME
tree() {
    local d=$tmp/$1/debian k=$2 r=$3 z=$4 n=$5 pz=${6:-$4} pn=${7:-$5}
    mkdir -p "$d/config" "$d/patches/zen"
    echo "linux-liquorix ($k-$r) unstable; urgency=medium" > "$d/changelog"
    printf '[abi]\nabiname: %s-%s\n' "$z" "$n" > "$d/config/defines"
    printf '# zen patches\nzen/v%s.%s-lqx%s.patch\n' "$k" "$z" "$n" > "$d/patches/series"
    {
        # Another file's hunk must not be taken for the Makefile's
        printf 'diff --git a/Documentation/x b/Documentation/x\n@@ -1 +1 @@\n-a\n+SUBLEVEL = 99\n+EXTRAVERSION = -zen9\n'
        printf 'diff --git a/Makefile b/Makefile\n@@ -1,9 +1,9 @@\n VERSION = 7\n-EXTRAVERSION =\n'
        [[ "$pz" == 0 ]] || printf -- '-SUBLEVEL = 0\n+SUBLEVEL = %s\n' "$pz"
        printf '+EXTRAVERSION = -lqx%s\n' "$pn"
        printf 'diff --git a/kernel/x.c b/kernel/x.c\n@@ -1 +1 @@\n-a\n+SUBLEVEL = 98\n'
    } > "$d/patches/zen/v$k.$z-lqx$n.patch"
}
# Usage: archive NAME.  $tmp/NAME as GitHub packs a tag, in $tmp/NAME.tar.gz
archive() {
    rm -rf "$tmp/pack" && mkdir -p "$tmp/pack/liquorix-package-tag"
    cp -r "$tmp/$1" "$tmp/pack/liquorix-package-tag/linux-liquorix"
    tar -czf "$tmp/$1.tar.gz" -C "$tmp/pack" liquorix-package-tag
}
# Usage: result TREE ARCHIVE.  Prints accept or refuse, the output goes to $tmp/log
result() { "$check" -C "$tmp/$1" "$tmp/$2.tar.gz" > "$tmp/log" 2>&1 && echo accept || echo refuse; }

tree release 7.3 10 8 1; archive release
expect "the tag of the tree" "accept" "$(result release release)"
expect "it names the release" "1" "$(grep -c 'is 7.3.8-lqx1' "$tmp/log")"

# Two of a release's three commits: the patch and abiname are 7.3.8, the changelog still names the last tag
tree last 7.3 9 7 1; archive last
tree midway 7.3 9 8 1
expect "a tree in the middle of a release" "refuse" "$(result midway last)"
expect "the error shows both versions" "2" "$(grep -c 'version_upstream=7.3.[78]' "$tmp/log")"

tree moved 7.3 10 8 2; archive moved
expect "a tag moved to another liquorix revision" "refuse" "$(result release moved)"
tree series 7.4 10 8 1; archive series
expect "the tag of another series" "refuse" "$(result release series)"
tree sublevel 7.3 10 8 1 7; archive sublevel
expect "a patch that sets another SUBLEVEL" "refuse" "$(result release sublevel)"
tree lqx 7.3 10 8 1 8 2; archive lqx
expect "a patch that sets another lqx" "refuse" "$(result release lqx)"
tree other 7.3 10 8 1; sed -i 's/v7.3.8-lqx1/v7.3.7-lqx1/' "$tmp/other/debian/patches/series"; archive other
expect "a series that lists another patch" "refuse" "$(result release other)"
tree nopatch 7.3 10 8 1; rm "$tmp/nopatch/debian/patches/zen/"*; archive nopatch
expect "no patch file" "refuse" "$(result release nopatch)"
tree empty 7.3 10 8 1; : > "$tmp/empty/debian/patches/zen/v7.3.8-lqx1.patch"; archive empty
expect "an empty patch file" "refuse" "$(result release empty)"

tree zero 7.4 1 0 1; archive zero
expect "a .0 release, SUBLEVEL untouched" "accept" "$(result zero zero)"
tree zerobad 7.4 1 0 1 3; archive zerobad
expect "a .0 release whose patch sets SUBLEVEL" "refuse" "$(result zero zerobad)"

echo '<html>Not Found</html>' > "$tmp/page.tar.gz"
expect "an error page" "refuse" "$(result release page)"
head -c 200 "$tmp/release.tar.gz" > "$tmp/cut.tar.gz"
expect "a truncated archive" "refuse" "$(result release cut)"
expect "no archive" "refuse" "$(result release missing)"

exit "$fail"
