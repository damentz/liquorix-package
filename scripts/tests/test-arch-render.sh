#!/bin/bash
# Checks scripts/archlinux/render-pkgbuild.sh reproduces the PKGBUILD of a real release, and refuses bad input.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
fail=0
expect() { if [[ "$2" == "$3" ]]; then echo "ok   $1"; else echo "FAIL $1: want '$2', got '$3'" >&2; fail=1; fi; }

render=$PWD/scripts/archlinux/render-pkgbuild.sh
# linux-lqx 0545bcc (7.3.7.lqx1-1), written by hand from liquorix-package tag 7.3-9, with the changes the template
# has had since
fixture=$PWD/scripts/tests/fixtures/arch-7.3-9
sha_kernel=14b99ea7cc2adc0798a183ac5f3e184587f2496c3b2d1d53b625574389891c69e8be375b5d03875fe859b09ac9314aa15da604087274ba815671135bd6a0e590
sha_lqx=e2bf2328dcddc52b7d0695cbe117cd6872d129b04084996a7158e6f6580932da7fe262db37d1368d3c51bdabf3299760c7f5c01c7126492058ce92f8e621b3e3
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# Usage: status <args...>.  Prints the exit status, the output goes to $tmp/out and $tmp/err
status() { "$@" > "$tmp/out" 2> "$tmp/err" && echo 0 || echo "$?"; }

expect "the release renders" "0" \
    "$(status "$render" -C "$fixture" --pkgrel 1 --sha512-kernel "$sha_kernel" --sha512-lqx "$sha_lqx")"
cp "$tmp/out" "$tmp/PKGBUILD"
expect "the first line says where the PKGBUILD comes from" \
    "# Generated from https://github.com/damentz/liquorix-package scripts/archlinux/pkg/PKGBUILD.in — do not edit here" \
    "$(head -n1 "$tmp/PKGBUILD")"
# The template drops the unused _lucjanpath lines, otherwise the fixture is reproduced byte for byte
if diff -u <(grep -v '^#\?_lucjanpath=' "$fixture/PKGBUILD") <(tail -n +2 "$tmp/PKGBUILD") > "$tmp/diff"; then
    expect "the rest is the fixture's PKGBUILD" "" ""
else
    expect "the rest is the fixture's PKGBUILD" "" "$(cat "$tmp/diff")"
fi

expect "pkgrel comes from the argument" "pkgrel=3" \
    "$("$render" -C "$fixture" --pkgrel 3 --sha512-kernel "$sha_kernel" --sha512-lqx "$sha_lqx" | grep '^pkgrel=')"
expect "the real tree renders" "0" \
    "$(status "$render" --pkgrel 1 --sha512-kernel "$sha_kernel" --sha512-lqx "$sha_lqx")"
expect "the real tree's pkgver" "pkgver=$(scripts/version get upstream).lqx$(scripts/version get lqx)" "$(grep '^pkgver=' "$tmp/out")"
expect "the real tree's tag archive" "_lqxpatchrel=$(scripts/version get pkgrev)" "$(grep '^_lqxpatchrel=' "$tmp/out")"

# The first release of a new major version
mkdir -p "$tmp/8.0/debian/config"
echo 'linux-liquorix (8.0-2) unstable; urgency=medium' > "$tmp/8.0/debian/changelog"
printf '[abi]\nabiname: 1-3\n' > "$tmp/8.0/debian/config/defines"
expect "a new major version renders" "0" \
    "$(status "$render" -C "$tmp/8.0" --pkgrel 1 --sha512-kernel "$sha_kernel" --sha512-lqx "$sha_lqx")"
expect "its versions" "_major=8.0 _lqxpatchrel=2 pkgver=8.0.1.lqx3" \
    "$(grep -E '^(_major|_lqxpatchrel|pkgver)=' "$tmp/out" | paste -sd' ')"
# shellcheck disable=SC2016  # the PKGBUILD's own variables
expect "its sources are in the v8.x directory" "2" "$(grep -c 'kernel/v8\.x/${_srcname}\.tar' "$tmp/out")"

# What the Jenkinsfile reads with lqx.envVar('archlinux', ...)
expect "env.sh version_package" "$(scripts/version get kernel)-$(scripts/version get pkgrev)" \
    "$(bash -c 'source scripts/archlinux/env.sh && echo "$version_package"')"
