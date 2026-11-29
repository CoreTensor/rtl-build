<!--
SPDX-FileCopyrightText: 2026 CoreTensor Inc.
SPDX-License-Identifier: Apache-2.0
-->

# rtl-build

Shared build, simulation, FPGA-board and tooling infrastructure for the
CoreTensor RTL repositories (`common`, `pc`, `flash`, `quartz`, `spirit`,
`jg86`, `eth`, `ahci`, `usb`, `nvme`, `gpu`, `soc`).

Every RTL repository includes `rtl-build` as a **pinned Git submodule** at
`./rtl-build` and drives it through GNU Make. Generic Makefile logic, EDA
tool invocation and FPGA board support live here once, instead of being
copied into every core. Problems with generic build commands, toolchain
support or board files belong in this repository; problems with a core's RTL
or testbenches belong in that core's repository.

rtl-build contains **no product RTL**. The only VHDL here is board bring-up
designs (LED blinker, UART hello, SPI flash tester) and the template core.

## Contents

| Path | What it is |
|---|---|
| `mk/core.mk` | Entry point a core's `Makefile` includes. Sets the default goal and pulls in the files below |
| `mk/ghdl.mk` | GHDL settings (`GHDL`, `GHDL_STD=--std=08`, `GHDL_SIM`) and per-group workdirs `work/<group>`; logs go to `work/logs` |
| `mk/group.mk` | `GROUP_RULES` macro: `analyze-`, `lint-`, `unit-tests-`, `check-<group>` and the single-test `unit-test MODULE=<m>` target |
| `mk/deps.mk` | Dependency handling: missing-checkout errors, `setup`, `doctor`, `check-pins`, common `help` |
| `mk/ecp5.mk` | Lattice ECP5-5G Evaluation Board: device constants, Docker wrapper (`ECP5_DOCKER_RUN`), shared yosys DSP-mapping flow (`ECP5_DSP_FLOW`), generic bring-up targets |
| `boards/ecp5/` | Shared board files: pin constraints (`ecp5_evn.lpf`, `spirit_ecp5.lpf` = EVN + SPI-flash pins, `uart_ecp5.lpf`), PLL wrappers (`pll_top.v`, `pll_usb_test.v`, `uart_pll_top.v`), the synthesis `Dockerfile`, SuperSynth files (`hwbuild.yml`, `.ssynthignore`), nextpnr BRAM workarounds (`fix_bram_initval.py`, `patch_bram_init.py`), boot-ROM generator for the RISC-V cores (`gen_boot_rom.py`), and board-level bring-up designs |
| `boards/ecp5/benchy.vhd` | LED blinker for first board bring-up (`tb_benchy.vhd` is its testbench) |
| `boards/ecp5/uart_tx.vhd`, `uart_hello.vhd` | UART transmitter and "Hello, FPGA!" bench design; `scripts/uart_bench.py` checks it over the FTDI port |
| `boards/ecp5/flash_*_top.vhd` | Standalone SPI-flash testers: JEDEC ID, reader (checksum), writer (program + verify). `gen_flash_writer_synth.py` embeds an arbitrary firmware image for `make flash-prog` |
| `boards/ecp5/led_counter_test.vhd` | LED counter smoke design |
| `boards/ecp5/mx25l12833f-notes.md` | Notes on the board's Macronix SPI flash |
| `scripts/uart_bench.py` | Serial-port checker used by `make uart-bench` |
| `templates/core/` | Minimal example core: thin `Makefile`, project `.mk`, self-locating `sources.mk`, one RTL file and testbench. Copy it to start a new core; `make check` here also uses it as the framework's own self-test |
| `docs/workflow.md` | Submodule workflows: cloning, `make setup`, live overrides, two-repo changes, updating pins |
| `docs/testing.md` | Test conventions: discovery, skip lists, pass/fail criteria |
| `docs/synth.md` | Cloud synthesis with SuperSynth |
| `escripts/` | Generic agent prompts for documentation and test-loop work |

## Using rtl-build from a core

