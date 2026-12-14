#!/bin/bash
# Import the keys that sign kernel.org's tarballs into the keyring of $GNUPGHOME (default: ~/.gnupg), from
# kernel.org's pgpkeys repository, which holds one file per key.  kernel.org's WKD is built from the same
# repository, but since December 2026 each WKD lookup returns a bundle of hundreds of keys, which gpg refuses
# ("Provided object is too large").
#
# Usage: fetch-kernel-keys.sh [fingerprint...]     (default: Linus Torvalds and Greg Kroah-Hartman)
#
# A key that doesn't arrive is reported and skipped, the other may be the signer; this fails only when none
# arrives.  Nothing here decides trust: whatever verifies with these keys must check the signer's fingerprint,
# as verify-kernel-source.sh and makepkg's validpgpkeys do.
#
# Environment override, for tests:
#   KERNEL_KEYS_URL=<url>   where the keys are, as <url>/<last 16 hex digits of the fingerprint>.asc (file:// works)

set -euo pipefail

# shellcheck source=lib.sh
source "$( dirname "$( readlink -f "${BASH_SOURCE[0]}" )" )/lib.sh"

# Same keys as validpgpkeys in the Arch PKGBUILD and the signers verify-kernel-source.sh allows
declare -a fprs=("$@")
(( ${#fprs[@]} )) || fprs=(ABAF11C65A2970B130ABE3C479BE3E4300411886 647F28654894E3BD457199BE38DBBDC86092693E)
declare url="${KERNEL_KEYS_URL:-https://git.kernel.org/pub/scm/docs/kernel/pgpkeys.git/plain/keys}"

if ! command -v gpg > /dev/null; then
    log_error "gpg is not installed, cannot import the kernel signing keys"
    exit 1
fi

declare tmp
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

declare -i imported=0
declare fpr key
for fpr in "${fprs[@]}"; do
    fpr="${fpr^^}"
    if [[ ! "$fpr" =~ ^[0-9A-F]{40}$ ]]; then
        log_error "'$fpr' is not a key fingerprint"
        exit 2
    fi
    key="$url/${fpr: -16}.asc"
    if ! curl -fsSL --retry 3 -o "$tmp/key.asc" "$key"; then
        log_warn "Could not download the kernel signing key $fpr from $key"
        continue
    fi
    if ! gpg --batch --quiet --import "$tmp/key.asc" 2> "$tmp/import.log"; then
        cat "$tmp/import.log" >&2
        log_warn "Could not import the kernel signing key $fpr from $key"
        continue
    fi
    if ! gpg --batch --list-keys "$fpr" > /dev/null 2>&1; then
        log_warn "$key does not hold the key $fpr"
        continue
    fi
    imported+=1
done

if (( imported == 0 )); then
    log_error "None of the kernel signing keys could be imported from $url"
    exit 1
fi
log_info "Imported $imported of ${#fprs[@]} kernel signing keys from $url"
