#!/bin/bash

set -euo pipefail

# shellcheck source=../lib.sh
source "$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )/../lib.sh"

# The build container renders the PKGBUILD and downloads its sources itself
log_info "Arch Linux: nothing to download before the build"