A core's top-level `Makefile` is about a dozen lines (see
`templates/core/Makefile`):

```make
RTL_BUILD ?= rtl-build
COMMON    ?= common
CT_DEPS   := RTL_BUILD COMMON
ifeq ($(wildcard $(RTL_BUILD)/mk/core.mk),)
.DEFAULT_GOAL := help
setup: ; git submodule update --init
.DEFAULT: ; @echo "rtl-build not found at '$(RTL_BUILD)': run 'make setup' or pass RTL_BUILD=<dir>"; exit 1
else
include $(RTL_BUILD)/mk/core.mk
include mycore.mk
endif
```

The core's own rules (`mycore.mk`) include its dependencies' `sources.mk`
files, its own `sources.mk`, test discovery, and call `GROUP_RULES`.

Every dependency directory is a make variable that defaults to the pinned
submodule and can be pointed at a live checkout:

```sh
make check                                       # pinned submodules
make check RTL_BUILD=../rtl-build COMMON=../common   # live sibling checkouts
```

Builds never fetch or advance dependencies. `make setup` checks out exactly
the commits the repository records. See [docs/workflow.md](docs/workflow.md).

### Common targets (every core)

| Target | Purpose |
|---|---|
| `make` / `make help` | List targets and dependency overrides |
| `make setup` | Check out pinned submodules |
| `make doctor` | Tool versions, dependency directories and their commits |
| `make check-pins` | Warn when a dependency's own pin of a shared submodule differs from ours |
| `make check` | Full validation for the core (lint + tests) |
| `make unit-test MODULE=<m>` | Run one testbench |

### Source manifests

Each core's `sources.mk` lists its VHDL in compile order and prefixes
every path with `<CORE>_DIR`, computed from the file's own location. That
makes the manifest usable from an integration repository that has the core
as a submodule (`include gpu/sources.mk` gives `GPU_DIR = gpu`). Package and
design-unit order matters in VHDL; manifests are explicit, never globbed.

## ECP5 board support

`mk/ecp5.mk` targets the Lattice LFE5UM5G-85F-EVN with yosys + ghdl plugin,
nextpnr-ecp5, ecppack and openFPGALoader. Synthesis should run inside the
Docker image (`make docker-build-ecp5`, image `coretensor-ecp5-synth`) to
contain memory use. Generic targets run from any repository that includes
`mk/ecp5.mk`; outputs go to that repository's `work/ecp5/`.

| Target | Purpose |
|---|---|
| `docker-build-ecp5` | Build the synthesis image from `boards/ecp5/Dockerfile` |
| `benchy`, `program-benchy`, `cloud-benchy` | LED blinker (local / cloud) |
| `uart-hello-ecp5`, `uart-bench` | UART bench test, with automated serial check |
| `flash-test-ecp5 FLASH_TEST=...` | SPI flash test designs |
| `flash-prog FIRMWARE=<bin>` | Write a binary to SPI flash at 0x200000 |

Core-specific FPGA tops, firmware and PLLs live in each core's `fpga/ecp5/`.

## Requirements

GNU Make, GHDL 4.x (mcode backend is enough for simulation), Python 3.10+.
For FPGA work: Docker, or yosys + yosys-plugin-ghdl, nextpnr-ecp5,
fpga-trellis, openFPGALoader.

## Self-test

```sh
make check
```

Lints the board VHDL and runs its testbench, syntax-checks the scripts,
builds and tests the template core through the `RTL_BUILD` override, and
checks the error messages for a missing rtl-build or missing dependency.

## Versioning

`VERSION` holds the framework version. Changes to the make interface follow
semantic versioning: patch = fixes, minor = backwards-compatible additions
(new boards, targets), major = breaking changes to variables, macros or
targets consumers rely on. Consumers update their pin deliberately.

## Roadmap

Planned work: [ROADMAP.md](ROADMAP.md).

## License

Copyright 2026 CoreTensor Inc.

Licensed under the Apache License, Version 2.0. See [LICENSE](LICENSE).
