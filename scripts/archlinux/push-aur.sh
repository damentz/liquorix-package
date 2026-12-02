#!/bin/bash

# Commit a built linux-lqx PKGBUILD to the AUR.  The push is never forced, and running it again after a success
# makes no second commit.
#
#     push-aur.sh DIR
#
# DIR holds the PKGBUILD, .SRCINFO and linux-lqx.install of the build (artifacts/archlinux/latest/aur).
#
#     AUR_REMOTE       default ssh://aur@aur.archlinux.org/linux-lqx.git
#     GIT_SSH_COMMAND  the key and known_hosts for it
#     DRY_RUN=true     do everything except the push

set -euo pipefail

# shellcheck source=env.sh
source "$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )/env.sh"
# shellcheck source=../lib.sh
source "$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )/../lib.sh"

declare src=${1:-}
declare aur=${AUR_REMOTE:-ssh://aur@aur.archlinux.org/$package_name.git}
declare -a files=(PKGBUILD .SRCINFO "$package_name.install")

if [[ -z "$src" ]]; then
    sed -n '3,12p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2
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

declare published order
published=$(git show HEAD:.SRCINFO 2> /dev/null | srcinfo_version) || published=''

cp "${files[@]/#/$src/}" .
cp "$dir_pkg/gitignore" .gitignore
git add -A

if [[ -z "$(git status --porcelain)" ]]; then
    log_info "$version is already on the AUR"
else
    if [[ -n "$published" ]]; then
        # Compared as numbers, the way pacman does
        order=$("$dir_scripts/pkgver.sh" cmp "$version" "$published") || exit 1
        if [[ "$order" == -1 ]]; then
            log_error "The AUR has $published, refusing to go back to $version"
            exit 1
        fi
        if [[ "$order" == 0 ]]; then
            log_error "The AUR has $version already, with other content.  A version is published once:" \
                "build again with a higher package release."
            git diff --cached --stat >&2
            exit 1
        fi
    fi
    GIT_AUTHOR_NAME="${package_maintainer% <*}" GIT_AUTHOR_EMAIL=$(grep -Po '<\K[^>]+' <<< "$package_maintainer") \
    GIT_COMMITTER_NAME="${package_maintainer% <*}" GIT_COMMITTER_EMAIL=$(grep -Po '<\K[^>]+' <<< "$package_maintainer") \
        git commit -q -m "$version"
    log_info "Committed $version on top of ${published:-nothing}"
    git show --stat --format='%h %an <%ae>: %s' HEAD
fi

declare head
head=$(git rev-parse --short HEAD)
if [[ "${DRY_RUN:-}" == true ]]; then
    log_info "DRY_RUN: would push $head ($version) to master of $aur"
    exit 0
fi

git push "$aur" HEAD:master
log_info "$head ($version) is on master of $aur"
