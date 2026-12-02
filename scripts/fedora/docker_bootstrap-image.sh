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

bootstrap_image "$release_string" \
    'sudo dnf -y update && \
     sudo dnf clean all && \
     sudo rm -rf /var/cache/dnf' \
    "$dir_scripts/Dockerfile" \
    --build-arg ARCH="$arch" \
    --build-arg DISTRO="$distro" \
    --build-arg RELEASE="$release"
