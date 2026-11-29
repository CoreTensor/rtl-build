<!--
SPDX-FileCopyrightText: 2026 CoreTensor Inc.
SPDX-License-Identifier: Apache-2.0
-->

# Contributing to rtl-build

rtl-build is shared by every CoreTensor RTL repository. Changes here affect
all of them, so they should be backwards compatible where possible.

## What belongs here

| Belongs in rtl-build | Belongs in a core repository |
|---|---|
| Generic make rules, GHDL/yosys/nextpnr invocation | RTL, testbenches, protocol behavior |
| Board descriptions: constraints, PLL wrappers, Dockerfile | Core-specific FPGA tops, firmware, PLLs |
| Generic scripts and documentation | Core-specific tools (assemblers, difftest harnesses) |

rtl-build is not a place for synthesizable product RTL.

## Making a change

1. Fork and branch.
2. Run `make check` here.
3. Test at least one consuming repository against your working tree, without
   committing anything in the consumer:
   ```sh
   make -C ../gpu check RTL_BUILD=$PWD
   ```
   For changes to `mk/ecp5.mk`, also run a Docker synthesis target in an
   affected core.
4. Open a pull request describing the effect on consumers. If a consumer
   needs a matching change, open its pull request separately, linked, and
   pin the merged rtl-build commit there afterwards (child first, parent
   second; see [docs/workflow.md](docs/workflow.md)).

Breaking changes to variables, macros or targets that consumers use need a
major version bump in `VERSION` and a migration note in the pull request.

## Contribution terms

Sign off every commit (`git commit -s`). The `Signed-off-by:` line
certifies the [Developer Certificate of Origin 1.1](https://developercertificate.org/)
for your contribution: that you wrote it, or otherwise have the right to
submit it under this repository's license. Pull requests containing
commits without a sign-off are not merged.

This repository is licensed under Apache-2.0. Contributions are licensed
under the same terms (Apache-2.0, section 5).
