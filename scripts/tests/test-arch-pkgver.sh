#!/bin/bash
# Checks scripts/archlinux/pkgver.sh: the order of linux-lqx versions (the expected results are pacman's vercmp),
# and the package release it picks for a build given what is published.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
fail=0
expect() { if [[ "$2" == "$3" ]]; then echo "ok   $1"; else echo "FAIL $1: want '$2', got '$3'" >&2; fail=1; fi; }

pkgver=$PWD/scripts/archlinux/pkgver.sh
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
# Usage: out <args...>.  Prints the output, or FAIL when the command fails
out() { "$pkgver" "$@" 2> "$tmp/err" || echo FAIL; }

while read -r a b want; do
    expect "cmp $a $b" "$want" "$(out cmp "$a" "$b")"
done <<'TABLE'
7.3.7.lqx1-1 7.3.7.lqx1-1 0
7.3.7.lqx1-1 7.3.7.lqx1-2 -1
7.3.7.lqx1-9 7.3.7.lqx1-10 -1
7.3.7.lqx9-1 7.3.7.lqx10-1 -1
7.3.7.lqx2-1 7.3.7.lqx11-1 -1
7.3.9.lqx1-1 7.3.10.lqx1-1 -1
7.3.10.lqx1-1 7.3.9.lqx12-12 1
7.3.99.lqx1-1 7.3.100.lqx1-1 -1
7.9.1.lqx1-1 7.10.1.lqx1-1 -1
7.10.1.lqx1-1 7.9.30.lqx5-9 1
9.9.9.lqx9-9 10.0.1.lqx1-1 -1
7.4.0.lqx1-1 7.3.15.lqx2-3 1
TABLE
for junk in 7.3.7.lqx1 7.3.7-1 1:7.3.7.lqx1-1 7.3.07.lqx1-1 7.3.7.lqx0-1 7.3.7.lqx1-0 7.3.7.lqx1-1.1 7.3.7.LQX1-1 \
            7.3.99999999999999999999.lqx1-1 '7.3.7.lqx1-1 ' ''; do
    expect "cmp refuses '$junk'" "FAIL" "$(out cmp "$junk" 7.3.7.lqx1-1)"
    expect "cmp refuses '$junk' second" "FAIL" "$(out cmp 7.3.7.lqx1-1 "$junk")"
done

# published versions (comma separated) | pkgver | asked | package release, or FAIL
while IFS='|' read -r published ver asked want; do
    expect "next-pkgrel $ver${asked:+ asked $asked} with ${published:-nothing} out" "$want" \
        "$(tr ',' '\n' <<< "$published" | out next-pkgrel "$ver" ${asked:+"$asked"})"
done <<'TABLE'
|7.3.7.lqx1||1
|7.3.7.lqx1|4|4
7.3.7.lqx1-1|7.3.8.lqx1||1
7.3.7.lqx1-1|7.3.7.lqx2||1
7.3.7.lqx1-1|7.3.7.lqx1||2
7.3.7.lqx1-3|7.3.7.lqx1||4
7.3.7.lqx1-9|7.3.8.lqx1||1
7.3.7.lqx1-1,7.3.7.lqx1-3|7.3.7.lqx1||4
7.3.7.lqx1-3,7.3.7.lqx1-1|7.3.7.lqx1||4
7.3.6.lqx1-5,7.3.7.lqx1-1|7.3.7.lqx1||2
7.3.7.lqx1-2|7.3.7.lqx1|2|FAIL
7.3.7.lqx1-2|7.3.7.lqx1|1|FAIL
7.3.7.lqx1-2|7.3.7.lqx1|3|3
7.3.7.lqx1-2|7.3.7.lqx1|9|9
7.3.7.lqx1-1|7.3.6.lqx1||FAIL
7.3.7.lqx1-1|7.3.6.lqx9|50|FAIL
7.3.7.lqx2-1|7.3.7.lqx1||FAIL
7.4.1.lqx1-1|7.3.20.lqx1||FAIL
7.10.1.lqx1-1|7.9.30.lqx5||FAIL
7.9.3.lqx1-1|7.10.1.lqx1||1
7.3.9.lqx1-1|7.3.10.lqx1||1
7.3.10.lqx9-1|7.3.10.lqx10||1
7.3.7.lqx1-1,garbage|7.3.8.lqx1||FAIL
7.3.7.lqx1-1|7.3.8.lqx1|0|FAIL
7.3.7.lqx1-1|7.3.8.lqx1|1a|FAIL
7.3.7.lqx1-1|7.3.08.lqx1||FAIL
7.3.7.lqx1-1|7.3.8.lqx1-1||FAIL
TABLE

