#!/bin/bash

set -euo pipefail

# shellcheck source=env.sh
source "$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )/env.sh"
# shellcheck source=../lib.sh
source "$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )/../lib.sh"

declare arch=${1:-}
declare distro=${2:-}
declare release=${3:-}

require_build_args "$arch" "$distro" "$release"

declare release_string
release_string="$(image_name "$arch" "$distro" "$release")"

# A new Ubuntu development release has no Docker Hub image at first; start
# from the newest released one and upgrade it to the target release.
declare base_tag="$release"
if [[ "$distro" == 'ubuntu' ]] && ! image_exists "$release_string" &&
    ! docker buildx imagetools inspect "$arch/$distro:$release" > /dev/null 2>&1; then
    base_tag='rolling'
    log_warn "$release_string: No $arch/$distro:$release image, building from $arch/$distro:$base_tag"
fi

bootstrap_image "$release_string" \
    'apt-get update && \
     apt-get dist-upgrade -y && \
     apt-get clean && \
     rm -rf /var/lib/apt/lists' \
    "$dir_scripts/Dockerfile" \
    --build-arg ARCH="$arch" \
    --build-arg DISTRO="$distro" \
    --build-arg RELEASE="$release" \
    --build-arg BASE_TAG="$base_tag"
