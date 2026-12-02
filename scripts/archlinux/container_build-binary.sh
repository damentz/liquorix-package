#!/bin/bash

set -euo pipefail

# shellcheck source=env.sh
source "$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )/env.sh"
# shellcheck source=../lib.sh
source "$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )/../lib.sh"

declare arch=${1:-}
declare distro=${2:-}
declare release=${3:-}

declare dir_artifacts="$dir_artifacts/$distro/$release"

require_build_args "$arch" "$distro" "$release"

log_info "Preparing build directory: $dir_build"
sudo mkdir -vp "$dir_build"
sudo chown -R "$build_user":"$build_user" "$dir_build"
cd "$dir_build" || exit

# The PKGBUILD downloads these too.  Fetched here under the names makepkg gives them, it finds them and doesn't
# download them again, and their checksums go into the PKGBUILD.  makepkg then checks the kernel's signature.
declare kernel_tarball="linux-$version_kernel.tar.xz"
declare lqx_tarball="$version_package.tar.gz"
log_info "Downloading $kernel_tarball and $lqx_tarball"
# shellcheck disable=SC2154  # assigned in env.sh via eval
curl -fL --retry 3 -o "$kernel_tarball" \
    "https://cdn.kernel.org/pub/linux/kernel/v$version_major.x/$kernel_tarball"
curl -fL --retry 3 -o "$lqx_tarball" \
    "https://github.com/damentz/liquorix-package/archive/$lqx_tarball" || {
    log_error "No $lqx_tarball from GitHub, tag $version_package is not on GitHub"
    exit 1
}

# The version comes from this tree, the patch and config from the archive: they must be the same release
"$dir_scripts/check-tag-archive.sh" "$lqx_tarball"

cp -v "$dir_pkg/$package_name.install" .
"$dir_scripts/render-pkgbuild.sh" --pkgrel "${PKGREL:-1}" \
    --sha512-kernel "$(sha512sum "$kernel_tarball" | cut -d' ' -f1)" \
    --sha512-lqx "$(sha512sum "$lqx_tarball" | cut -d' ' -f1)" > PKGBUILD
makepkg --printsrcinfo > .SRCINFO
log_info "Rendered $package_name $(grep -Po '^\tpkgver = \K.*' .SRCINFO)-$(grep -Po '^\tpkgrel = \K.*' .SRCINFO)"

# A custom build merges zen-kernel branches into the release and renames the package
if [[ -n "${FEATURE_BRANCHES:-}" ]]; then
    "$dir_scripts/merge-branches.sh"
fi

log_info "Building binary package for $release"
export PACKAGER="$package_maintainer"

$schedtool makepkg -s
for pkg in ./*.pkg.tar.zst; do
    gpg --detach-sign --use-agent --no-armor "$pkg" || log_warn "GPG signing failed for ${pkg##*/}, skipping"
done

sudo mkdir -vp "$dir_artifacts"
sudo chown -R "$build_user":"$build_user" "$dir_artifacts"
cp -arv "$dir_build/"*.pkg.tar* "$dir_artifacts/"

cd "$dir_artifacts" || exit
# The job archives the packages of a custom build, they don't go into the repository
if [[ -z "${FEATURE_BRANCHES:-}" ]]; then
    log_info "Creating AUR repository"
    repo-add "$repo_file" ./*.pkg.tar.zst
    tar --remove-files -cf "$repo_name.tar" -- *.pkg.tar* *.db* *.files*

    # What push-aur.sh commits to the AUR once the repository is published
    mkdir -p aur
    cp -v "$dir_build/PKGBUILD" "$dir_build/.SRCINFO" "$dir_build/$package_name.install" aur/
fi

ls -ltrh
