#!/bin/bash

# The linux-lqx package version, <kernel>.<sublevel>.lqx<N>-<pkgrel> (7.3.7.lqx1-1): compare two, read the published
# ones, and pick the package release of a new build.
#
#     pkgver.sh cmp A B                 print -1, 0 or 1, ordered the way pacman's vercmp orders them
#     pkgver.sh srcinfo < .SRCINFO      print the version a .SRCINFO describes
#     pkgver.sh repo-db FILE            print the linux-lqx version in a pacman repository database, if any
#     pkgver.sh published               print every published version: the AUR's and the repository's
#     pkgver.sh next-pkgrel PKGVER [N]  print the package release for a new build of PKGVER, given the published
#                                       versions on stdin; N asks for that one
#     pkgver.sh not-older VERSION       fail when a version on stdin is newer than VERSION
#
#     AUR_SRCINFO_URL  default https://aur.archlinux.org/cgit/aur.git/plain/.SRCINFO?h=linux-lqx
#     LIQUORIX_REPO    directory of the pacman repository, skipped when unset or without a database
#
# A version is published once and never again with other content: a new build of a pkgver that is already out gets
# the next package release, and a pkgver older than the published one is refused.  Versions are compared as
# numbers, never as text, and anything that isn't in the form above is an error rather than a guess.

set -euo pipefail

package_name='linux-lqx'

usage() { sed -n '3,15p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
die()   { echo "pkgver: $*" >&2; exit 1; }

# At most nine digits, so the arithmetic below can't overflow
n='(0|[1-9][0-9]{0,8})'
p='([1-9][0-9]{0,8})'
re_pkgver="^$n\\.$n\\.$n\\.lqx$p\$"
re_version="^$n\\.$n\\.$n\\.lqx$p-$p\$"

# Usage: fields VERSION.  Prints its five numbers, fails when it isn't a linux-lqx version
fields() {
    [[ "$1" =~ $re_version ]] || die "'$1' is not a $package_name version like 7.3.7.lqx1-1"
    echo "${BASH_REMATCH[@]:1:5}"
}

# Usage: compare A B.  Prints -1, 0 or 1
compare() {
    local -a a b
    local i fa fb
    fa=$(fields "$1") || return 1
    fb=$(fields "$2") || return 1
    read -ra a <<< "$fa"
    read -ra b <<< "$fb"
    for i in 0 1 2 3 4; do
        # Fixed to base ten, digits alone never mean octal here
        if (( 10#${a[i]} < 10#${b[i]} )); then echo -1; return; fi
        if (( 10#${a[i]} > 10#${b[i]} )); then echo 1; return; fi
    done
    echo 0
}

# .SRCINFO on stdin
srcinfo() {
    local text pkgver pkgrel
    text=$(cat)
    pkgver=$(grep -Po '^\tpkgver = \K.*' <<< "$text" || true)
    pkgrel=$(grep -Po '^\tpkgrel = \K.*' <<< "$text" || true)
    [[ -n "$pkgver" && -n "$pkgrel" ]] || die "no pkgver and pkgrel in the .SRCINFO"
    [[ "$(grep -Pc '^\tepoch = ' <<< "$text" || true)" == 0 ]] || die "the .SRCINFO has an epoch, this can't compare those"
    fields "$pkgver-$pkgrel" > /dev/null || return 1
    echo "$pkgver-$pkgrel"
}

# Usage: repo_db FILE.  The database has one directory per package, <name>-<pkgver>-<pkgrel>/
repo_db() {
    local listing name
    [[ -f "$1" ]] || die "no repository database at $1"
    listing=$(tar -tf "$1") || die "cannot read $1"
    while IFS= read -r name; do
        name=${name%/}
        [[ "$name" == "$package_name"-[0-9]* && "$name" != */* ]] || continue
        fields "${name#"$package_name"-}" > /dev/null || return 1
        echo "${name#"$package_name"-}"
    done <<< "$listing"
}

published() {
    local url=${AUR_SRCINFO_URL:-https://aur.archlinux.org/cgit/aur.git/plain/.SRCINFO?h=$package_name} text
    text=$(curl -fsS --retry 3 "$url") || die "cannot read the AUR's .SRCINFO from $url"
    srcinfo <<< "$text" || return 1
    if [[ -n "${LIQUORIX_REPO:-}" && -e "$LIQUORIX_REPO/liquorix.db" ]]; then
        repo_db "$LIQUORIX_REPO/liquorix.db" || return 1
    fi
}

# Usage: next_pkgrel PKGVER [N].  Published versions on stdin
next_pkgrel() {
    local pkgver=$1 asked=${2:-} line newest='' need=1 order
    [[ "$pkgver" =~ $re_pkgver ]] || die "'$pkgver' is not a $package_name pkgver like 7.3.7.lqx1"
    [[ -z "$asked" || "$asked" =~ ^$p$ ]] || die "the package release must be a positive integer, not '$asked'"
    while IFS= read -r line; do
        [[ -n "$line" ]] || continue
        order=$(compare "$line" "${newest:-$line}") || return 1
        if [[ -z "$newest" || "$order" == 1 ]]; then
            newest=$line
        fi
    done
    if [[ -n "$newest" ]]; then
        order=$(compare "$pkgver-1" "${newest%-*}-1") || return 1
        case "$order" in
            -1) die "$pkgver is older than the published $newest, a package can't go back" ;;
            0)  need=$(( 10#${newest##*-} + 1 )) ;;
        esac
    fi
    if [[ -n "$asked" ]] && (( 10#$asked < need )); then
        die "$pkgver-$asked is not newer than the published $newest, the package release must be $need or more"
    fi
    echo "${asked:-$need}"
}

# Usage: not_older VERSION.  Published versions on stdin
not_older() {
    local line order
    fields "$1" > /dev/null || return 1
    while IFS= read -r line; do
        [[ -n "$line" ]] || continue
        order=$(compare "$line" "$1") || return 1
        if [[ "$order" == 1 ]]; then
            die "$line is published already, $1 is older and would replace it"
        fi
    done
}

[[ "${BASH_SOURCE[0]}" == "$0" ]] || return 0

case "${1:-}" in
    cmp)         [[ $# -eq 3 ]] || usage; compare "$2" "$3" ;;
    srcinfo)     [[ $# -eq 1 ]] || usage; srcinfo ;;
    repo-db)     [[ $# -eq 2 ]] || usage; repo_db "$2" ;;
    published)   [[ $# -eq 1 ]] || usage; published ;;
    next-pkgrel) [[ $# -eq 2 || $# -eq 3 ]] || usage; next_pkgrel "$2" "${3:-}" ;;
    not-older)   [[ $# -eq 2 ]] || usage; not_older "$2" ;;
    *) usage ;;
esac
