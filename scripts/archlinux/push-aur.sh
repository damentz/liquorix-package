#!/bin/bash

# Commit a built linux-lqx PKGBUILD to the AUR, then fast-forward the GitHub mirror to the same commit.  The AUR is
# the source of truth; neither remote is ever forced.  Running it again after a success, or after only the AUR push
# went through, finishes the job without a second commit.
#
#     push-aur.sh DIR
#
# DIR holds the PKGBUILD, .SRCINFO and linux-lqx.install of the build (artifacts/archlinux/latest/aur).
#
#     AUR_REMOTE       default ssh://aur@aur.archlinux.org/linux-lqx.git
#     GITHUB_REMOTE    default git@github.com:damentz/linux-lqx.git
#     GIT_SSH_COMMAND  the key and known_hosts for both
#     DRY_RUN=true     do everything except the pushes

set -euo pipefail

# shellcheck source=env.sh
source "$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )/env.sh"
# shellcheck source=../lib.sh
source "$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )/../lib.sh"

declare src=${1:-}
declare aur=${AUR_REMOTE:-ssh://aur@aur.archlinux.org/$package_name.git}
declare github=${GITHUB_REMOTE:-git@github.com:damentz/$package_name.git}
declare -a files=(PKGBUILD .SRCINFO "$package_name.install")

if [[ -z "$src" ]]; then
    sed -n '3,15p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2
    exit 2
fi
for file in "${files[@]}"; do
    if [[ ! -f "$src/$file" ]]; then
        log_error "No $file in $src"
        exit 1
    fi
done
src=$(cd "$src" && pwd)

# Usage: srcinfo_version < .SRCINFO.  Prints pkgver-pkgrel
srcinfo_version() {
    local srcinfo pkgver pkgrel
    srcinfo=$(cat)
    pkgver=$(grep -Po '^\tpkgver = \K.*' <<< "$srcinfo" || true)
    pkgrel=$(grep -Po '^\tpkgrel = \K.*' <<< "$srcinfo" || true)
    [[ -n "$pkgver" && -n "$pkgrel" ]] && echo "$pkgver-$pkgrel"
}

declare version
version=$(srcinfo_version < "$src/.SRCINFO") || {
    log_error "No pkgver and pkgrel in $src/.SRCINFO"
    exit 1
}
if [[ "$(grep -Po '^pkgver=\K.*' "$src/PKGBUILD")-$(grep -Po '^pkgrel=\K.*' "$src/PKGBUILD")" != "$version" ]]; then
    log_error "$src/PKGBUILD is not the one $src/.SRCINFO was made from ($version)"
    exit 1
fi

declare tmp
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

log_info "Cloning $aur"
git clone -q --branch master "$aur" "$tmp/repo"
cd "$tmp/repo"

declare published
published=$(git show HEAD:.SRCINFO 2> /dev/null | srcinfo_version) || published=''

cp "${files[@]/#/$src/}" .
cp "$dir_pkg/gitignore" .gitignore
git add -A

if [[ -z "$(git status --porcelain)" ]]; then
    log_info "$version is already on the AUR"
else
    if [[ -n "$published" && "$version" != "$published" &&
          "$(printf '%s\n' "$version" "$published" | sort -V | head -n1)" == "$version" ]]; then
        log_error "The AUR has $published, refusing to go back to $version"
        exit 1
    fi
    if [[ "$version" == "$published" ]]; then
        log_warn "The AUR has $version already, committing the changed files without a new version"
    fi
    GIT_AUTHOR_NAME="${package_maintainer% <*}" GIT_AUTHOR_EMAIL=$(grep -Po '<\K[^>]+' <<< "$package_maintainer") \
    GIT_COMMITTER_NAME="${package_maintainer% <*}" GIT_COMMITTER_EMAIL=$(grep -Po '<\K[^>]+' <<< "$package_maintainer") \
        git commit -q -m "$version"
    log_info "Committed $version on top of ${published:-nothing}"
    git show --stat --format='%h %an <%ae>: %s' HEAD
fi

# Checked before pushing anything, so a mirror that went its own way stops the push to both
log_info "Fetching $github"
git fetch -q "$github" master
if ! git merge-base --is-ancestor FETCH_HEAD HEAD; then
    log_error "$github master ($(git rev-parse --short FETCH_HEAD)) is not in the AUR's history, the two diverged." \
        "Bring them back together by hand, this never forces a push."
    exit 1
fi

declare head
head=$(git rev-parse --short HEAD)
if [[ "${DRY_RUN:-}" == true ]]; then
    log_info "DRY_RUN: would push $head ($version) to master of $aur and $github"
    exit 0
fi

git push "$aur" HEAD:master
git push "$github" HEAD:master
log_info "$head ($version) is on master of $aur and $github"
