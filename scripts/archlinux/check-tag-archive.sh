#!/bin/bash

# Check that a liquorix-package tag archive holds the release this tree describes.  The PKGBUILD takes its version
# from this tree but builds the patch and config in the archive, so the two must be the same release: a tree in the
# middle of a release, or a tag that was moved, would otherwise give a package named after one kernel and built from
# another.
#
#     check-tag-archive.sh [-C TREE] ARCHIVE.tar.gz
#
# TREE is the linux-liquorix tree scripts/version reads (default: the one in this repository).

set -euo pipefail

dir_script="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
version="$dir_script/../version"

usage() { sed -n '3,10p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
die()   { echo "check-tag-archive: $*" >&2; exit 1; }

declare -a version_args=()
if [[ "${1:-}" == -C ]]; then
    [[ $# -ge 2 ]] || usage
    version_args=(-C "$2")
    shift 2
fi
[[ $# -eq 1 ]] || usage
declare archive=$1
[[ -f "$archive" ]] || die "no archive at $archive"

declare tmp
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# GitHub puts everything under one directory, liquorix-package-<tag>/
tar -xzf "$archive" -C "$tmp" --strip-components=1 --wildcards '*/linux-liquorix/debian/changelog' \
    '*/linux-liquorix/debian/config/defines' '*/linux-liquorix/debian/patches' 2> "$tmp/tar.err" ||
    die "$archive is not a liquorix-package archive: $(head -n1 "$tmp/tar.err")"
declare theirs_tree="$tmp/linux-liquorix"

declare ours theirs
ours=$("$version" "${version_args[@]}" env) || die "this tree has no release version"
theirs=$("$version" -C "$theirs_tree" env) || die "the archive has no release version"
if [[ "$ours" != "$theirs" ]]; then
    diff <(echo "$ours") <(echo "$theirs") | sed 's/^</  this tree:/; s/^>/  archive:  /' | grep '^  ' >&2
    die "$archive is not the release of this tree, see above"
fi
"$version" -C "$theirs_tree" check > /dev/null || die "the archive's patch series doesn't match its version"

# The patch sets the kernel version that the package is named after
declare version_upstream version_lqx version_patch_name
eval "$ours"
declare patch="$theirs_tree/debian/patches/$version_patch_name"
[[ -s "$patch" ]] || die "the archive has no $version_patch_name"
declare makefile
makefile=$(awk '/^diff --git a\/Makefile b\/Makefile$/ { found = 1; next } found && /^diff --git / { exit } found' "$patch")
declare sublevel=${version_upstream##*.}
declare patch_sublevel patch_extra
patch_sublevel=$(grep -Po '^\+SUBLEVEL = \K.*' <<< "$makefile" || true)
patch_extra=$(grep -Po '^\+EXTRAVERSION = \K.*' <<< "$makefile" || true)
# A .0 release leaves SUBLEVEL alone
[[ "${patch_sublevel:-0}" == "$sublevel" ]] ||
    die "$version_patch_name sets SUBLEVEL = ${patch_sublevel:-0}, the release is $version_upstream"
[[ "$patch_extra" == "-lqx$version_lqx" ]] ||
    die "$version_patch_name sets EXTRAVERSION = '$patch_extra', the release is lqx$version_lqx"

echo "check-tag-archive: ${archive##*/} is $version_upstream-lqx$version_lqx"
