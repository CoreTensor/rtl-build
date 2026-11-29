<!--
SPDX-FileCopyrightText: 2026 CoreTensor Inc.
SPDX-License-Identifier: Apache-2.0
-->

# CLAUDE.md

## Project Overview

rtl-build is the shared build, simulation and FPGA-board infrastructure for
the CoreTensor VHDL-2008 RTL repositories. Each RTL repository consumes it as
a pinned Git submodule at `./rtl-build`. See README.md for the layout.

**Language constraint for RTL:** VHDL-2008 only (Verilog only for small
vendor PLL wrappers in `boards/`).

## Rules

- No product RTL here; board bring-up designs and the template core only.
- Keep the make interface stable: consumers depend on `GROUP_RULES`, the
  variables documented in `mk/core.mk`, and the targets in README.md.
- Build outputs go under the invoking repository's `work/`, never into this
  checkout when used as a submodule.
- Every new file carries the SPDX header (copyright CoreTensor Inc.,
  license Apache-2.0):
<!-- REUSE-IgnoreStart -->
  `SPDX-FileCopyrightText: 2026 CoreTensor Inc.` /
  `SPDX-License-Identifier: Apache-2.0`
<!-- REUSE-IgnoreEnd -->

## Validation

```bash
make check                                   # self-test
make -C ../<core> check RTL_BUILD=$PWD       # test a consumer against this tree
```

## ECP5 FPGA Synthesis

**Always use Docker** for ECP5 synthesis (OOM protection): use the
`docker-*` targets; never run large synthesis targets directly on the host.
Build the image once with `make docker-build-ecp5`.

**Long-running synthesis:** run synthesis in the background and poll
periodically (every 60s). Poll mid-synthesis status with
`docker logs --tail 5 <container_id>`; find the container with
`docker ps --filter ancestor=coretensor-ecp5-synth`.

**Post-synthesis checklist:** after every successful synthesis, report:
1. **Synth stats**: Fmax, LUTs, FFs, BRAMs
2. **Bitstream file path**
3. **SHA256**: `sha256sum <bitstream>.bit`

Cloud synthesis: see docs/synth.md.
