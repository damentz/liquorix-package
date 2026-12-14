#!/bin/bash
# Cut a liquorix-package release from a zen-kernel Liquorix tag.
#
# Usage: scripts/release.sh [options] [zen-tag]        e.g. scripts/release.sh v7.3.8-lqx1
#
# Without a zen tag it takes the newest Liquorix tag of this branch's series in the zen-kernel
# checkout (fetch the one Jenkins cut with zk-fetch-release.sh first), shows what it would do
# and asks before doing it.
#
#   -z, --zen-dir DIR   zen-kernel checkout (default: $ZEN_KERNEL_DIR, else ../zen-kernel)
#   -m, --message TEXT  changelog bullet; repeatable; a line starting with spaces is a
#                       sub-item under the previous bullet ("   - TEXT")
#   -e, --edit          open $EDITOR on the generated changelog entry before committing
#   -C, --repo DIR      liquorix-package checkout (default: the one holding this script)
#       --no-sign       unsigned tag, skip zen tag verification (tests only)
#       --no-push       stop after tagging, print the push command
#   -y, --yes           don't ask, neither before the release nor before the push
#   -n, --dry-run       print what would change, touch nothing
#   -h, --help          show this help
#
# Makes the three release commits (Update patch / Bump version / Update changelog), runs
# scripts/version check and make test, creates tag X.Y-R and pushes branch and tag
# atomically after one confirmation. A new kernel series is out of scope.
set -euo pipefail

dir_script="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$dir_script/lib.sh"

usage() { sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p}' "${BASH_SOURCE[0]}"; exit "${1:-2}"; }
die()   { log_error "$*"; exit 1; }

repo="${dir_script%/*}"
zen_dir="${ZEN_KERNEL_DIR:-}"
messages=()
edit=0 sign=1 push=ask dry_run=0 yes=0
zen_tag=''

while [[ $# -gt 0 ]]; do
    case "$1" in
        -z|--zen-dir) [[ $# -ge 2 ]] || usage; zen_dir="$2"; shift 2 ;;
        -m|--message) [[ $# -ge 2 ]] || usage; messages+=("$2"); shift 2 ;;
        -C|--repo)    [[ $# -ge 2 ]] || usage; repo="$2"; shift 2 ;;
        -e|--edit)    edit=1; shift ;;
        --no-sign)    sign=0; shift ;;
        --no-push)    push=no; shift ;;
        -y|--yes)     yes=1; [[ "$push" == no ]] || push=yes; shift ;;
        -n|--dry-run) dry_run=1; shift ;;
        -h|--help)    usage 0 ;;
        -*)           log_error "unknown option '$1'"; usage ;;
        *)            [[ -z "$zen_tag" ]] || usage; zen_tag="$1"; shift ;;
    esac
done

repo="$(cd "$repo" && git rev-parse --show-toplevel)" || die "not a git checkout: $repo"
[[ -n "$zen_dir" ]] || zen_dir="$repo/../zen-kernel"
[[ -d "$zen_dir" ]] || die "zen-kernel checkout not found at $zen_dir (use -z or ZEN_KERNEL_DIR)"
zen_dir="$(cd "$zen_dir" && pwd)"

tree="$repo/linux-liquorix"
debian="$tree/debian"
changelog="$debian/changelog"
defines="$debian/config/defines"
series="$debian/patches/series"
patch_dir="$debian/patches/zen"

lp()      { git -C "$repo" "$@"; }
zk()      { git -C "$zen_dir" "$@"; }
version() { "$dir_script/version" -C "$tree" "$@"; }

# 0. No zen tag given: take the newest Liquorix tag of this branch's series in zen-kernel, and show
# what would be done before doing it.
auto=0 preview=0
if [[ -z "$zen_tag" ]]; then
    auto=1
    (( dry_run || yes )) || preview=1
    eval "$(version env)"
    # shellcheck disable=SC2154  # version_kernel comes from 'version env'
    zen_tag="$(zk tag -l "v${version_kernel}.*" \
        | grep -E "^v${version_kernel//./\\.}\.(0|[1-9][0-9]*)-lqx[1-9][0-9]*$" | sort -V | tail -n1 || true)"
    [[ -n "$zen_tag" ]] \
        || die "no v${version_kernel}.Z-lqxN tag in $zen_dir; fetch the one Jenkins cut with zk-fetch-release.sh"
    log_info "No zen tag given, taking the newest in $zen_dir: $zen_tag"
fi

# 1. Parse the zen tag.
# Plain numbers only: a leading zero would end up in every package version, and lqx starts at 1
[[ "$zen_tag" =~ ^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)-lqx([1-9][0-9]*)$ ]] \
    || die "'$zen_tag' is not a Liquorix tag like v7.3.8-lqx1"
