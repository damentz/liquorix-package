#!/bin/bash
# Checks scripts/verify-kernel-source.sh against a small tarball signed with throwaway keys, offline.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
fail=0
expect() { if [[ "$2" == "$3" ]]; then echo "ok   $1"; else echo "FAIL $1: want '$2', got '$3'" >&2; fail=1; fi; }

if ! command -v gpg > /dev/null; then
    echo "skip test-verify-kernel-source: gpg is not installed"
    exit 0
fi

script=$PWD/scripts/verify-kernel-source.sh
tmp=$(mktemp -d)
export GNUPGHOME="$tmp/gnupg"
mkdir -m 700 "$GNUPGHOME"
trap 'gpgconf --kill all 2> /dev/null || true; rm -rf "$tmp"' EXIT

# A allowed, B a real key that isn't allowed, C a key missing from the keyring
for k in a b c; do
    gpg --batch --quiet --passphrase '' --quick-generate-key "Test $k <$k@test.invalid>" ed25519 sign never 2> /dev/null
done
fpr() { gpg --with-colons --list-keys "$1@test.invalid" 2> /dev/null | awk -F: '$1 == "fpr" { print $10; exit }'; }
fpr_a=$(fpr a) fpr_b=$(fpr b) fpr_c=$(fpr c)
gpg --export "$fpr_a" "$fpr_b" > "$tmp/keyring.gpg"

# The "kernel": a tar compressed with xz, its signature over the uncompressed tar
mkdir -p "$tmp/src/linux-1.2" "$tmp/sigs"
echo 'VERSION = 1' > "$tmp/src/linux-1.2/Makefile"
tar -C "$tmp/src" -cf "$tmp/src/linux-1.2.tar" linux-1.2
xz -k "$tmp/src/linux-1.2.tar"
gpg --batch --yes --quiet --local-user "$fpr_a" --detach-sign -o "$tmp/sigs/a.sign" "$tmp/src/linux-1.2.tar"
gpg --batch --yes --quiet --local-user "$fpr_b" --detach-sign -o "$tmp/sigs/b.sign" "$tmp/src/linux-1.2.tar"
gpg --batch --yes --quiet --local-user "$fpr_a" --local-user "$fpr_c" --detach-sign -o "$tmp/sigs/a+c.sign" \
    "$tmp/src/linux-1.2.tar"
expect "signature from A and C holds two signatures" 2 \
    "$(gpg --list-packets "$tmp/sigs/a+c.sign" 2> /dev/null | grep -c '^:signature packet')"
# A complete signed message from A over other data, offered as the detached signature
echo 'other data' | gpg --batch --quiet --local-user "$fpr_a" --sign -o "$tmp/sigs/inline.sign"

# Usage: run <signature> [tarball] [extra env...].  Copies the tarball into a fresh directory without a .tar.sign,
# so the script has to "download" it, and prints the exit status; the output goes to $tmp/log.
run() {
    local sig="$1" tarball="${2:-$tmp/src/linux-1.2.tar.xz}"
    rm -rf "$tmp/work" && mkdir "$tmp/work" && cp "$tarball" "$tmp/work/linux-liquorix_1.2.orig.tar.xz"
    env KERNEL_KEYRING="$tmp/keyring.gpg" KERNEL_SIGNERS="$fpr_a" KERNEL_SIGN_URL="file://$tmp/sigs/$sig" "${@:3}" \
        "$script" "$tmp/work/linux-liquorix_1.2.orig.tar.xz" 1.2 > "$tmp/log" 2>&1 && echo 0 || echo "$?"
}

expect "allowed signer passes" 0 "$(run a.sign)"
expect "names the signer" 1 "$(grep -c "^\[INFO \] Kernel source verified: .*Test a <a@test.invalid> ($fpr_a)" "$tmp/log")"
expect "signature downloaded beside the tarball" 1 "$(find "$tmp/work" -name linux-1.2.tar.sign | wc -l)"
expect "no partial signature left" 0 "$(find "$tmp/work" -name '*.part' | wc -l)"
expect "lowercase allow-list entry passes" 0 "$(run a.sign '' KERNEL_SIGNERS="${fpr_a,,}")"

expect "signature from a key not allowed fails" 1 "$(run b.sign)"
expect "says no allowed signature" 1 "$(grep -c '^\[ERROR\] No good signature from an allowed key' "$tmp/log")"
expect "signer added to the allow-list passes" 0 "$(run b.sign '' KERNEL_SIGNERS="$fpr_a $fpr_b")"
expect "allowed plus unknown signer passes" 0 "$(run a+c.sign)"
expect "complete signed message as signature fails" 1 "$(run inline.sign)"
expect "missing signature fails" 1 "$(run missing.sign)"
expect "says the download failed" 1 "$(grep -c '^\[ERROR\] Could not download the kernel signature' "$tmp/log")"
expect "keyring without the signer fails" 1 "$(run a.sign '' KERNEL_KEYRING=/dev/null)"
expect "empty allow-list fails" 1 "$(run a.sign '' KERNEL_SIGNERS=' ')"

