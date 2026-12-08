# Liquorix Build System - Task Runner
#
# Usage:
#   make              # show available targets
#   make help         # show available targets
#   make PROCS=4 bootstrap-debian
#
# Variables:
#   PROCS   - number of parallel jobs (default: nproc/2, min 2)
#   BUILD   - build number (default: 1)
#   KEEP    - builds kept per kernel series by repo-prune (default: 3)
#   SERIES  - kernel series kept per release by repo-prune (default: 3)
#   DISTRO  - distribution name (e.g. ubuntu, debian) — required for per-release targets
#   RELEASE - release codename (e.g. resolute, trixie) — required for per-release targets

NPROC := $(shell nproc 2>/dev/null || echo 4)
PROCS := $(shell echo $$(( $(NPROC) / 2 > 2 ? $(NPROC) / 2 : 2 )))
BUILD := 1
KEEP  := 3
SERIES := 3

DISTRO  :=
RELEASE :=
SCRIPTS := scripts

require-release = \
  $(if $(DISTRO),,$(error DISTRO is required, e.g. make $@ DISTRO=ubuntu RELEASE=resolute)) \
  $(if $(RELEASE),,$(error RELEASE is required, e.g. make $@ DISTRO=ubuntu RELEASE=resolute))

.PHONY: help release-debian release-ubuntu release-fedora \
        bootstrap-debian bootstrap-ubuntu bootstrap-arch bootstrap-fedora bootstrap-image \
        build-source-debian build-source-ubuntu build-source build-binary-debian build-binary-arch build-binary-fedora build-binary \
        upload-ppa repo-add-debian repo-add-ubuntu repo-add-fedora repo-prune fedora-releases \
        clean-ppa clean check-version test

help: ## Show available targets
	@echo "Liquorix Build System"
	@echo ""
	@echo "Usage: make [target] [PROCS=N] [BUILD=N] [DISTRO=name] [RELEASE=name]"
	@echo ""
	@echo "Variables:"
	@echo "  PROCS=$(PROCS)  parallel jobs (nproc/2, min 2)"
	@echo "  BUILD=$(BUILD)      build number"
	@echo ""
	@echo "Targets:"
	@grep -E '^[a-z][-a-z]+:.*##' $(MAKEFILE_LIST) | \
		awk -F ':.*## ' '{ printf "  %-22s %s\n", $$1, $$2 }'

release-debian: ## Debian release: build binaries, publish to repo (Jenkins)
	$(MAKE) bootstrap-debian
	$(MAKE) build-source-debian
	$(MAKE) PROCS=1 build-binary-debian
	$(MAKE) repo-add-debian

release-ubuntu: ## Ubuntu release: build sources, upload to PPA (local)
	$(MAKE) bootstrap-ubuntu
	$(MAKE) build-source-ubuntu
	$(MAKE) clean-ppa
	$(MAKE) upload-ppa

release-fedora: ## Full Fedora release pipeline
	$(MAKE) bootstrap-fedora
	$(MAKE) build-binary-fedora

bootstrap-debian: ## Bootstrap Debian Docker build images
	$(SCRIPTS)/debian/docker_bootstrap.sh $(PROCS) debian

bootstrap-ubuntu: ## Bootstrap Ubuntu Docker build images
	$(SCRIPTS)/debian/docker_bootstrap.sh $(PROCS) ubuntu

bootstrap-image: ## Bootstrap a single Docker image (needs DISTRO, RELEASE)
	$(require-release)
	$(SCRIPTS)/$(DISTRO)/common_bootstrap.sh
	$(SCRIPTS)/$(DISTRO)/docker_bootstrap-image.sh amd64 $(DISTRO) $(RELEASE)

bootstrap-arch: ## Bootstrap Arch Linux Docker build image
	$(SCRIPTS)/archlinux/docker_bootstrap.sh $(PROCS)

bootstrap-fedora: ## Bootstrap Fedora Docker build image
	$(SCRIPTS)/fedora/docker_bootstrap.sh $(PROCS)

build-source-debian: ## Build Debian source packages for all releases
	$(SCRIPTS)/debian/docker_build-source_all.sh $(PROCS) $(BUILD) debian