new_kernel="${BASH_REMATCH[1]}.${BASH_REMATCH[2]}"
new_sub="${BASH_REMATCH[3]}"
new_lqx="${BASH_REMATCH[4]}"
new_upstream="${new_kernel}.${new_sub}"
new_abiname="${new_sub}-${new_lqx}"

# 2. Preconditions in liquorix-package.
eval "$(version env)"
# shellcheck disable=SC2154  # version_* come from 'version env'
cur_kernel="$version_kernel" cur_upstream="$version_upstream" cur_lqx="$version_lqx" \
    cur_pkgrev="$version_pkgrev" cur_tag="$version_tag" cur_abiname="$version_abiname"
cur_sub="${cur_upstream##*.}"
new_pkgrev=$((cur_pkgrev + 1))
release_tag="${new_kernel}-${new_pkgrev}"
branch="${new_kernel}/master"

if [[ "$new_kernel" != "$cur_kernel" ]]; then
    die "$zen_tag is series $new_kernel but this branch packages $cur_kernel. A new series is" \
        "out of scope: it needs a config refresh, refreshed Debian patches, a new $branch" \
        "branch and a new GitHub default branch. Do those by hand."
fi
if [[ -n "$(lp status --porcelain --untracked-files=no)" ]]; then
    die "working tree of $repo has uncommitted changes"
fi
cur_branch="$(lp symbolic-ref --quiet --short HEAD || true)"
[[ "$cur_branch" == "$branch" ]] || die "current branch is '${cur_branch:-detached HEAD}', expected $branch"

log_info "Fetching origin"
lp fetch --quiet --no-tags origin || die "git fetch origin failed"
lp rev-parse --verify --quiet "refs/remotes/origin/$branch" >/dev/null || die "origin/$branch does not exist"
head="$(lp rev-parse HEAD)"
upstream_head="$(lp rev-parse "refs/remotes/origin/$branch")"
if [[ "$head" != "$upstream_head" ]]; then
    if lp merge-base --is-ancestor HEAD "origin/$branch"; then
        die "$branch is behind origin/$branch; run 'git -C $repo pull --ff-only' first"
    elif lp merge-base --is-ancestor "origin/$branch" HEAD; then
        die "$branch has unpushed commits ahead of origin/$branch; push or drop them first"
    else
        die "$branch and origin/$branch have diverged"
    fi
fi

if (( new_sub < cur_sub )) || (( new_sub == cur_sub && new_lqx <= cur_lqx )); then
    (( ! auto )) || die "$zen_tag, the newest tag in $zen_dir, is not newer than the current version" \
        "$cur_tag; fetch the one Jenkins cut with zk-fetch-release.sh, or name a tag"
    die "$zen_tag is not newer than the current version $cur_tag"
fi
if lp rev-parse --verify --quiet "refs/tags/$release_tag" >/dev/null; then
    die "tag $release_tag already exists locally"
fi
remote_tag="$(lp ls-remote --tags origin "refs/tags/$release_tag")" || die "git ls-remote origin failed"
[[ -z "$remote_tag" ]] || die "tag $release_tag already exists on origin"

# 3. Preconditions in zen-kernel.
for t in "v$new_kernel" "$zen_tag"; do
    zk rev-parse --verify --quiet "refs/tags/$t" >/dev/null \
        || die "tag $t not found in $zen_dir; try 'git -C $zen_dir fetch --tags origin'"
done
if (( sign )); then
    zk tag -v "$zen_tag" >/dev/null 2>&1 || die "'git tag -v $zen_tag' failed in $zen_dir"
fi

# Build the changelog entry before touching anything, so an empty entry or an aborted
# edit leaves the repo as it was.
trailer="$(grep -m1 -E '^ -- .+ <[^>]+>  ' "$changelog" || true)"
[[ "$trailer" =~ ^\ --\ (.+\ \<[^\>]+\>)\ \  ]] || die "no maintainer trailer in $changelog"
maintainer="${BASH_REMATCH[1]}"
if [[ -n "${SOURCE_DATE_EPOCH:-}" ]]; then
    release_date="$(LC_ALL=C date -R -d "@$SOURCE_DATE_EPOCH")"
else
    release_date="$(LC_ALL=C date -R)"
fi