expect "env.sh version_arch is the pkgver" \
    "$("$render" --pkgrel 1 --sha512-kernel "$sha_kernel" --sha512-lqx "$sha_lqx" | grep -Po '^pkgver=\K.*')" \
    "$(bash -c 'source scripts/archlinux/env.sh && echo "$version_arch"')"

ok=(-C "$fixture" --pkgrel 1 --sha512-kernel "$sha_kernel" --sha512-lqx "$sha_lqx")
expect "no arguments fail" "1" "$(status "$render")"
expect "a missing pkgrel fails" "1" "$(status "$render" "${ok[@]:0:2}" "${ok[@]:4}")"
expect "a missing kernel checksum fails" "1" "$(status "$render" "${ok[@]:0:4}" "${ok[@]:6}")"
expect "a missing patch checksum fails" "1" "$(status "$render" "${ok[@]:0:6}")"
expect "an argument without a value fails" "1" "$(status "$render" "${ok[@]}" --pkgrel)"
expect "an unknown argument fails" "1" "$(status "$render" "${ok[@]}" --pkgver 1)"
expect "pkgrel 0 fails" "1" "$(status "$render" "${ok[@]}" --pkgrel 0)"
expect "pkgrel 01 fails" "1" "$(status "$render" "${ok[@]}" --pkgrel 01)"
expect "an absurd pkgrel fails" "1" "$(status "$render" "${ok[@]}" --pkgrel 99999999999999999999)"
# Versions pacman would not order as plain numbers
odd() {
    mkdir -p "$tmp/odd/debian/config"
    echo "linux-liquorix ($1) unstable; urgency=medium" > "$tmp/odd/debian/changelog"
    printf '[abi]\nabiname: %s\n' "$2" > "$tmp/odd/debian/config/defines"
    status "$render" -C "$tmp/odd" --pkgrel 1 --sha512-kernel "$sha_kernel" --sha512-lqx "$sha_lqx"
}
expect "a plain version renders" "0" "$(odd 7.3-9 7-1)"
expect "a sublevel with a leading zero fails" "1" "$(odd 7.3-9 08-1)"
expect "an lqx with a leading zero fails" "1" "$(odd 7.3-9 8-01)"
expect "lqx 0 fails" "1" "$(odd 7.3-9 8-0)"
expect "a package revision with a leading zero fails" "1" "$(odd 7.3-09 7-1)"
expect "package revision 0 fails" "1" "$(odd 7.3-0 7-1)"
expect "a kernel with a leading zero fails" "1" "$(odd 07.3-9 7-1)"
expect "an absurd sublevel fails" "1" "$(odd 7.3-9 99999999999999999999-1)"
expect "a non-numeric pkgrel fails" "1" "$(status "$render" "${ok[@]}" --pkgrel 1a)"
expect "a short checksum fails" "1" "$(status "$render" "${ok[@]}" --sha512-kernel "${sha_kernel:1}")"
expect "an upper-case checksum fails" "1" "$(status "$render" "${ok[@]}" --sha512-lqx "${sha_lqx^^}")"
expect "a failure prints no PKGBUILD" "" "$(cat "$tmp/out")"
expect "a tree without a version fails" "1" "$(status "$render" -C "$tmp" --pkgrel 1 --sha512-kernel "$sha_kernel" --sha512-lqx "$sha_lqx")"

# A template with a placeholder the script doesn't know
mkdir -p "$tmp/copy/scripts/archlinux/pkg"
cp scripts/version "$tmp/copy/scripts/"
cp "$render" "$tmp/copy/scripts/archlinux/"
{ cat scripts/archlinux/pkg/PKGBUILD.in; echo '_new=@NEW@'; } > "$tmp/copy/scripts/archlinux/pkg/PKGBUILD.in"
expect "a placeholder left over fails" "1" \
    "$(status "$tmp/copy/scripts/archlinux/render-pkgbuild.sh" "${ok[@]}")"
expect "the error shows the line" "1" "$(grep -c '_new=@NEW@' "$tmp/err")"
expect "a placeholder left over prints no PKGBUILD" "" "$(cat "$tmp/out")"

exit "$fail"
