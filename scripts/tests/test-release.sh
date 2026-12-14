#!/bin/bash
# Tests for scripts/release.sh against throwaway repos. Run: scripts/tests/test-release.sh
# No network, no GPG (--no-sign); git config is isolated from the user's.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
release="$(cd .. && pwd)/release.sh"
fail=0

expect() {
    local name="$1" want="$2" got="$3"
    if [[ "$want" == "$got" ]]; then
        echo "ok   $name"
    else
        echo "FAIL $name: want '$want', got '$got'" >&2
        fail=1
    fi
}

tmp="$(mktemp -d)"
trap '[[ -n "${KEEP_TMP:-}" ]] || rm -rf "$tmp"' EXIT

export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=Tester GIT_AUTHOR_EMAIL=tester@example.com
export GIT_COMMITTER_NAME=Tester GIT_COMMITTER_EMAIL=tester@example.com
export SOURCE_DATE_EPOCH=1796074062 TZ=UTC
unset ZEN_KERNEL_DIR VISUAL EDITOR
release_date="$(LC_ALL=C date -R -d "@$SOURCE_DATE_EPOCH")"

# Fake zen-kernel: v1.2, v1.2.3-lqx1, v1.2.3-lqx2, v1.2.4-lqx1.
zen="$tmp/zen"
git init -q -b master "$zen"
zcommit() {
    local file="$1" text="$2" subject="$3"
    echo "$text" >> "$zen/$file"
    git -C "$zen" add "$file"
    git -C "$zen" commit -q -m "$subject"
}
zcommit Makefile 'VERSION = 1' 'Linux 1.2'
printf 'line %s\n' {1..20} > "$zen/kernel.c"
git -C "$zen" add kernel.c && git -C "$zen" commit -q -m 'Linux 1.2 source'
git -C "$zen" tag -a v1.2 -m 'Linux 1.2'
zcommit kernel.c 'stable 1.2.3' 'Linux 1.2.3'
zcommit sched.c 'zen one' 'zen: thing one'
git -C "$zen" tag -a v1.2.3-lqx1 -m 'Cut v1.2.3-lqx1'
zcommit sched.c 'sched two' 'sched: thing two'
git -C "$zen" tag -a v1.2.3-lqx2 -m 'Cut v1.2.3-lqx2'
zcommit kernel.c 'stable 1.2.4' 'Linux 1.2.4'
git -C "$zen" tag -a v1.2.4-lqx1 -m 'Cut v1.2.4-lqx1'

old_entry="linux-liquorix (1.2-1) unstable; urgency=medium

  * merge v1.2.2
  * update version to 1.2.2-1

 -- Steven Barrett <steven@liquorix.net>  Mon, 30 Nov 2026 15:26:24 -0600"

# Fake liquorix-package at 1.2.2-1 on 1.2/master, with a bare origin holding the same.
# $1: directory; creates $1/work and $1/origin.git.
make_lp() {
    local d="$1" w="$1/work"
    git init -q -b 1.2/master "$w"
    mkdir -p "$w/linux-liquorix/debian/config" "$w/linux-liquorix/debian/patches/zen"
    printf '%s\n\n' "$old_entry" > "$w/linux-liquorix/debian/changelog"
    printf '[abi]\nabiname: 2-1\nignore-changes: *\n' > "$w/linux-liquorix/debian/config/defines"
    printf '# zen patches\nzen/v1.2.2-lqx1.patch\n\n# debian\ndebian/version.patch\n' \
        > "$w/linux-liquorix/debian/patches/series"
    echo 'old patch' > "$w/linux-liquorix/debian/patches/zen/v1.2.2-lqx1.patch"
    printf 'test:\n\t@[ ! -e .fail-tests ]\n' > "$w/Makefile"
    git -C "$w" add -A && git -C "$w" commit -q -m 'Initial'
    echo x > "$w/README" && git -C "$w" add README && git -C "$w" commit -q -m 'Add README'
    git clone -q --bare "$w" "$d/origin.git"
    git -C "$w" remote add origin "$d/origin.git"
    git -C "$w" fetch -q origin
}

run() { "$release" -C "$work" -z "$zen" --no-sign "$@" < /dev/null > "$tmp/out" 2>&1; }
state() {
    {
        git -C "$work" rev-parse HEAD
        git -C "$work" status --porcelain
        git -C "$work" tag
        git -C "$work/../origin.git" for-each-ref
    } | sha256sum
}
refuses() {
    local name="$1"; shift
    local before rc=0
    before="$(state)"
    run "$@" || rc=$?
    expect "$name: fails" "1" "$rc"
    expect "$name: repo untouched" "$before" "$(state)"
}
deb="linux-liquorix/debian"
version="$(cd .. && pwd)/version"

# --- stable bump with --no-push -------------------------------------------------------
work="$tmp/a/work"; make_lp "$tmp/a"
origin_before="$(git -C "$tmp/a/origin.git" for-each-ref)"
rc=0; run --no-push v1.2.3-lqx1 || rc=$?
expect "stable: exit 0" "0" "$rc"
expect "stable: subjects" \
    "Update changelog for 1.2-2|Bump version to 1.2.3-1|Update patch to v1.2.3-lqx1" \
    "$(git -C "$work" log -3 --format=%s | paste -sd'|')"
