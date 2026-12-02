#!/bin/bash

# Variables defined here are used by scripts that source this file
# shellcheck disable=SC2034

dir_script="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
package_name='linux-lqx'
package_maintainer="Steven Barrett <steven@liquorix.net>"

dir_base="${dir_script%/*/*}"
dir_package="$dir_base/linux-liquorix"
dir_build="/build"
dir_scripts="$dir_base/scripts/archlinux"
dir_artifacts="$dir_base/artifacts"
# The PKGBUILD template and the files that go beside it into the AUR repository
dir_pkg="$dir_scripts/pkg"

# Release Version strings come from the version module.
eval "$("$dir_base/scripts/version" -C "$dir_package" env)"
# shellcheck disable=SC2154  # assigned by eval above
version_package="${version_kernel}-${version_pkgrev}"
# The PKGBUILD's pkgver, e.g. 7.3.7.lqx1
# shellcheck disable=SC2154
version_arch="${version_upstream}.lqx${version_lqx}"

source_arch='amd64'
source_distro='archlinux'
source_release='latest'

repo_name="liquorix"
repo_file="$repo_name.db.tar.zst"

# Arch is a rolling release, one build serves it
releases=('latest')

# Now that we're sure this system is compatible with the bootstrap script, lets
# set all the variables needed to proceed.
build_user="builder"

schedtool='schedtool -D -n19 -e'
