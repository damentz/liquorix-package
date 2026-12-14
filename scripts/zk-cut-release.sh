#!/bin/bash

# Cut the next Liquorix release of a zen-kernel series, in a zen-kernel checkout whose origin is zen-kernel on GitHub.
# A stable release that is new on the series' main branch is cut as lqx1 on top of main.  Otherwise the newest lqx tag
# of that stable release is merged with main and cut as the next lqx number.  The Cut commit sets EXTRAVERSION, and
# only the signed tag vX.Y.Z-lqxN is pushed, never a branch.  HEAD is left detached at the tag.
#
#     zk-cut-release.sh [-n] [X.Y/main]     (default: the newest X.Y/main on origin; -n: don't push the tag)
#
# The tag is signed with $ZK_GPG_KEY, or else git's default key.

set -euo pipefail

# shellcheck source=lib.sh
source "$( dirname "$( readlink -f "${BASH_SOURCE[0]}" )" )/lib.sh"

declare -i dry_run=0
if [[ "${1:-}" == "-n" ]]; then
    dry_run=1
    shift
fi

if [[ ! -f "Makefile" ]] || ! git rev-parse --git-dir > /dev/null 2>&1; then
    log_error "Not in a Linux git checkout!"
    exit 1
fi
if ! git diff --quiet HEAD --; then
    log_error "The checkout has uncommitted changes"
    exit 1
fi

declare main series
main=$(zk_main_branch "${1:-}")
series=${main%/main}

log_info "Fetching $main and the v$series.* tags from origin"
git fetch -q --no-tags origin "+refs/heads/$main:refs/remotes/origin/$main" "refs/tags/v$series.*:refs/tags/v$series.*"

# The stable release on main, from its Makefile
declare version
version=$(git show "origin/$main:Makefile" | awk -F' = ' '
    $1 == "VERSION" { v = $2 } $1 == "PATCHLEVEL" { p = $2 } $1 == "SUBLEVEL" { s = $2 }
    END { print v "." p "." s }')
if [[ "$version" != "$series".* ]]; then
    log_error "The Makefile on $main is for $version, not $series"
    exit 1
fi

declare last
last=$(git tag -l "v$version-lqx*" | grep -P "^v\Q$version\E-lqx\d+$" | sort -V | tail -n1) || true

declare -i number=1
if [[ -z "$last" ]]; then
    log_info "Cutting the first release of $version on top of $main"
    git checkout -q --detach "origin/$main"
else
    if git merge-base --is-ancestor "origin/$main" "$last"; then
        log_error "There is nothing new on $main since $last"
        exit 1
    fi
    number=$(( ${last##*-lqx} + 1 ))
    log_info "Merging $main into $last"
    git checkout -q --detach "$last"
    if ! git merge -q --no-ff --log -m "Merge branch '$main' into $series/main-liquorix" "origin/$main"; then
        git merge --abort
        log_error "Merging $main into $last conflicts"
        exit 1
    fi
fi

declare tag="v$version-lqx$number"
sed -r -i "s/^EXTRAVERSION = .*/EXTRAVERSION = -lqx$number/" Makefile
git add Makefile
git commit -q -m "Cut $tag"
git tag -s ${ZK_GPG_KEY:+-u "$ZK_GPG_KEY"} "$tag" -m "Cut $tag"
log_info "Tagged $tag"

if (( dry_run )); then
    log_info "Dry run, not pushing $tag"
else
    git push -q origin "refs/tags/$tag"
    log_info "Pushed $tag"
fi