expect "stable: patch is git diff v1.2 v1.2.3-lqx1" \
    "$(git -C "$zen" diff v1.2 v1.2.3-lqx1 | sha256sum)" \
    "$(sha256sum < "$work/$deb/patches/zen/v1.2.3-lqx1.patch")"
expect "stable: old patch removed" "$deb/patches/zen/v1.2.3-lqx1.patch" \
    "$(git -C "$work" ls-files "$deb/patches/zen")"
expect "stable: series" "zen/v1.2.3-lqx1.patch" "$(sed -n 2p "$work/$deb/patches/series")"
expect "stable: series keeps other lines" "debian/version.patch" "$(tail -n1 "$work/$deb/patches/series")"
expect "stable: abiname" "abiname: 3-1" "$(grep abiname "$work/$deb/config/defines")"
want_entry="linux-liquorix (1.2-2) unstable; urgency=medium

  * merge v1.2.3
  * update version to 1.2.3-1

 -- Steven Barrett <steven@liquorix.net>  $release_date

$old_entry"
expect "stable: changelog" "$want_entry" "$(cat "$work/$deb/changelog")"
expect "stable: commit 1 touches only patch+series" \
    "$deb/patches/series $deb/patches/zen/v1.2.2-lqx1.patch $deb/patches/zen/v1.2.3-lqx1.patch" \
    "$(git -C "$work" show --format= --name-only HEAD~2 | sort | paste -sd' ')"
want_tag="linux-liquorix (1.2-2)

  * merge v1.2.3
  * update version to 1.2.3-1

 -- Steven Barrett <steven@liquorix.net>  $release_date"
expect "stable: tag points at HEAD" "$(git -C "$work" rev-parse HEAD)" \
    "$(git -C "$work" rev-parse '1.2-2^{commit}')"
expect "stable: tag message" "$want_tag" "$(git -C "$work" tag -l --format='%(contents)' 1.2-2 | sed '$d')"
expect "stable: version check" "0" "$("$version" -C "$work/linux-liquorix" check >/dev/null 2>&1; echo $?)"
expect "stable: version tag" "v1.2.3-lqx1" "$("$version" -C "$work/linux-liquorix" get tag)"
expect "--no-push pushes nothing" "$origin_before" "$(git -C "$tmp/a/origin.git" for-each-ref)"
expect "--no-push prints push command" "yes" \
    "$(grep -q 'push --atomic origin 1.2/master 1.2-2' "$tmp/out" && echo yes || echo no)"

# Publish 1.2-2 by hand so the next release starts from a clean, pushed state.
git -C "$work" push -q --atomic origin 1.2/master 1.2-2

# --- lqx-only bump without -m and no terminal ----------------------------------------
refuses "lqx-only without -m" v1.2.3-lqx2
expect "lqx-only without -m: asks for -m" "yes" "$(grep -q -- '-m' "$tmp/out" && echo yes || echo no)"
refuses "--edit without terminal" -e -m 'x' v1.2.3-lqx2

# --- lqx-only bump with -m and -y ------------------------------------------------------
rc=0; run -y -m 'apply fixes' -m '      sched: thing' -m '   - zen: other' -m 'second' v1.2.3-lqx2 || rc=$?
expect "lqx-only -m: exit 0" "0" "$rc"
expect "lqx-only -m: entry" "linux-liquorix (1.2-3) unstable; urgency=medium

  * apply fixes
   - sched: thing
   - zen: other
  * second
  * update version to 1.2.3-2

 -- Steven Barrett <steven@liquorix.net>  $release_date" "$(sed -n '1,9p' "$work/$deb/changelog")"
expect "lqx-only -m: no merge bullet" "0" "$(grep -c 'merge v1.2.3$' <(sed -n 1,9p "$work/$deb/changelog") || true)"
expect "-y pushes branch" "$(git -C "$work" rev-parse HEAD)" "$(git -C "$tmp/a/origin.git" rev-parse 1.2/master)"
expect "-y pushes tag" "$(git -C "$work" rev-parse 1.2-3)" "$(git -C "$tmp/a/origin.git" rev-parse 1.2-3)"

# --- refusals on a fresh repo at 1.2.2-1 ---------------------------------------------
work="$tmp/b/work"; make_lp "$tmp/b"
echo 'abiname: 9-9' >> "$work/$deb/config/defines"
refuses "dirty tree" v1.2.3-lqx1
git -C "$work" checkout -q -- .

git -C "$work" checkout -q -b other
refuses "wrong branch" v1.2.3-lqx1
git -C "$work" checkout -q 1.2/master

git -C "$work" reset -q --hard HEAD~1
refuses "behind origin" v1.2.3-lqx1
expect "behind origin: says behind" "yes" "$(grep -q behind "$tmp/out" && echo yes || echo no)"
git -C "$work" reset -q --hard origin/1.2/master

