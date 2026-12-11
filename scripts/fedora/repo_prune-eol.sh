#!/bin/bash
# Remove end-of-life Fedora release trees from the dnf repository, so their users get an error
# instead of a repository that quietly stopped updating.
#   repo_prune-eol.sh <repository path>
# Only trees older than the oldest release Bodhi lists are removed.  Releases only move forward,
# so a cached Bodhi response removes too little, never too much.  No response removes nothing.

set -euo pipefail

# shellcheck source=../lib.sh
source "$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )/../lib.sh"

declare repo=${1:?usage: repo_prune-eol.sh <repository path>}
declare supported oldest release

# Not fedora_releases: a RELEASES_FEDORA override says what to build, not what's supported
if ! supported=$("$( dirname "${BASH_SOURCE[0]}" )/releases.sh"); then
    log_warn "Can't list supported Fedora releases, not pruning $repo"
    exit 0
fi
oldest=$(head -n1 <<< "$supported")

for dir in "$repo"/*/; do
    release=$(basename "$dir")
    [[ "$release" =~ ^[0-9]+$ ]] || continue
    if (( release < oldest )); then
        log_info "Removing end-of-life Fedora $release from $repo"
        rm -rf "${dir%/}"
    fi
done
