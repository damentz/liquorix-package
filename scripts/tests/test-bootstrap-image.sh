#!/bin/bash
# Checks the docker commands scripts/*/docker_bootstrap-image.sh run, against a fake docker on PATH.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
fail=0
expect() { if [[ "$2" == "$3" ]]; then echo "ok   $1"; else echo "FAIL $1: want '$2', got '$3'" >&2; fail=1; fi; }

base=$PWD
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# The fake docker logs one line per call and answers from FAKE_IMAGE (present or missing), FAKE_HUB (whether Docker
# Hub has the base image) and FAKE_STATUS (the update container's exit status).
mkdir "$tmp/bin"
cat > "$tmp/bin/docker" <<'EOF'
#!/bin/bash
printf '%q ' "$@" | sed 's/ $//' >> "$FAKE_LOG"
echo >> "$FAKE_LOG"
case "$1 $2" in
    'image inspect') [[ "$FAKE_IMAGE" == present ]] ;;
    'buildx imagetools') [[ "$FAKE_HUB" == yes ]] ;;
    'run '*) echo cid ;;
    'wait '*) echo "$FAKE_STATUS" ;;
    *) exit 0 ;;
esac
EOF
chmod +x "$tmp/bin/docker"

# Usage: run <distro> <release> <image> <hub> <status>.  Prints the script's exit status; docker calls go to $tmp/log
run() {
    : > "$tmp/log"
    PATH="$tmp/bin:$PATH" FAKE_LOG="$tmp/log" FAKE_IMAGE="$3" FAKE_HUB="$4" FAKE_STATUS="$5" \
        "scripts/$1/docker_bootstrap-image.sh" amd64 "$1" "$2" > "$tmp/out" 2>&1 && echo 0 || echo "$?"
}
# The docker calls, with the update command of `run` cut off after `bash -c`
calls() { sed -E 's/( bash -c) .*/\1 .../' "$tmp/log"; }
# The update command passed to `docker run`
update() { grep '^run ' "$tmp/log" | sed -E 's/.* bash -c //'; }

build_args() {
    local distro=$1 dir=$2
    shift 2
    echo "buildx build --network=host --no-cache --progress=quiet -f $base/scripts/$dir/Dockerfile" \
        "-t liquorix_amd64/$distro/$release --pull=true --build-arg ARCH=amd64 --build-arg DISTRO=$distro" \
        "--build-arg RELEASE=$release" "$@" "$base/"
}

update_calls="image inspect liquorix_amd64/DISTRO/RELEASE
run --net=host -d liquorix_amd64/DISTRO/RELEASE bash -c ...
wait cid
commit -m Update\\ system\\ packages cid liquorix_amd64/DISTRO/RELEASE
container rm cid"
failed_calls="image inspect liquorix_amd64/DISTRO/RELEASE
run --net=host -d liquorix_amd64/DISTRO/RELEASE bash -c ...
wait cid
logs cid
container rm cid"

# Usage: check_update <distro> <dir> <release> <update command fragment> [image inspect calls before]
check_update() {
    local distro=$1 dir=$2 release=$3 fragment=$4 before=${5:-}
    local want

    want="${before}${update_calls//DISTRO/$distro}"
    expect "$distro: update succeeds" 0 "$(run "$dir" "$release" present no 0)"
    expect "$distro: update calls" "${want//RELEASE/$release}" "$(calls)"
    local has=no
    [[ "$(update)" == *"$fragment"* ]] && has=yes
    expect "$distro: update command has '$fragment'" yes "$has"

    want="${before}${failed_calls//DISTRO/$distro}"
    expect "$distro: failed update fails" 1 "$(run "$dir" "$release" present no 100)"
    expect "$distro: failed update is not committed" "${want//RELEASE/$release}" "$(calls)"
}

release=trixie
expect "debian: build succeeds" 0 "$(run debian $release missing no 0)"
expect "debian: build calls" "image inspect liquorix_amd64/debian/$release
$(build_args debian debian --build-arg BASE_TAG=$release)" "$(calls)"
check_update debian debian $release 'apt-get dist-upgrade -y'

# Ubuntu probes Docker Hub only when the image has to be built, and falls back to rolling when it has no image
release=noble
expect "ubuntu: build succeeds" 0 "$(run ubuntu $release missing yes 0)"
expect "ubuntu: build calls" "image inspect liquorix_amd64/ubuntu/$release
buildx imagetools inspect amd64/ubuntu:$release
image inspect liquorix_amd64/ubuntu/$release
$(build_args ubuntu debian --build-arg BASE_TAG=$release)" "$(calls)"
expect "ubuntu: rolling fallback succeeds" 0 "$(run ubuntu $release missing no 0)"
expect "ubuntu: rolling fallback calls" "image inspect liquorix_amd64/ubuntu/$release
buildx imagetools inspect amd64/ubuntu:$release
image inspect liquorix_amd64/ubuntu/$release
$(build_args ubuntu debian --build-arg BASE_TAG=rolling)" "$(calls)"
check_update ubuntu ubuntu $release 'apt-get dist-upgrade -y' "image inspect liquorix_amd64/ubuntu/$release
"

release=latest
expect "archlinux: build succeeds" 0 "$(run archlinux $release missing no 0)"
expect "archlinux: build calls" "image inspect liquorix_amd64/archlinux/$release
$(build_args archlinux archlinux)" "$(calls)"
expect "archlinux: BASE_IMAGE build succeeds" 0 \
    "$(BASE_IMAGE=mirror.example/archlinux:base-devel run archlinux $release missing no 0)"
expect "archlinux: BASE_IMAGE build calls" "image inspect liquorix_amd64/archlinux/$release
$(build_args archlinux archlinux --build-arg BASE_IMAGE=mirror.example/archlinux:base-devel)" "$(calls)"
check_update archlinux archlinux $release 'sudo pacman -Syu --noconfirm'

release=43
expect "fedora: build succeeds" 0 "$(run fedora $release missing no 0)"
expect "fedora: build calls" "image inspect liquorix_amd64/fedora/$release
$(build_args fedora fedora)" "$(calls)"
check_update fedora fedora $release 'sudo dnf -y update'

exit "$fail"
