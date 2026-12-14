#!/bin/bash

# Fetch a Liquorix release tag that was cut elsewhere (the CutZenRelease Jenkins job) into a zen-kernel checkout, so
# release.sh can package it.  The tag is taken from origin as it is there and its signature is checked, against
# $ZK_GPG_KEY when that is set.  A local tag of the same name that is another object, such as one cut here with
# zk-cut-release.sh -n, is replaced when it has the same files and refused otherwise.  Nothing is checked out.
#
#     zk-fetch-release.sh [vX.Y.Z-lqxN]     (default: the newest lqx tag of the newest X.Y/main on origin)

set -euo pipefail

# shellcheck source=lib.sh
source "$( dirname "$( readlink -f "${BASH_SOURCE[0]}" )" )/lib.sh"

if [[ ! -f "Makefile" ]] || ! git rev-parse --git-dir > /dev/null 2>&1; then
    log_error "Not in a Linux git checkout!"
    exit 1
fi

declare tag=${1:-}
if [[ -z "$tag" ]]; then
    declare main series
    main=$(zk_main_branch '')
    series=${main%/main}
    tag=$(git ls-remote --tags --refs origin "v$series.*-lqx*" | grep -Po "refs/tags/\Kv\Q$series\E\.\d+-lqx\d+$" \
        | sort -V | tail -n1) || true
    if [[ -z "$tag" ]]; then
        log_error "origin has no lqx tag for $series"
        exit 1
    fi
fi
if [[ ! "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+-lqx[0-9]+$ ]]; then
    log_error "'$tag' is not a vX.Y.Z-lqxN tag"
    exit 1
fi

log_info "Fetching $tag from origin"
if ! git fetch -q --no-tags origin "refs/tags/$tag"; then
    log_error "origin has no tag $tag"
    exit 1
fi
declare new
new=$(git rev-parse FETCH_HEAD)

# VALIDSIG carries the fingerprint of the key that signed, and last that of its primary key
declare status
if ! status=$(git verify-tag --raw "$new" 2>&1); then
    log_error "The signature of $tag on origin doesn't verify"
    exit 1
fi
if [[ -n "${ZK_GPG_KEY:-}" ]] && ! grep -qwF "$ZK_GPG_KEY" <<< "$(grep -F '[GNUPG:] VALIDSIG ' <<< "$status")"; then
    log_error "$tag on origin isn't signed with $ZK_GPG_KEY"
    exit 1
fi

declare old
old=$(git rev-parse -q --verify "refs/tags/$tag") || true
if [[ "$old" == "$new" ]]; then
    log_info "$tag is already the tag on origin"
    exit 0
fi
if [[ -n "$old" ]]; then
    if [[ "$(git rev-parse "$old^{tree}")" != "$(git rev-parse "$new^{tree}")" ]]; then
        log_error "The local tag $tag has other files than the one on origin, delete it first if it isn't needed"
        exit 1
    fi
    log_warn "Replacing the local tag $tag ($old), which has the same files as the one on origin"
fi
git update-ref "refs/tags/$tag" "$new" ${old:+"$old"}
log_info "$tag is now $(git rev-parse --short "$tag^{commit}"), as on origin"