build-source-ubuntu: ## Build Ubuntu source packages for all releases
	$(SCRIPTS)/debian/docker_build-source_all.sh $(PROCS) $(BUILD) ubuntu

build-binary-debian: ## Build Debian binary packages for all releases
	$(SCRIPTS)/debian/docker_build-binary_debian.sh $(PROCS) $(BUILD)

build-source: ## Build source package for a single release (needs DISTRO, RELEASE)
	$(require-release)
	$(SCRIPTS)/$(DISTRO)/docker_build-source.sh $(DISTRO) $(RELEASE) $(BUILD)

build-binary-arch: ## Build Arch Linux binary package
	$(SCRIPTS)/archlinux/docker_build-binary_archlinux.sh $(PROCS)

build-binary-fedora: ## Build Fedora RPM packages
	$(SCRIPTS)/fedora/docker_build-binary_fedora.sh $(PROCS) $(BUILD)

build-binary: ## Build binary package for a single release (needs DISTRO, RELEASE)
	$(require-release)
	$(SCRIPTS)/$(DISTRO)/docker_build-binary.sh amd64 $(DISTRO) $(RELEASE) $(BUILD)

upload-ppa: ## Upload source packages to PPA
	$(SCRIPTS)/debian/docker_submit-ppa-sources.sh $(BUILD)

repo-add-debian: ## Add built packages to Debian repository
	$(SCRIPTS)/debian/repo_add-debian-packages.sh $(BUILD)

repo-add-ubuntu: ## Add built packages to Ubuntu repository
	$(SCRIPTS)/debian/repo_add-debian-packages.sh $(BUILD) ubuntu

repo-add-fedora: ## Publish built Fedora packages to the dnf repository (needs liquorix_gpg_key)
	$(SCRIPTS)/fedora/repo_add-fedora-packages.sh

repo-prune: ## Keep the newest KEEP builds of the newest SERIES kernel series in the Debian, Ubuntu and Arch repositories (DRY_RUN=true lists only)
	$(SCRIPTS)/prune/repo-prune.py --series $(SERIES) --keep $(KEEP) $(if $(filter true,$(DRY_RUN)),--dry-run) \
		reprepro:/var/www/debian reprepro:/var/www/ubuntu arch:/var/www/archlinux/liquorix/x86_64

fedora-releases: ## List Fedora releases to build (Bodhi, or RELEASES_FEDORA)
	@bash -c 'source $(SCRIPTS)/fedora/env.sh && fedora_releases'

clean-ppa: ## Delete PPA packages
	$(SCRIPTS)/debian/delete_ppa_packages.py

clean: ## Remove Liquorix Docker build images
	$(SCRIPTS)/docker-clean.sh

check-version: ## Verify changelog, defines and patches/series agree on the release version
	$(SCRIPTS)/version check

# RELEASE_ARGS: extra scripts/release.sh options, e.g. RELEASE_ARGS='-m "fix x" --no-push'
.PHONY: release
release: ## Cut a release from a zen-kernel tag (needs ZEN_TAG)
	$(if $(ZEN_TAG),,$(error ZEN_TAG is required, e.g. make release ZEN_TAG=v7.3.8-lqx1))
	$(SCRIPTS)/release.sh $(RELEASE_ARGS) $(ZEN_TAG)

test: ## Run script tests
	$(SCRIPTS)/tests/test-version.sh
	$(SCRIPTS)/tests/test-debian-env.sh
	$(SCRIPTS)/tests/test-fedora-env.sh
	$(SCRIPTS)/tests/test-fedora-releases.sh
	$(SCRIPTS)/tests/test-repo-prune.sh
	$(SCRIPTS)/tests/test-push-jobs.sh
	$(SCRIPTS)/tests/test-merge-branches.sh
	$(SCRIPTS)/tests/test-bootstrap-image.sh
	$(SCRIPTS)/tests/test-verify-kernel-source.sh
	$(SCRIPTS)/tests/test-release.sh
	$(SCRIPTS)/tests/test-arch-render.sh
	$(SCRIPTS)/tests/test-arch-pkgver.sh
	$(SCRIPTS)/tests/test-check-tag-archive.sh
	$(SCRIPTS)/tests/test-push-aur.sh
	$(SCRIPTS)/tests/test-zk-release.sh
