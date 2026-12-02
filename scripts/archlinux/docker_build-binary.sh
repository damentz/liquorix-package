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

log_debug "dir_base: $dir_base"

# shellcheck disable=SC2046
docker run --net='host' \
    --rm \
    --ulimit nofile=524288:524288 \
    -e FEATURE_BRANCHES \
    -e BUILD_NUMBER \
    -e PKGREL \
    $(gpg_docker_flags /home/builder) \
    -v "$dir_base":/liquorix-package \
    -t "liquorix_$arch/$distro/$release" \
    /liquorix-package/scripts/archlinux/container_build-binary.sh \
        "$arch" \
        "$distro" \
        "$release"
