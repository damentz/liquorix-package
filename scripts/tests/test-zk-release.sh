#!/bin/bash
# Checks scripts/zk-clone.sh, zk-cut-release.sh, zk-update-assets.sh and zk-fetch-release.sh against small local
# repositories standing in for zen-kernel and mainline, with a throwaway signing key and a gh that only records its
# arguments.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
fail=0
expect() { if [[ "$2" == "$3" ]]; then echo "ok   $1"; else echo "FAIL $1: want '$2', got '$3'" >&2; fail=1; fi; }

scripts=$PWD/scripts
tmp=$(mktemp -d)
trap 'gpgconf --kill gpg-agent > /dev/null 2>&1 || true; rm -rf "$tmp"' EXIT

export GNUPGHOME=$tmp/gnupg
mkdir -m 700 "$GNUPGHOME"
gpg --batch -q --passphrase '' --quick-gen-key 'Test <test@localhost>' ed25519 sign never 2> /dev/null
# A second key that is the default one: the scripts must sign with ZK_GPG_KEY
gpg --batch -q --passphrase '' --quick-gen-key 'Other <other@localhost>' ed25519 sign never 2> /dev/null
echo 'default-key other@localhost' > "$GNUPGHOME/gpg.conf"
ZK_GPG_KEY=$(gpg --list-secret-keys --with-colons test@localhost 2> /dev/null | awk -F: '$1 == "fpr" { print $10; exit }')
export ZK_GPG_KEY
export GIT_AUTHOR_NAME=Test GIT_AUTHOR_EMAIL=test@localhost GIT_COMMITTER_NAME=Test GIT_COMMITTER_EMAIL=test@localhost
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1

# gh records its arguments; "release view" finds only the releases listed in $tmp/releases
mkdir "$tmp/bin"
cat > "$tmp/bin/gh" <<EOF
#!/bin/bash
echo "\$*" >> "$tmp/gh.log"
[[ "\$1 \$2" != "release view" ]] || grep -qx "\$3" "$tmp/releases"
EOF
chmod +x "$tmp/bin/gh"
touch "$tmp/releases"
export PATH=$tmp/bin:$PATH

# Mainline: the 1.2 release.  zen-kernel: 1.2/main from it, an older 1.1/main, and a 1.2/main-liquorix tag v1.2.3-lqx1
g() { git -C "$tmp/$1" "${@:2}"; }
commit() { echo "$3" > "$tmp/$1/$2"; g "$1" add "$2"; g "$1" commit -qm "$2: $3"; }
makefile() { printf 'VERSION = 1\nPATCHLEVEL = %s\nSUBLEVEL = %s\nEXTRAVERSION = %s\n' "$@"; }

git init -q -b master "$tmp/linux"
commit linux Makefile "$(makefile 2 0 '')"
g linux tag -am 'Linux 1.2' v1.2
git clone -q "$tmp/linux" "$tmp/zen"
g zen config uploadpack.allowFilter true
g zen tag -d v1.2 > /dev/null
g zen checkout -qb 1.1/main
g zen checkout -qb 1.2/main
commit zen Makefile "$(makefile 2 3 -zen)"
commit zen a one
g zen checkout -q --detach
commit zen Makefile "$(makefile 2 3 -lqx1)"
g zen tag -sm 'Cut v1.2.3-lqx1' v1.2.3-lqx1
g zen checkout -q 1.2/main
g zen branch -qD master

# Usage: run <script> [args...].  Runs in the clone, prints the exit status, the output goes to $tmp/log
run() { (cd "$tmp/clone" && "$scripts/$1" "${@:2}") > "$tmp/log" 2>&1 && echo 0 || echo "$?"; }
tags() { g zen tag -l 'v1.2.*' | paste -sd' '; }

expect "the clone succeeds" "0" "$(ZEN_KERNEL_REPO="file://$tmp/zen" LINUX_REPO="file://$tmp/linux" \
    "$scripts/zk-clone.sh" "$tmp/clone" > "$tmp/log" 2>&1 && echo 0 || echo "$?")"
expect "the clone has the newest main branch" "origin/1.2/main" "$(g clone branch -r | xargs)"
expect "the clone has the mainline release" "Linux 1.2" "$(g clone tag -l --format='%(contents:subject)' v1.2)"
expect "the clone has the series' release tags" "v1.2 v1.2.3-lqx1" "$(g clone tag -l | paste -sd' ')"

expect "nothing new on main is refused" "1" "$(run zk-cut-release.sh)"
expect "and says why" "1" "$(grep -c 'nothing new on 1.2/main since v1.2.3-lqx1' "$tmp/log")"

commit zen a two
expect "a fix on main is cut" "0" "$(run zk-cut-release.sh)"
expect "as the next lqx number" "v1.2.3-lqx1 v1.2.3-lqx2" "$(tags)"
expect "on top of the last tag merged with main" "Merge branch '1.2/main' into 1.2/main-liquorix" \
    "$(g zen log -1 --format=%s v1.2.3-lqx2^)"
expect "the merge lists what it brings in" "1" "$(g zen log -1 --format=%b v1.2.3-lqx2^ | grep -c 'a: two')"
expect "the Makefile carries the tag" "-lqx2" "$(g zen show v1.2.3-lqx2:Makefile | grep -Po '^EXTRAVERSION = \K.*')"
expect "the tag is signed with ZK_GPG_KEY" "$ZK_GPG_KEY" \
    "$(g zen verify-tag --raw v1.2.3-lqx2 2>&1 | grep -Po '^\[GNUPG:\] VALIDSIG \K\S+')"
