<!--
SPDX-FileCopyrightText: 2026 CoreTensor Inc.
SPDX-License-Identifier: Apache-2.0
-->

# Working with CoreTensor repositories and submodules

Principle: **develop against mutable working directories; distribute against
immutable commit identifiers.**

Each CoreTensor RTL repository is independent (own history, issues, pull
requests, releases). Shared dependencies are Git submodules pinned to exact
commits:

| Repository | Submodules (top-level directories) |
|---|---|
| `common` | `rtl-build` |
| `pc`, `flash`, `quartz`, `jg86`, `eth`, `ahci`, `usb` | `rtl-build`, `common` |
| `spirit`, `nvme` | `rtl-build`, `common`, `flash` |
| `gpu` | `rtl-build`, `common`, `ordo` |
| `soc` | `rtl-build`, `common`, `pc`, `flash`, `jg86`, `eth`, `usb`, `gpu` |

`.gitmodules` uses absolute canonical URLs
(`https://github.com/CoreTensor/<repo>.git`), so a fork's submodules still
point at the canonical upstream.

## Cloning

```sh
git clone https://github.com/CoreTensor/gpu.git
cd gpu
make setup          # git submodule update --init (pinned commits)
make check
```

`git clone --recurse-submodules` also works. It additionally checks out the
dependencies' own nested submodules (for example `common/rtl-build`). Those
are never used by the build: each repository pins every dependency it needs
directly, at its top level, and builds only with those pins.

After `git pull` or switching branches, re-sync the submodules:

```sh
git submodule update --init
```

Check for uncommitted work or unpublished commits inside a submodule before
updating it. Never use force to discard them.

## Live overrides (maintainers working on several repos)

Keep the repositories side by side:

```text
ct/
    rtl-build/      live checkout
    common/         live checkout
    gpu/            rtl-build/ and common/ inside are pinned submodules
    soc/
```

Every dependency is a make variable that defaults to its submodule path.
Point it at the live checkout to test uncommitted changes:

```sh
make -C gpu check RTL_BUILD=../rtl-build COMMON=../common
make -C soc check RTL_BUILD=../rtl-build COMMON=../common GPU=../gpu
```

(Relative paths resolve from the repository after `-C`.) Nothing is
committed, pushed or re-pinned to do this, and gitlinks do not change.
`make doctor` shows which directory and commit each dependency resolves to.
Docker synthesis targets mount out-of-tree override directories into the
container at the same absolute path.

## Changing a dependency and a consumer together

Publication order: **child first, parent second.**

1. In the consumer, create a feature branch; in the submodule, create a
   named branch too (a submodule is normally a detached HEAD):
   ```sh
   git switch -c feature/x
   git -C common switch -c feature/x
   ```
2. Edit both trees and test (`make check`). No commits are needed to test.
3. Commit, push and open the dependency's pull request first.
4. After it merges, check out the *merged upstream commit* (squash or
   rebase merges change commit IDs) and retest without overrides:
   ```sh
   git -C common fetch origin
   git -C common switch --detach <merged-commit-or-tag>
   make check
   git add common && git diff --cached --submodule=log
   git commit
   ```
5. Push the consumer and open its pull request.

External contributors fork both repositories, add their fork of the
dependency as an extra remote inside the submodule (`git -C common remote
add fork ...`), push the dependency branch there, and open linked pull
requests. Do not change `.gitmodules` to point at a fork; the consumer's
pull request should pin only commits that exist upstream.

## Updating a pin deliberately

```sh
git -C rtl-build fetch origin --tags
git -C rtl-build switch --detach v0.2.0
make check
git add rtl-build
git commit -m "Update rtl-build to v0.2.0"
```

A build never runs `git submodule update --remote`. After changing pins,
`make check-pins` warns if a dependency itself pins a different revision of
a shared submodule (e.g. `common` pins an older `rtl-build`). The consumer
still builds with its own pin; the warning flags the drift.

## Useful Git settings

```sh
git config push.recurseSubmodules check   # refuse to push unpublished child commits
git config diff.submodule log
git config status.submoduleSummary true
```

## Source archives

GitHub's auto-generated source ZIPs do not include submodules. Release
archives should be built from a recursive checkout and attached explicitly.
