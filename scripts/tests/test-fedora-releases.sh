#!/bin/bash
# Checks scripts/fedora/releases.sh parses Bodhi and RELEASES_FEDORA overrides it.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
fail=0
expect() { if [[ "$2" == "$3" ]]; then echo "ok   $1"; else echo "FAIL $1: want '$2', got '$3'" >&2; fail=1; fi; }

export BODHI_JSON="$PWD/fixtures/bodhi-releases.json"
expect "all releases"     "43 44 45 46" "$(../fedora/releases.sh | xargs)"
expect "current releases" "43 44"       "$(../fedora/releases.sh current | xargs)"
expect "no match fails"   "failed"      "$(../fedora/releases.sh archived 2>/dev/null || echo failed)"

# Live path with curl stubbed: Bodhi is always asked, the cache only answers when it's down
cache_home=$(mktemp -d)
trap 'rm -rf "$cache_home"' EXIT
cache="$cache_home/liquorix-package/bodhi-releases.json"
live() { env -u BODHI_JSON XDG_CACHE_HOME="$1" ../fedora/releases.sh current 2>/dev/null; }
asked() { if [[ -e "$called" ]]; then rm "$called"; echo yes; else echo no; fi; }
export fixture="$BODHI_JSON" called="$cache_home/called"
# shellcheck disable=SC2317,SC2329  # called by releases.sh through export -f
curl() { : > "$called"; [[ -n "$fixture" ]] && cat "$fixture"; }
export -f curl
expect "live response"           "43 44"  "$(live "$cache_home" | xargs)"
expect "no cache asks Bodhi"     "yes"    "$(asked)"
sed 's/"version": "43"/"version": "42"/' "$fixture" > "$cache"
expect "cache ignored when up"   "43 44"  "$(live "$cache_home" | xargs)"
expect "cached asks Bodhi"       "yes"    "$(asked)"
expect "live response is cached" "0"      "$(grep -c '"version": "42"' "$cache")"
fixture=''
expect "cache when down"         "43 44"  "$(live "$cache_home" | xargs)"
expect "down asks Bodhi"         "yes"    "$(asked)"
expect "down, no cache"          "failed" "$(live "$cache_home/empty" || echo failed)"
unset -f curl

# shellcheck source=../lib.sh
source ../lib.sh
# shellcheck source=../fedora/env.sh
source ../fedora/env.sh
expect "fedora_releases detects" "43 44 45 46" "$(fedora_releases | xargs)"
expect "RELEASES_FEDORA overrides" "44" "$(RELEASES_FEDORA=44 fedora_releases | xargs)"

# End-of-life trees go, anything else stays (fixture: 43 is the oldest supported release)
repo="$cache_home/repo"
mkdir -p "$repo"/{41,42,43,46,47}/x86_64 "$repo/keep"
touch "$repo/liquorix.repo"
RELEASES_FEDORA=46 ../fedora/repo_prune-eol.sh "$repo" > /dev/null
expect "prune removes end-of-life" "43 46 47 keep liquorix.repo" "$(cd "$repo" && echo *)"
mkdir "$repo/42"
BODHI_JSON=/nonexistent ../fedora/repo_prune-eol.sh "$repo" 2>/dev/null
expect "prune without Bodhi keeps all" "42 43 46 47 keep liquorix.repo" "$(cd "$repo" && echo *)"
exit $fail
