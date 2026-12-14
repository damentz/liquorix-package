# Liquorix Package

[![license](https://img.shields.io/badge/license-GPL--2.0-blue.svg)](LICENSE)
![Debian and Ubuntu](https://liquorix.net/jenkins/buildStatus/icon?job=BuildDebianUbuntu&subject=Debian%20%2F%20Ubuntu&status=%24%7BdisplayName%7D)
![Arch Linux](https://liquorix.net/jenkins/buildStatus/icon?job=BuildArchlinux&subject=Arch%20Linux&status=%24%7BdisplayName%7D)
![Fedora](https://liquorix.net/jenkins/buildStatus/icon?job=BuildFedora&subject=Fedora&status=%24%7BdisplayName%7D)

This repository contains the Debian package to build Liquorix for both Debian and Ubuntu, and scripts for Debian, Ubuntu, Arch Linux, and Fedora.

## Prerequisites

The following software must be installed.

1. Docker
2. GnuPG (optional — required only for package signing)

## Usage

Run `make` or `make help` to see all available targets and their current variable defaults:

```shell
make
```

Variables can be overridden on the command line:

- `PROCS` — number of parallel jobs (default: `nproc/2`, minimum 2)
- `BUILD` — build number (default: `1`)
- `DISTRO` — distribution name (e.g. `ubuntu`, `debian`) — required for per-release targets
- `RELEASE` — release codename (e.g. `resolute`, `trixie`) — required for per-release targets

### Bootstrap Docker Images

Before any builds can be executed, the prepared Docker images must be bootstrapped.  To bootstrap Debian or Ubuntu images:

```shell
make bootstrap-debian
make bootstrap-ubuntu
```

For Arch Linux:

```shell
make bootstrap-arch
```

For Fedora (one image per supported release):

```shell
make bootstrap-fedora
```

Subsequent runs will update the existing images rather than performing a full build.

Fedora releases are detected from [Bodhi](https://bodhi.fedoraproject.org/releases/): every current, branched, and rawhide release.  Run `make fedora-releases` to see the list, or set `RELEASES_FEDORA="44"` to override it.  Bodhi is asked every time; the last response is kept in `~/.cache/liquorix-package/` and used only when Bodhi is down.

### Build Source and Binary Packages

Build all Debian or Ubuntu source packages:

```shell
make build-source-debian
make build-source-ubuntu
```

Build all Debian binary packages:

```shell
make build-binary-debian
```

Build the Arch Linux binary package:

```shell
make build-binary-arch
```

Build Fedora RPM packages:

```shell
make build-binary-fedora
```

To build for a single release, use the per-release targets with `DISTRO` and `RELEASE`:

```shell
make build-source DISTRO=ubuntu RELEASE=resolute
make build-binary DISTRO=ubuntu RELEASE=resolute
```

If the build completes successfully, Debian packages will be found under `artifacts/debian/<release>`.

The Arch Linux build renders its PKGBUILD from `scripts/archlinux/pkg/PKGBUILD.in` for the release in `linux-liquorix/debian/changelog` and builds that, so the release must be tagged and on GitHub (the PKGBUILD downloads the tag archive).  `PKGREL=2 make build-binary-arch` sets the package release.  The packages and repository database end up in `artifacts/archlinux/latest/liquorix.tar`, and the rendered `PKGBUILD`, `.SRCINFO` and `linux-lqx.install` in `artifacts/archlinux/latest/aur/`.

At this time, only AMD64 is supported and is the only architecture that will build successfully.

### Releasing

A release is cut from a signed Liquorix tag in the [zen-kernel](https://github.com/zen-kernel/zen-kernel) checkout (`../zen-kernel` by default, or `ZEN_KERNEL_DIR`):

1. In zen-kernel, with the fixes on `X.Y/main` on GitHub: `../liquorix-package/scripts/zk-cut-release.sh [X.Y/main]` cuts the next release of the newest (or the given) series. A stable release new on main is cut as `lqx1` on top of main; otherwise the newest `lqx` tag of that stable release is merged with main and cut as the next number. It sets `EXTRAVERSION`, commits, and creates and pushes only the signed tag `vX.Y.Z-lqxN`, leaving HEAD detached at it. `-n` stops before the push.
2. In zen-kernel: `../liquorix-package/scripts/zk-update-assets.sh [vX.Y.Z-lqxN]` uploads `vX.Y.Z-lqxN.patch.xz` (the diff from mainline `vX.Y`) and its signature as a GitHub release, for the tag at HEAD by default. `-n` stops before the upload.
   The `CutZenRelease` Jenkins job does both steps without a local key or checkout: `scripts/zk-clone.sh` takes a partial clone on liquorix.net, and the job uses the Liquorix key and `gh` already there, and pushes with the `zen-kernel-github` token. Leave `BRANCH` empty for the newest series; `DRY_RUN` (on by default, untick it to release) pushes and uploads nothing; `TAG` only uploads the assets of an existing tag, to finish a run that pushed its tag but failed after.
   A tag the job cut isn't in the local checkout yet: in zen-kernel, `../liquorix-package/scripts/zk-fetch-release.sh [vX.Y.Z-lqxN]` fetches it (the newest one by default) and checks its signature, instead of cutting the same release again locally.
3. Here, on a clean `X.Y/master` that matches `origin`: `scripts/release.sh` (or `make release`) takes the newest `lqx` tag of the series in the zen-kernel checkout, shows what it would do and asks before doing it. Name the tag to skip the question, as in `scripts/release.sh vX.Y.Z-lqxN` (or `make release ZEN_TAG=vX.Y.Z-lqxN`).

`release.sh` commits the new `debian/patches/zen/` patch and `series` entry, the `abiname` bump and a changelog entry (`merge vX.Y.Z` for a stable update; add bullets with `-m`, sub-items with `-m '  text'`, or edit with `-e`), runs `scripts/version check` and `make test`, creates the signed tag `X.Y-R`, shows the result and asks before `git push --atomic origin X.Y/master X.Y-R`. That push starts the Debian, Ubuntu and Fedora builds in Jenkins. Use `-n` for a dry run and `--no-push` to stop before pushing; see `scripts/release.sh -h`. If a check fails, nothing is tagged or pushed, and `git reset --hard origin/X.Y/master` undoes the commits.

A new kernel series is not handled by the script and stays manual: refresh the config and the Debian patches, create the `X.Y/master` branch with a `linux-liquorix (X.Y-1)` changelog entry, and make it the default branch on GitHub.

### Package Signing

Package signing is optional.  If GnuPG is not installed or no signing key is configured, builds will complete successfully and skip signing with a warning.

To enable signing, configure GnuPG with a default key:

1. Execute `gpg --full-gen-key` and follow prompts
2. Run `gpg --list-secret-keys` to find your key ID
3. Create `~/.gnupg/gpg.conf` and add `default-key EXAMPLE1234...`, where the example is your key from the previous output

When a valid key is configured, packages are signed automatically during the build.  If signing is desired for Debian, make sure to update the changelog with `dch -i --auto-nmu` and set the author to match your signing key.

### Installing on Fedora

Fedora builds are published at `https://liquorix.net/fedora/<release>/x86_64/`, with signed packages and repository metadata.  A release's repository is removed once Fedora ends its support:

```shell
sudo curl -fsSL -o /etc/yum.repos.d/liquorix.repo https://liquorix.net/fedora/liquorix.repo
sudo dnf install kernel-liquorix kernel-liquorix-modules kernel-liquorix-devel
```

The Liquorix kernel becomes the default boot entry and stays default when stock Fedora kernels update.  Set `UPDATEDEFAULT=no` in `/etc/sysconfig/kernel` to opt out.  Secure Boot must be disabled.

### Arch Linux and the AUR

The `linux-lqx` PKGBUILD lives here, in `scripts/archlinux/pkg/`.  The [AUR package](https://aur.archlinux.org/packages/linux-lqx) is generated from it; don't edit it by hand.

Pushing a release tag starts the `BuildArchlinux` Jenkins job, like the Debian, Ubuntu and Fedora jobs.  It renders the PKGBUILD for the tag (`scripts/archlinux/render-pkgbuild.sh`), builds and signs the packages, publishes them to `https://liquorix.net/archlinux/`, and only then commits the PKGBUILD, `.SRCINFO` and `linux-lqx.install` to the AUR (`scripts/archlinux/push-aur.sh`).  The commit's subject is the version, e.g. `7.3.7.lqx1-1`.

- **Arch-only rebuild:** run `BuildArchlinux` by hand.  It builds the newest release on the default branch, or `BRANCH`.
- **Package release:** a version is published once.  The job reads what the AUR and the repository have (`scripts/archlinux/pkgver.sh`): a new pkgver gets package release 1, and a pkgver that is already out, such as a rebuild or a release that only changes the packaging, gets the next one.  `PKGREL` asks for a higher one.  A pkgver older than the published one is refused before anything is built, a package never goes back.
- **Same release:** the build checks that the tag archive is the release of the tree it builds (`scripts/archlinux/check-tag-archive.sh`), so a branch in the middle of a release, or a moved tag, doesn't build.
- **Build without publishing:** `SKIP_PUBLISH=true`.  `PUSH_AUR=false` publishes the repository but leaves the AUR alone.
- **Porting a change from Arch's [`linux` PKGBUILD](https://gitlab.archlinux.org/archlinux/packaging/packages/linux):** edit `scripts/archlinux/pkg/PKGBUILD.in`, keeping the `@...@` placeholders.  `scripts/tests/test-arch-render.sh` compares the rendering with the 7.3.7.lqx1-1 release in `scripts/tests/fixtures/arch-7.3-9/PKGBUILD`, so make the same change there and run `make test`.  The change reaches the AUR with the next release, or with an Arch-only rebuild.  To add a placeholder, fill it in in `render-pkgbuild.sh`.

### Cleanup

Remove all Liquorix Docker build images:

```shell
make clean
```

## Contributing

PRs accepted.
