#!/bin/bash

# Clone just enough of zen-kernel to cut the next Liquorix release of a series and upload its assets: the mainline
# release that the assets' patch starts from, which zen-kernel has no tag for, with its files (from the GitHub mirror,
# much faster than kernel.org), then the series' main branch and release tags with recent history and no file
# contents.  git fetches only the files that changed since mainline as needed.
#
#     zk-clone.sh <directory> [X.Y/main]     (default: the newest X.Y/main)

set -euo pipefail

# shellcheck source=lib.sh
source "$( dirname "$( readlink -f "${BASH_SOURCE[0]}" )" )/lib.sh"

declare dir=${1:?Usage: zk-clone.sh <directory> [X.Y/main]}
declare repo=${ZEN_KERNEL_REPO:-https://github.com/zen-kernel/zen-kernel.git}
declare linux=${LINUX_REPO:-https://github.com/torvalds/linux.git}

git init -q "$dir"
cd "$dir"
git remote add origin "$repo"

declare main series
main=$(zk_main_branch "${2:-}")
series=${main%/main}

# First, or git takes it for present: zen-kernel's history has the commit, without the files
log_info "Fetching v$series from $linux"
git fetch -q --no-tags --depth=1 "$linux" "refs/tags/v$series:refs/tags/v$series"

# A series is released for a few months, so its last release tag and main branch meet well within the history kept
declare since
since=$(date -ud '6 months ago' +%F)
log_info "Fetching $main and the v$series.* tags from $repo, history since $since"
git fetch -q --no-tags --filter=blob:none --shallow-since="$since" origin \
    "+refs/heads/$main:refs/remotes/origin/$main" "refs/tags/v$series.*:refs/tags/v$series.*"

git checkout -q --detach "origin/$main"
