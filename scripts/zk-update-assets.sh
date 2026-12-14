#!/bin/bash

# Upload the assets of a Liquorix release to its GitHub release on zen-kernel, in a zen-kernel checkout: the diff
# from the mainline release to the tag as vX.Y.Z-lqxN.patch.xz, and its signature.  The release is created, or its
# assets are replaced when it already exists.  The files are written to $ZK_ASSET_DIR (default: ..), and the patch
# is signed with $ZK_GPG_KEY, or else gpg's default key.
#
#     zk-update-assets.sh [-n] [vX.Y.Z-lqxN]     (default: the tag at HEAD; -n: write and sign, don't upload)

set -euo pipefail

# shellcheck source=lib.sh
source "$( dirname "$( readlink -f "${BASH_SOURCE[0]}" )" )/lib.sh"

declare -i dry_run=0
if [[ "${1:-}" == "-n" ]]; then
    dry_run=1
    shift
fi

declare tag=${1:-}
if [[ -z "$tag" ]] && ! tag=$(git describe --exact-match --tags --match 'v*-lqx*' HEAD 2> /dev/null); then
    log_error "No lqx tag at HEAD, name one"
    exit 1
fi
if [[ ! "$tag" =~ ^v([0-9]+\.[0-9]+)\.[0-9]+-lqx[0-9]+$ ]]; then
    log_error "'$tag' is not a vX.Y.Z-lqxN tag"
    exit 1
fi
declare base="v${BASH_REMATCH[1]}"
for ref in "$tag" "$base"; do
    if ! git rev-parse -q --verify "refs/tags/$ref" > /dev/null; then
        log_error "There is no tag $ref here"
        exit 1
    fi
done

declare dir=${ZK_ASSET_DIR:-..}
declare patch="$dir/$tag.patch.xz"
mkdir -p "$dir"
git diff "$base" "$tag" | xz -9 > "$patch"
rm -f "$patch.sig"
gpg ${ZK_GPG_KEY:+--local-user "$ZK_GPG_KEY"} --output "$patch.sig" --detach-sign "$patch"
log_info "Wrote and signed $patch"

if (( dry_run )); then
    log_info "Dry run, not uploading the assets of $tag"
    exit 0
fi

declare repo=zen-kernel/zen-kernel
if gh release view "$tag" --repo "$repo" > /dev/null 2>&1; then
    log_info "Replacing the assets of the release $tag"
    gh release upload "$tag" "$patch" "$patch.sig" --repo "$repo" --clobber
else
    log_info "Creating the release $tag"
    gh release create "$tag" "$patch" "$patch.sig" \
        --repo "$repo" \
        --target "$(git rev-list -n1 "$tag")" \
        --title "$tag" \
        --notes "" \
        --latest=false
fi