# Without KERNEL_KEYRING the keys are fetched one file per key, named by the last 16 digits of the fingerprint
mkdir "$tmp/keys"
gpg --armor --export "$fpr_a" > "$tmp/keys/${fpr_a: -16}.asc"
gpg --armor --export "$fpr_b" > "$tmp/keys/${fpr_c: -16}.asc"
expect "fetched key passes" 0 "$(run a.sign '' KERNEL_KEYRING= KERNEL_KEYS_URL="file://$tmp/keys")"
expect "says how many keys arrived" 1 "$(grep -c '^\[INFO \] Imported 1 of 1 kernel signing keys' "$tmp/log")"
expect "one missing key of two still passes" 0 \
    "$(run a.sign '' KERNEL_KEYRING= KERNEL_KEYS_URL="file://$tmp/keys" KERNEL_SIGNERS="$fpr_a $fpr_b")"
expect "and warns about it" 1 "$(grep -c "^\[WARN \] Could not download the kernel signing key $fpr_b" "$tmp/log")"
expect "no key arriving fails" 1 "$(run a.sign '' KERNEL_KEYRING= KERNEL_KEYS_URL="file://$tmp/nowhere")"
expect "a file holding another key fails" 1 \
    "$(run a.sign '' KERNEL_KEYRING= KERNEL_KEYS_URL="file://$tmp/keys" KERNEL_SIGNERS="$fpr_c")"
expect "and says so" 1 "$(grep -c "does not hold the key $fpr_c" "$tmp/log")"
fetch=$PWD/scripts/fetch-kernel-keys.sh
expect "fetching nothing fails" 1 "$(GNUPGHOME="$tmp/empty" KERNEL_KEYS_URL="file://$tmp/nowhere" "$fetch" "$fpr_a" \
    > /dev/null 2>&1 && echo 0 || echo "$?")"
expect "a bad fingerprint is refused" 2 "$("$fetch" 1234 > /dev/null 2>&1 && echo 0 || echo "$?")"

# Changed after signing: same name, other content
mkdir -p "$tmp/evil/linux-1.2"
echo 'VERSION = 2' > "$tmp/evil/linux-1.2/Makefile"
tar -C "$tmp/evil" -cJf "$tmp/evil/linux-1.2.tar.xz" linux-1.2
expect "modified tarball fails" 1 "$(run a.sign "$tmp/evil/linux-1.2.tar.xz")"
expect "keeps the tarball for inspection" 1 "$(find "$tmp/work" -name 'linux-liquorix_1.2.orig.tar.xz' | wc -l)"
expect "says what to remove" 1 "$(grep -c "rm '$tmp/work/linux-liquorix_1.2.orig.tar.xz'" "$tmp/log")"

head -c "$(( $(wc -c < "$tmp/src/linux-1.2.tar.xz") / 2 ))" "$tmp/src/linux-1.2.tar.xz" > "$tmp/evil/truncated.tar.xz"
expect "truncated tarball fails" 1 "$(run a.sign "$tmp/evil/truncated.tar.xz")"
expect "says decompression failed" 1 "$(grep -c '^\[ERROR\] Could not decompress' "$tmp/log")"

# A signature already beside the tarball is used as is
run a.sign > /dev/null
expect "existing signature is not downloaded again" 0 "$(cd "$tmp/work" && \
    env KERNEL_KEYRING="$tmp/keyring.gpg" KERNEL_SIGNERS="$fpr_a" KERNEL_SIGN_URL="file://$tmp/sigs/missing.sign" \
    "$script" linux-liquorix_1.2.orig.tar.xz 1.2 > "$tmp/log" 2>&1 && echo 0 || echo "$?")"

# Hosts without xz decompress with python3, hosts with neither fail
mkdir "$tmp/bin"
for c in awk cat curl dirname env gpg gpgconf mktemp mv python3 readlink rm; do
    ln -s "$(command -v "$c")" "$tmp/bin/$c"
done
expect "python3 fallback passes" 0 "$(run a.sign '' PATH="$tmp/bin")"
expect "python3 fallback rejects a modified tarball" 1 "$(run a.sign "$tmp/evil/linux-1.2.tar.xz" PATH="$tmp/bin")"
rm "$tmp/bin/python3"
expect "no decompressor fails" 1 "$(run a.sign '' PATH="$tmp/bin")"
expect "says no decompressor" 1 "$(grep -c '^\[ERROR\] Neither xz nor python3' "$tmp/log")"

# Revoke A with the certificate gpg made at key generation
sed 's/^:-----BEGIN/-----BEGIN/' "$GNUPGHOME/openpgp-revocs.d/$fpr_a.rev" | gpg --batch --quiet --import 2> /dev/null
gpg --export "$fpr_a" "$fpr_b" > "$tmp/keyring.gpg"
expect "signature from a revoked key fails" 1 "$(run a.sign)"

expect "bad series fails" 2 "$("$script" "$tmp/src/linux-1.2.tar.xz" 1.2.3 > /dev/null 2>&1 && echo 0 || echo "$?")"

exit "$fail"