expect "srcinfo reads the version" "7.3.7.lqx1-1" "$(out srcinfo < scripts/tests/fixtures/arch-7.3-9/SRCINFO)"
expect "srcinfo refuses an epoch" "FAIL" "$({ cat scripts/tests/fixtures/arch-7.3-9/SRCINFO; printf '\tepoch = 1\n'; } | out srcinfo)"
expect "srcinfo refuses an error page" "FAIL" "$(echo '<html>503</html>' | out srcinfo)"
expect "srcinfo refuses nothing" "FAIL" "$(out srcinfo < /dev/null)"

# A repository database lists one directory per package
db() {
    rm -rf "$tmp/stage" && mkdir -p "$tmp/stage" "$tmp/repo"
    local name
    for name in "$@"; do mkdir "$tmp/stage/$name" && touch "$tmp/stage/$name/desc"; done
    tar -cf "$tmp/repo/liquorix.db" -C "$tmp/stage" "$@"
}
db linux-lqx-7.3.8.lqx2-3 linux-lqx-headers-7.3.8.lqx2-3 linux-lqx-docs-7.3.8.lqx2-3 linux-lqx-test-7.3.8.lqx2-41
expect "repo-db reads linux-lqx alone" "7.3.8.lqx2-3" "$(out repo-db "$tmp/repo/liquorix.db")"
expect "repo-db without a database fails" "FAIL" "$(out repo-db "$tmp/repo/none.db")"
echo junk > "$tmp/junk.db"
expect "repo-db of a broken database fails" "FAIL" "$(out repo-db "$tmp/junk.db")"

cp scripts/tests/fixtures/arch-7.3-9/SRCINFO "$tmp/srcinfo"
expect "published lists the AUR and the repository" "7.3.7.lqx1-1 7.3.8.lqx2-3" \
    "$(AUR_SRCINFO_URL="file://$tmp/srcinfo" LIQUORIX_REPO="$tmp/repo" out published | paste -sd' ')"
expect "published without a repository" "7.3.7.lqx1-1" "$(AUR_SRCINFO_URL="file://$tmp/srcinfo" LIQUORIX_REPO='' out published)"
expect "published without the AUR fails" "FAIL" "$(AUR_SRCINFO_URL="file://$tmp/none" LIQUORIX_REPO="$tmp/repo" out published | tail -n1)"
db linux-lqx-7.3.8-3
expect "published with a foreign version in the repository fails" "FAIL" \
    "$(AUR_SRCINFO_URL="file://$tmp/srcinfo" LIQUORIX_REPO="$tmp/repo" out published | tail -n1)"

expect "not-older passes the newest" "" "$(printf '7.3.7.lqx1-1\n7.3.8.lqx1-1\n' | out not-older 7.3.8.lqx1-1)"
expect "not-older passes a newer one" "" "$(printf '7.3.8.lqx1-1\n' | out not-older 7.3.8.lqx1-2)"
expect "not-older refuses an older one" "FAIL" "$(printf '7.3.7.lqx1-1\n7.3.8.lqx1-1\n' | out not-older 7.3.7.lqx1-9)"
expect "not-older with nothing published" "" "$(out not-older 7.3.8.lqx1-1 < /dev/null)"

exit "$fail"
