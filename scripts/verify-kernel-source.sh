#!/bin/bash
# Verify a kernel.org tarball against its detached signature before anything uses it.
#
# Usage: verify-kernel-source.sh <tarball.tar.xz> <kernel series, e.g. 7.3>
#
# kernel.org signs the uncompressed tar, so the tarball is decompressed (xz, or python3's lzma when xz is missing)
# and piped into gpg.  The signature is <dir of tarball>/linux-X.Y.tar.sign, downloaded from kernel.org when absent.
# Keys come over WKD into a temporary GNUPGHOME, so no existing keyring is read or changed.  Trust is pinned by
# primary key fingerprint: the tarball passes only if gpg reports a good signature (VALIDSIG) from an allowed key.
# gpg's exit code is not used, because a signature file may also hold signatures from keys we don't have.
#
# Environment overrides, for tests and offline use (none of them skips the check):
#   KERNEL_KEYRING=<file>          import this keyring instead of fetching the keys over WKD
#   KERNEL_SIGNERS="<fpr> <fpr>"   allowed primary key fingerprints, instead of Linus Torvalds and Greg Kroah-Hartman
#   KERNEL_SIGN_URL=<url>          where to download the signature from (file:// works), when it isn't beside the tarball

set -euo pipefail

# shellcheck source=lib.sh
source "$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )/lib.sh"

if [[ $# -ne 2 ]]; then
    echo "Usage: ${0##*/} <tarball.tar.xz> <kernel series, e.g. 7.3>" >&2
    exit 2
fi

declare tarball="$1" series="$2"
if [[ ! "$series" =~ ^[0-9]+\.[0-9]+$ ]]; then
    log_error "Kernel series '$series' is not of the form X.Y"
    exit 2
fi
if [[ ! -f "$tarball" ]]; then
    log_error "Kernel tarball not found: $tarball"
    exit 1
fi

# Same keys as validpgpkeys in the Arch PKGBUILD
declare -a signers
read -r -a signers <<< "${KERNEL_SIGNERS:-ABAF11C65A2970B130ABE3C479BE3E4300411886 647F28654894E3BD457199BE38DBBDC86092693E}"
if [[ ${#signers[@]} -eq 0 ]]; then
    log_error "KERNEL_SIGNERS is set but empty, no key is allowed to sign the kernel"
    exit 1
fi

if ! command -v gpg > /dev/null; then
    log_error "gpg is not installed, cannot verify $tarball"
    exit 1
fi

declare -a decompress
if command -v xz > /dev/null; then
    decompress=(xz -cd)
elif command -v python3 > /dev/null; then
    decompress=(python3 -c 'import lzma, shutil, sys; shutil.copyfileobj(lzma.open(sys.argv[1]), sys.stdout.buffer)')
else
    log_error "Neither xz nor python3 is installed, cannot decompress $tarball to verify it"
    exit 1
fi

# Signature, downloaded next to the tarball.  A partial download never takes the final name.
declare sig="${tarball%/*}"
[[ "$sig" == "$tarball" ]] && sig='.'
sig="$sig/linux-$series.tar.sign"
if [[ ! -f "$sig" ]]; then
    declare url="${KERNEL_SIGN_URL:-https://cdn.kernel.org/pub/linux/kernel/v${series%%.*}.x/linux-$series.tar.sign}"
    log_info "Downloading kernel signature: $url"
    if ! curl -fsSL --retry 3 -o "$sig.part" "$url"; then
        rm -f "$sig.part"
        log_error "Could not download the kernel signature from $url"
        exit 1
    fi
    mv "$sig.part" "$sig"
fi

GNUPGHOME="$(mktemp -d)"
export GNUPGHOME
# shellcheck disable=SC2317  # called by the trap
cleanup() {
    gpgconf --kill all 2> /dev/null || true
    rm -rf "$GNUPGHOME"
}
trap cleanup EXIT

if [[ -n "${KERNEL_KEYRING:-}" ]]; then
    if ! gpg --batch --quiet --import "$KERNEL_KEYRING" 2> "$GNUPGHOME/import.log"; then
        cat "$GNUPGHOME/import.log" >&2
        log_error "Could not import the keyring $KERNEL_KEYRING"
        exit 1
    fi
else
    # Carry on when one key fails to arrive: the other may be the signer.  If neither does, verification fails below.
    if ! gpg --batch --auto-key-locate clear,wkd,nodefault --locate-keys torvalds@kernel.org gregkh@kernel.org \
            > /dev/null 2> "$GNUPGHOME/import.log"; then
        cat "$GNUPGHOME/import.log" >&2
        log_warn "Fetching the kernel.org signing keys over WKD failed for at least one key"
    fi
fi

log_info "Verifying $tarball against $sig"
declare -a pipe_status
set +e
"${decompress[@]}" "$tarball" | gpg --batch --status-fd 3 --verify "$sig" - 3> "$GNUPGHOME/status" 2> "$GNUPGHOME/verify.log"
pipe_status=("${PIPESTATUS[@]}")
set -e

# 141 is SIGPIPE: gpg stopped reading early, its own failure is reported below
if [[ ${pipe_status[0]} -ne 0 && ${pipe_status[0]} -ne 141 ]]; then
    cat "$GNUPGHOME/verify.log" >&2
    log_error "Could not decompress $tarball with ${decompress[0]} (exit ${pipe_status[0]}), it is damaged or not xz"
    log_error "Remove it and run again to download it afresh: rm '$tarball'"
    exit 1
fi

# VALIDSIG <signing key fpr> <date> ... <primary key fpr>.  Signatures from revoked keys don't count.
declare -a revoked=() fields
declare signer=''
while read -r -a fields; do
    case "${fields[1]:-}" in
        REVKEYSIG) revoked+=("${fields[2]}") ;;
        VALIDSIG)
            for keyid in ${revoked[@]+"${revoked[@]}"}; do
                [[ "${fields[2]}" == *"$keyid" ]] && continue 2
            done
            for allowed in "${signers[@]}"; do
                if [[ "${fields[-1]}" == "${allowed^^}" ]]; then
                    signer="${fields[-1]}"
                    break 2
                fi
            done
            ;;
    esac
done < "$GNUPGHOME/status"

if [[ -z "$signer" ]]; then
    cat "$GNUPGHOME/verify.log" >&2
    log_error "No good signature from an allowed key (${signers[*]}) on $tarball"
    log_error "The tarball or the signature is wrong.  Check, then remove them to download both afresh:"
    log_error "  rm '$tarball' '$sig'"
    exit 1
fi

declare name
name="$(gpg --batch --with-colons --list-keys "$signer" | awk -F: '$1 == "uid" { print $10; exit }')"
log_info "Kernel source verified: $tarball signed by ${name:-unknown} ($signer)"