expect "the tag message" "Cut v1.2.3-lqx2" "$(g zen tag -l --format='%(contents:subject)' v1.2.3-lqx2)"
expect "no branch is pushed" "1.1/main 1.2/main" "$(g zen branch --format='%(refname:short)' | paste -sd' ')"
expect "HEAD is left at the tag" "v1.2.3-lqx2" "$(g clone describe --exact-match --tags HEAD)"

expect "the assets of HEAD are uploaded" "0" "$(ZK_ASSET_DIR="$tmp/assets" run zk-update-assets.sh)"
expect "the patch is the diff from mainline" "$(g clone diff v1.2 v1.2.3-lqx2)" "$(xz -dc "$tmp/assets/v1.2.3-lqx2.patch.xz")"
expect "the patch is signed with ZK_GPG_KEY" "$ZK_GPG_KEY" \
    "$(gpg --status-fd 1 --verify "$tmp/assets/v1.2.3-lqx2.patch.xz.sig" 2> /dev/null | grep -Po '^\[GNUPG:\] VALIDSIG \K\S+')"
expect "a new release is created" "1" "$(grep -c '^release create v1.2.3-lqx2 .*--repo zen-kernel/zen-kernel' "$tmp/gh.log")"

echo v1.2.3-lqx2 > "$tmp/releases"
expect "assets of an existing release are replaced" "0" "$(ZK_ASSET_DIR="$tmp/assets" run zk-update-assets.sh v1.2.3-lqx2)"
expect "with upload --clobber" "1" "$(grep -c '^release upload v1.2.3-lqx2 .*--clobber' "$tmp/gh.log")"

# A stable release on main starts again at lqx1, on top of main
commit zen Makefile "$(makefile 2 4 -zen)"
rm -f "$tmp/gh.log"
expect "a dry run of a new stable release succeeds" "0" "$(run zk-cut-release.sh -n 1.2/main)"
expect "and pushes nothing" "v1.2.3-lqx1 v1.2.3-lqx2" "$(tags)"
expect "the tag is cut locally on top of main" "$(g zen rev-parse 1.2/main)" "$(g clone rev-parse v1.2.4-lqx1^)"
expect "a dry run of the assets succeeds" "0" "$(ZK_ASSET_DIR="$tmp/assets" run zk-update-assets.sh -n)"
expect "and still signs the patch" "1" "$(find "$tmp/assets" -name v1.2.4-lqx1.patch.xz.sig | wc -l)"
expect "and uploads nothing" "0" "$(touch "$tmp/gh.log"; wc -l < "$tmp/gh.log")"

g clone checkout -q --detach v1.2.3-lqx1
echo dirty > "$tmp/clone/a"
expect "uncommitted changes are refused" "1" "$(run zk-cut-release.sh -n)"
g clone checkout -q -- a
expect "a series that isn't on origin is refused" "1" "$([[ "$(run zk-cut-release.sh -n 9.9/main)" != 0 ]] && echo 1)"
expect "a branch that isn't X.Y/main is refused" "1" "$(run zk-cut-release.sh -n 1.2/fixes)"
expect "a tag that doesn't exist is refused" "1" "$(ZK_ASSET_DIR="$tmp/assets" run zk-update-assets.sh -n v1.2.9-lqx1)"

# A checkout that didn't cut the release fetches its tag
git clone -q "$tmp/zen" "$tmp/work"
g work tag -d v1.2.3-lqx2 > /dev/null
fetch() { (cd "$tmp/work" && "$scripts/zk-fetch-release.sh" "$@") > "$tmp/log" 2>&1 && echo 0 || echo "$?"; }
expect "the newest release tag is fetched" "0" "$(fetch)"
expect "as it is on origin" "$(g zen rev-parse v1.2.3-lqx2)" "$(g work rev-parse v1.2.3-lqx2)"
expect "fetching it again changes nothing" "0" "$(fetch v1.2.3-lqx2)"
g work tag -sfm 'Cut v1.2.3-lqx2 here' v1.2.3-lqx2 'v1.2.3-lqx2^{commit}' > /dev/null
expect "a local tag with the same files is replaced" "0" "$(fetch)"
expect "by the one on origin" "$(g zen rev-parse v1.2.3-lqx2)" "$(g work rev-parse v1.2.3-lqx2)"
g work tag -sfm 'Cut v1.2.3-lqx2 here' v1.2.3-lqx2 origin/1.2/main > /dev/null
expect "a local tag with other files is refused" "1" "$(fetch)"
expect "and kept" "$(g work rev-parse origin/1.2/main)" "$(g work rev-parse 'v1.2.3-lqx2^{commit}')"
g work tag -d v1.2.3-lqx2 > /dev/null
other_key=$(gpg --list-secret-keys --with-colons other@localhost 2> /dev/null | awk -F: '$1 == "fpr" { print $10; exit }')
expect "a tag signed with ZK_GPG_KEY is fetched" "0" "$(fetch)"
g work tag -d v1.2.3-lqx2 > /dev/null
expect "a tag signed with another key is refused" "1" "$(ZK_GPG_KEY=$other_key fetch)"
expect "and not fetched" "" "$(g work tag -l v1.2.3-lqx2)"
expect "a tag that isn't on origin is refused" "1" "$(fetch v1.2.9-lqx1)"

if [[ "$fail" != 0 ]]; then
    cat "$tmp/log" >&2
fi
exit "$fail"
