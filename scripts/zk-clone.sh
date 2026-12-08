#!/bin/bash

# Clone just enough of zen-kernel to cut the next Liquorix release of a series and upload its assets: the series'
# main branch and release tags with recent history and no file contents (git fetches those as needed), plus the
# mainline release (from the GitHub mirror) that the assets' patch starts from, which zen-kernel has no tag for.
#
#     zk-clone.sh <directory> [X.Y/main]     (default: the newest X.Y/main)

set -euo pipefail

# shellcheck source=lib.sh
source "$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )/lib.sh"

declare dir=${1:?Usage: zk-clone.sh <directory> [X.Y/main]}
declare repo=${ZEN_KERNEL_REPO:-https://github.com/zen-kernel/zen-kernel.git}
declare linux=${LINUX_REPO:-https://github.com/torvalds/linux.git}

git init -q "$dir"
cd "$dir"
git remote add origin "$repo"

declare main series
main=$(zk_main_branch "${2:-}")
series=${main%/main}

# A series is released for a few months, so its last release tag and main branch meet well within the history kept
declare since
since=$(date -ud '6 months ago' +%F)
log_info "Fetching $main and the v$series.* tags from $repo, history since $since"
git fetch -q --no-tags --filter=blob:none --shallow-since="$since" origin \
    "+refs/heads/$main:refs/remotes/origin/$main" "refs/tags/v$series.*:refs/tags/v$series.*"

log_info "Fetching v$series from $linux"
git fetch -q --no-tags --filter=blob:none --depth=1 "$linux" "refs/tags/v$series:refs/tags/v$series"

git checkout -q --detach "origin/$main"
