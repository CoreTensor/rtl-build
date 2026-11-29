<!--
SPDX-FileCopyrightText: 2026 CoreTensor Inc.
SPDX-License-Identifier: Apache-2.0
-->

# Roadmap

Build- and tooling-level work that affects every core repository.

## Shared RISC-V difftest harness

quartz and spirit each carry `tools/difftest/harness.py` (QEMU vs GHDL
difftest); the two copies have diverged. Move one parameterized harness
(XLEN, ISA string, memory map, testbench name) into `scripts/` here and have
both cores call it.

## Testbench directory name

Testbenches live in `tests/vunit/` in every core although VUnit is not used
(see `docs/testing.md`). Rename to a neutral directory (e.g. `tests/tb/`) in
`mk/` discovery and in all cores in one coordinated change.

## Package manifests

Add FuseSoC `.core` (or equivalent) manifests generated from each core's
`sources.mk`, so the cores can be consumed by other build systems without
Make.
