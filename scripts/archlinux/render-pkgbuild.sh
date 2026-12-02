#!/bin/bash

# Print the linux-lqx PKGBUILD for the release in the tree: pkg/PKGBUILD.in with the versions from scripts/version
# and the given package release and checksums filled in.  Text only, no network.
#
#     render-pkgbuild.sh [-C TREE] --pkgrel N --sha512-kernel HEX --sha512-lqx HEX > PKGBUILD
#
# TREE is the linux-liquorix tree scripts/version reads (default: the one in this repository).  The checksums are of
# linux-<kernel>.tar.xz and of the liquorix-package tag archive <kernel>-<pkgrev>.tar.gz.

set -euo pipefail

dir_script="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
template="$dir_script/pkg/PKGBUILD.in"
version="$dir_script/../version"

usage() { sed -n '3,9p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
die()   { echo "render-pkgbuild: $*" >&2; exit 1; }

declare -a version_args=()
declare pkgrel='' sha512_kernel='' sha512_lqx=''
while [[ $# -gt 0 ]]; do
    [[ "$1" == -h || "$1" == --help ]] && usage
    [[ $# -ge 2 ]] || die "$1 needs a value"
    case "$1" in
        -C)              version_args=(-C "$2") ;;
        --pkgrel)        pkgrel=$2 ;;
        --sha512-kernel) sha512_kernel=$2 ;;
        --sha512-lqx)    sha512_lqx=$2 ;;
        *) die "unknown argument '$1'" ;;
    esac
    shift 2
done

[[ "$pkgrel" =~ ^[1-9][0-9]{0,8}$ ]] || die "--pkgrel must be a positive integer, got '$pkgrel'"
[[ "$sha512_kernel" =~ ^[0-9a-f]{128}$ ]] || die "--sha512-kernel must be 128 hex digits, got '$sha512_kernel'"
[[ "$sha512_lqx" =~ ^[0-9a-f]{128}$ ]] || die "--sha512-lqx must be 128 hex digits, got '$sha512_lqx'"

declare version_kernel version_major version_pkgrev version_upstream version_lqx
eval "$("$version" "${version_args[@]}" env)"

# The same form scripts/archlinux/pkgver.sh compares: plain numbers, no leading zeros, lqx from 1 up
declare num='(0|[1-9][0-9]{0,8})'
[[ "$version_upstream.lqx$version_lqx" =~ ^$num\.$num\.$num\.lqx[1-9][0-9]{0,8}$ && "$version_pkgrev" =~ ^[1-9][0-9]{0,8}$ ]] ||
    die "the release $version_upstream.lqx$version_lqx, package revision $version_pkgrev, is not a version pacman orders as numbers"

declare rendered
rendered=$(sed \
    -e "s|@MAJOR@|$version_kernel|g" \
    -e "s|@KMAJOR@|$version_major|g" \
    -e "s|@PKGREV@|$version_pkgrev|g" \
    -e "s|@PKGVER@|$version_upstream.lqx$version_lqx|g" \
    -e "s|@PKGREL@|$pkgrel|g" \
    -e "s|@SHA512_KERNEL@|$sha512_kernel|g" \
    -e "s|@SHA512_LQX@|$sha512_lqx|g" \
    "$template")

if grep -n '@[A-Z][A-Z0-9_]*@' <<< "$rendered" >&2; then
    die "placeholders left in the rendered PKGBUILD (above), fill them in or remove them from $template"
fi

printf '%s\n' "$rendered"