git -C "$work" commit -q --allow-empty -m 'local'
refuses "ahead of origin" v1.2.3-lqx1
git -C "$work" reset -q --hard origin/1.2/master

refuses "equal version" v1.2.2-lqx1
refuses "older version" v1.2.1-lqx5
refuses "other series" v1.3.0-lqx1
expect "other series: explains" "yes" "$(grep -q 'new series is out of scope' "$tmp/out" && echo yes || echo no)"
refuses "missing zen tag" v1.2.5-lqx1
refuses "bad tag format" v1.2.3-zen1
# Numbers that would end up in every package version must be plain
for odd in v1.2.03-lqx1 v1.2.3-lqx01 v1.2.3-lqx0 v01.2.3-lqx1 v1.02.3-lqx1 v1.2-lqx1 v1.2.3.4-lqx1 v1.2.3-lqx1-rc1 V1.2.3-lqx1 1.2.3-lqx1; do
    refuses "odd tag $odd" "$odd"
done

git -C "$tmp/b/origin.git" tag 1.2-2 1.2/master
refuses "release tag on origin" v1.2.3-lqx1
git -C "$tmp/b/origin.git" tag -d 1.2-2 >/dev/null

before="$(state)"
rc=0; run --dry-run v1.2.4-lqx1 || rc=$?
expect "--dry-run: exit 0" "0" "$rc"
expect "--dry-run: changes nothing" "$before" "$(state)"
expect "--dry-run: shows entry" "yes" \
    "$(grep -q '| linux-liquorix (1.2-2) unstable; urgency=medium' "$tmp/out" && echo yes || echo no)"
expect "--dry-run: shows abiname" "yes" "$(grep -q 'abiname: 2-1 -> 4-1' "$tmp/out" && echo yes || echo no)"

# --- no zen tag: the newest of the series, previewed and confirmed ------------------------
before="$(state)"
rc=0; run || rc=$?
expect "no tag, no answer: fails" "1" "$rc"
expect "no tag, no answer: repo untouched" "$before" "$(state)"
expect "no tag: takes the newest tag" "yes" \
    "$(grep -q 'Preview: 1.2-1 (v1.2.2-lqx1) -> 1.2-2 (v1.2.4-lqx1)' "$tmp/out" && echo yes || echo no)"
expect "no tag: points at --help" "yes" "$(grep -q 'Ctrl+C.*--help' "$tmp/out" && echo yes || echo no)"
rc=0; echo n | "$release" -C "$work" -z "$zen" --no-sign > "$tmp/out" 2>&1 || rc=$?
expect "no tag, answer n: fails" "1" "$rc"
expect "no tag, answer n: repo untouched" "$before" "$(state)"
rc=0; run -n || rc=$?
expect "no tag, --dry-run: exit 0 without asking" "0|0" "$rc|$(grep -c 'Make this release' "$tmp/out" || true)"
expect "no tag, --dry-run: changes nothing" "$before" "$(state)"
# A tag of another series, and one that isn't a release, are not taken
git -C "$zen" tag v1.3.0-lqx1 v1.2.4-lqx1
git -C "$zen" tag v1.2.9-lqx1-rc1 v1.2.4-lqx1
rc=0; echo y | "$release" -C "$work" -z "$zen" --no-sign --no-push > "$tmp/out" 2>&1 || rc=$?
git -C "$zen" tag -d v1.3.0-lqx1 v1.2.9-lqx1-rc1 > /dev/null
expect "no tag, answer y: exit 0" "0" "$rc"
expect "no tag, answer y: releases the newest" "v1.2.4-lqx1" "$("$version" -C "$work/linux-liquorix" get tag)"
expect "no tag, answer y: tagged" "$(git -C "$work" rev-parse HEAD)" "$(git -C "$work" rev-parse '1.2-2^{commit}')"
git -C "$work" push -q --atomic origin 1.2/master 1.2-2
refuses "no tag, nothing newer"
expect "no tag, nothing newer: points at zk-fetch-release.sh" "yes" \
    "$(grep -q 'zk-fetch-release.sh' "$tmp/out" && echo yes || echo no)"

# make test failure: commits stay, no tag, no push, undo hint.
work="$tmp/c/work"; make_lp "$tmp/c"
touch "$work/.fail-tests"
rc=0; run -y v1.2.4-lqx1 || rc=$?
expect "make test fails: exit 1" "1" "$rc"
expect "make test fails: commits kept" "3" "$(git -C "$work" rev-list --count origin/1.2/master..HEAD)"
expect "make test fails: no tag" "" "$(git -C "$work" tag -l 1.2-2)"
expect "make test fails: nothing pushed" "$(git -C "$work" rev-parse HEAD~3)" \
    "$(git -C "$tmp/c/origin.git" rev-parse 1.2/master)"
expect "make test fails: undo hint" "yes" \
    "$(grep -q 'reset --hard origin/1.2/master' "$tmp/out" && echo yes || echo no)"

exit $fail