bullets=()
for m in "${messages[@]}"; do
    if [[ "$m" =~ ^[[:space:]] ]]; then
        (( ${#bullets[@]} )) || die "-m '$m' is a sub-item but no bullet precedes it"
        m="${m#"${m%%[![:space:]]*}"}"
        m="${m#- }"
        bullets+=("   - $m")
    else
        bullets+=("  * $m")
    fi
done
if (( ${#messages[@]} == 0 )) && [[ "$new_sub" != "$cur_sub" ]]; then
    bullets+=("  * merge v$new_upstream")
fi
need_edit="$edit"
(( ${#bullets[@]} )) || need_edit=1
if (( need_edit && ! dry_run )) && [[ ! -t 0 || ! -t 1 ]]; then
    if (( ${#bullets[@]} == 0 )); then
        die "$zen_tag only bumps the lqx revision; describe it with -m (no terminal for an editor)"
    fi
    die "--edit needs a terminal"
fi

header="linux-liquorix (${release_tag}) unstable; urgency=medium"
entry_file="$(mktemp)"
patch_tmp="$(mktemp)"
trap 'rm -f "$entry_file" "$patch_tmp"' EXIT
{
    echo "$header"
    echo
    (( ${#bullets[@]} == 0 )) || printf '%s\n' "${bullets[@]}"
    echo "  * update version to ${new_upstream}-${new_lqx}"
    echo
    echo " -- ${maintainer}  ${release_date}"
} > "$entry_file"

tag_message() { sed '1s/ unstable; urgency=medium$//' "$entry_file"; }
push_cmd="git -C $repo push --atomic origin $branch $release_tag"

# 4. Generate the patch. Pin every option that changes the bytes: the committed patches
# are histogram diffs whose hunk headers come from the kernel's .gitattributes diff drivers
# (read from the tag, not the checkout, so the checked-out branch does not matter), and
# user config (noprefix, external drivers, colour) must not leak in.
zk --attr-source="$zen_tag" -c diff.noprefix=false -c diff.mnemonicPrefix=false -c core.quotePath=true \
    diff --no-color --no-ext-diff --no-textconv --find-renames --diff-algorithm=histogram \
    "v$new_kernel" "$zen_tag" > "$patch_tmp"
[[ -s "$patch_tmp" ]] || die "git diff v$new_kernel $zen_tag is empty"

patch_rel="linux-liquorix/debian/patches/zen/${zen_tag}.patch"
mapfile -t old_patches < <(cd "$repo" && git ls-files 'linux-liquorix/debian/patches/zen/v*.patch')
old_series_line="$(grep -m1 -E '^zen/v[0-9].*\.patch$' "$series" || true)"
[[ -n "$old_series_line" ]] || die "no zen patch entry in $series"

quote() { sed 's/^/  | /'; }
if (( dry_run || preview )); then
    echo "$( (( dry_run )) && echo 'Dry run' || echo 'Preview' ):" \
        "$cur_kernel-$cur_pkgrev ($cur_tag) -> $release_tag ($zen_tag) in $repo"
    echo
    echo "Commit 1: Update patch to $zen_tag"
    for p in "${old_patches[@]}"; do echo "  delete $p"; done
    echo "  write  $patch_rel ($(wc -l < "$patch_tmp") lines, $(wc -c < "$patch_tmp") bytes, git diff v$new_kernel $zen_tag)"
    echo "  series '$old_series_line' -> 'zen/${zen_tag}.patch'"
    echo "Commit 2: Bump version to ${new_upstream}-${new_lqx}"
    echo "  defines abiname: $cur_abiname -> $new_abiname"
    echo "Commit 3: Update changelog for $release_tag"
    quote < "$entry_file"
    (( ! need_edit )) || echo "  (the editor would open on this entry, with the zen commit list)"
    echo "Then: scripts/version check, make test"
    echo "Tag $release_tag ($( (( sign )) && echo signed || echo unsigned)), message:"
    tag_message | quote
    if [[ "$push" == no ]]; then echo "Push: not pushing; would print: $push_cmd"
    else echo "Push ($( [[ "$push" == yes ]] && echo without asking || echo after confirmation)): $push_cmd"; fi
    (( ! dry_run )) || exit 0

    echo
    echo "Answer N or press Ctrl+C to stop, and run $0 --help for the options."
    answer=''
    read -r -p "Make this release? [y/N] " answer || true
    if [[ ! "$answer" =~ ^[Yy]([Ee][Ss])?$ ]]; then
        log_info "Stopped, nothing changed"
        exit 1
    fi
fi

if (( need_edit )); then
    {
        echo
        echo "# Lines starting with '#' are removed. Bullets are '  * text', sub-items '   - text'."
        echo "# Keep the first and last lines. Leave only 'update version' to abort."
        if zk rev-parse --verify --quiet "refs/tags/$cur_tag" >/dev/null; then
            echo "#"
            echo "# git log --no-merges $cur_tag..$zen_tag:"
            zk log --no-merges --format='#   - %s' "$cur_tag..$zen_tag"
        else
            echo "# ($cur_tag not found in $zen_dir, no commit list)"
        fi
    } >> "$entry_file"
    ${VISUAL:-${EDITOR:-vi}} "$entry_file" < /dev/tty > /dev/tty
    edited="$(grep -v '^#' "$entry_file" || true)"  # $(...) drops trailing blank lines
    printf '%s\n' "$edited" > "$entry_file"
    [[ "$(head -n1 "$entry_file")" == "$header" ]] || die "changelog entry must start with '$header'"
    [[ "$(tail -n1 "$entry_file")" =~ ^\ --\ .+\>\ \ .+ ]] || die "changelog entry must end with the ' -- ' trailer"
    grep -qP '^  \* (?!update version to )' "$entry_file" \
        || die "changelog entry has no bullet besides 'update version'; aborting"
fi

# Release commits are not signed today; --no-sign also overrides a commit.gpgsign config.
commit() {
    if (( sign )); then lp commit --quiet -m "$1"
    else lp -c commit.gpgsign=false commit --quiet -m "$1"; fi
}

# Commit 1: the patch.
(( ${#old_patches[@]} == 0 )) || lp rm --quiet -- "${old_patches[@]}"
mkdir -p "$patch_dir"
cp "$patch_tmp" "$repo/$patch_rel"
old_series_re="$(printf '%s' "$old_series_line" | sed 's/[.[\*^$/]/\\&/g')"
sed -i "s/^${old_series_re}\$/zen\/${zen_tag}.patch/" "$series"
lp add -- "$patch_rel" "linux-liquorix/debian/patches/series"
commit "Update patch to $zen_tag"
log_info "Committed: Update patch to $zen_tag"

# Commit 2: abiname.
sed -i -E "s/^(abiname:[[:space:]]+)[^[:space:]]+/\1${new_abiname}/" "$defines"
lp add -- linux-liquorix/debian/config/defines
commit "Bump version to ${new_upstream}-${new_lqx}"
log_info "Committed: Bump version to ${new_upstream}-${new_lqx}"

# Commit 3: changelog.
{ cat "$entry_file"; echo; cat "$changelog"; } > "$changelog.new"
mv "$changelog.new" "$changelog"
lp add -- linux-liquorix/debian/changelog
commit "Update changelog for $release_tag"
log_info "Committed: Update changelog for $release_tag"

# 7. Checks. Never undo automatically.
undo="git -C $repo reset --hard origin/$branch"
fail_checks() { log_error "$*"; log_error "Nothing was tagged or pushed. To undo the commits: $undo"; exit 1; }
version check || fail_checks "scripts/version check failed"
[[ "$(version get tag)" == "$zen_tag" ]] || fail_checks "version tag is $(version get tag), expected $zen_tag"
[[ "$(version get pkgrev)" == "$new_pkgrev" ]] || fail_checks "pkgrev is $(version get pkgrev), expected $new_pkgrev"
log_info "Running make test"
make -C "$repo" --no-print-directory test || fail_checks "make test failed"

# 8. Tag.
if (( sign )); then
    lp tag -s "$release_tag" -m "$(tag_message)" || fail_checks "git tag -s failed"
else
    lp tag -a "$release_tag" -m "$(tag_message)"
fi
log_info "Tagged $release_tag"

# 9. Review and push.
echo
lp --no-pager log --stat "origin/$branch..HEAD"
echo
lp --no-pager cat-file -p "refs/tags/$release_tag" | sed '/^-----BEGIN PGP SIGNATURE-----$/,$d'
echo

if [[ "$push" == no ]]; then
    log_info "Not pushing. To publish: $push_cmd"
    exit 0
fi
if [[ "$push" == ask ]]; then
    answer=''
    read -r -p "Push $branch and tag $release_tag to origin? This starts the release builds. [y/N] " answer || true
    if [[ ! "$answer" =~ ^[Yy]([Ee][Ss])?$ ]]; then
        log_info "Not pushing. To publish: $push_cmd"
        exit 0
    fi
fi
lp push --atomic origin "$branch" "$release_tag"
log_info "Pushed $branch and $release_tag"
