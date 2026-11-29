<!--
SPDX-FileCopyrightText: 2026 CoreTensor Inc.
SPDX-License-Identifier: Apache-2.0
-->

# Cloud Synthesis with SuperSynth

CoreTensor repositories support cloud-based FPGA synthesis via [SuperSynth](https://supersynth.ai).
This eliminates the need for local toolchain installation and provides
OOM-safe builds on dedicated infrastructure.

## Prerequisites

1. Install the `ssynth` CLI (>=0.2.1): `npm i -g @supersynth/cli`
2. Authenticate: `ssynth login`
3. Verify access: `ssynth targets` should list `ecp5-um5g-85k-cabga381`

## Quick Start

```bash
make cloud-benchy                                  # Simple LED blinker
make cloud-quartz-megatest QUARTZ_PROFILE=q100     # Quartz ISA megatest (in the quartz repo)
```

Both targets use `--wait` to stream build logs inline.

## Post-Synthesis Checklist

After every successful synthesis, always report all three:

1. **Synth stats** — Fmax, LUTs, FFs, BRAMs from `ssynth job status <JOB_ID>`
2. **Bitstream file path** — download artifact, extract, report local path
3. **SHA256** — `sha256sum <path>/bitstream/<top>.bit`

## Artifact Download and Programming

```bash
ssynth artifact download <JOB_ID> --output-dir work/ecp5
tar xzf work/ecp5/<project>-<JOB_ID_PREFIX>.tar.gz -C work/ecp5
gunzip work/ecp5/seed-0/bitstream/<top>.bit.gz
sha256sum work/ecp5/seed-0/bitstream/<top>.bit
```

Program the board (or SCP the .bit file to a remote NUC first):

```bash
openFPGALoader -b ecp5_evn work/ecp5/seed-0/bitstream/<top>.bit
```

## How It Works

### Worker Build Flow

The SuperSynth worker runs a fixed three-step pipeline:

1. **synth** — `yosys -m ghdl` analyzes **all** `.vhd` files in the upload
   directory (alphabetical order), elaborates `--top <module>`, runs
   `synth_ecp5`, writes JSON netlist
2. **pnr** — `nextpnr-ecp5` places and routes against the constraint file
3. **bitstream** — `ecppack` produces the `.bit` programming file

### Critical Constraint: VHDL-Only Flow

The cloud worker's auto-generated yosys script only handles VHDL.
It does **not** support:
- `read_verilog` (no mixed-language designs)
- Custom yosys pass sequences (no DSP mapping, rename, hierarchy)
- Multi-step elaboration

**Workaround for complex designs:** Create a pure-VHDL cloud top that
avoids Verilog wrappers (e.g., PLL). Stage only the needed sources into
a clean upload directory. See the quartz cloud target for the pattern.

### Staging for Multi-Directory Designs

When RTL sources span multiple directories (e.g., in the quartz repo:
`rtl/` + `common/rtl/` + `fpga/ecp5/`), they must be staged into a single
flat directory for upload. The worker analyzes all `.vhd` files found
in the upload root.

Use the quartz repo's `tools/stage_cloud_quartz.py` as a reference for
staging scripts (run from the quartz repository root):

```bash
python3 tools/stage_cloud_quartz.py --profile q100 --output fpga/ecp5/cloud-quartz-q100
```

### PLL Handling

Local Docker synthesis uses a Verilog PLL wrapper (`quartz_pll_top.v`)
because GHDL's Yosys plugin cannot synthesize ECP5 PLL hard macros.
For cloud synthesis, use a pure-VHDL top that runs at the raw board
clock (12 MHz) with a synthetic PLL-lock delay. This is sufficient
for functional validation.

### Source Upload

The CLI packages the submission directory into a tarball and uploads it.
A `.ssynthignore` file (gitignore syntax) excludes non-synthesis artifacts.
`.git/` and `build/` are always excluded.

### Target

The ECP5-5G Evaluation Board uses:

| Field   | Value     |
|---------|-----------|
| Family  | ecp5      |
| Device  | um5g-85k  |
| Package | CABGA381  |
| Board   | ecp5_evn  |

Target ID: `ecp5-um5g-85k-cabga381`

## Project Configuration

| Resource | ID |
|----------|----|
| Project | `jgarzik/g6-ecp5` |
| Target  | `ecp5-um5g-85k-cabga381` |

IDs use slug format (`tenant/project`, `family-device-package`).

Override the project ID:

```bash
make cloud-benchy SSYNTH_PROJ=<your-project-id>
```

## Monitoring and Canceling Jobs

```bash
ssynth job status <JOB_ID>          # One-shot status check
ssynth job logs <JOB_ID>            # View completed build logs
ssynth job logs <JOB_ID> --follow   # Stream logs live (poll mode)
ssynth job list                     # List recent jobs
ssynth job list --json              # JSON output with full details
ssynth job cancel <JOB_ID>          # Cancel a running/queued job
```

The `--wait` flag on `ssynth job submit` streams logs automatically.
Canceling a job stops the server-side build even if the local CLI is killed.

## Cloud Targets

| Target | Command | Top Module | Notes |
|--------|---------|------------|-------|
| benchy | `make cloud-benchy` | `benchy` | Simple LED blinker, single file |
| quartz megatest | `make cloud-quartz-megatest QUARTZ_PROFILE=q100` (quartz repo) | `quartz_ecp5_cloud_top` | Full ISA test suite, staged multi-dir |

## Adding New Cloud Targets

### Simple (single directory, VHDL only)

1. Ensure the VHDL source and `.lpf` constraints are in one directory
   (shared board files: `rtl-build/boards/ecp5/`)
2. Add a Make target following the `cloud-benchy` pattern in
   `rtl-build/mk/ecp5.mk` (generic) or the core's `fpga/ecp5/ecp5.mk`
3. Run `make cloud-<target>`

### Complex (multi-directory or mixed-language)

1. Create a pure-VHDL cloud top entity matching the LPF port names
   (`clk_i`, `led_o`). Avoid Verilog PLL wrappers.
2. Write a staging script (see the quartz repo's `tools/stage_cloud_quartz.py`) that
   copies all needed VHDL + constraints into a clean flat directory
3. Include a `.ssynthignore` in the staging directory
4. Add a Make target that chains: generate artifacts → stage → submit
5. Run `make cloud-<target>`

## Key Files

| File | Purpose |
|------|---------|
| `rtl-build/mk/ecp5.mk` | Generic board targets, `SSYNTH_PROJ`, `cloud-benchy` |
| `rtl-build/boards/ecp5/.ssynthignore` | Excludes non-VHDL files from upload |
| `<core>/fpga/ecp5/ecp5.mk` | Core-specific synthesis targets (local + cloud) |
| quartz: `fpga/ecp5/quartz_ecp5_cloud_top.vhd` | Pure-VHDL cloud top (no PLL) |
| quartz: `tools/stage_cloud_quartz.py` | Stages quartz sources for cloud upload |
| `docs/synth.md` | This file — cloud synthesis guide for AI agents |

## Local vs Cloud Synthesis

| | Local (Docker) | Cloud (SuperSynth) |
|-|----------------|-------------------|
| Command | `make docker-synth-spirit-ecp5` | `make cloud-benchy` |
| Toolchain | Local Docker image | Managed by service |
| OOM protection | Docker memory limit | Server-side limit |
| Parallelism | Single machine | Multi-seed search available |
| Artifacts | Direct on disk | Download after completion |
| Mixed language | Yes (Verilog + VHDL) | VHDL only (auto-flow) |
| Custom yosys | Full control | Fixed synth_ecp5 flow |
| PLL | Verilog wrapper | Must use VHDL-only top |

## Troubleshooting

- **API 404 on submit**: CLI version may be stale. Run `npm i -g @supersynth/cli`
  to update. Also check that project/target IDs use slug format (not old UUIDs).
- **API 401 Unauthorized**: Re-authenticate with `ssynth login`.
- **API 500 on submit**: Usually a bad target ID. Verify with `ssynth targets`.
- **Job stuck in `queued` / times out without running**: The worker pool
  may be cold (scaling from zero) or unavailable. The `max_runtime` timer
  includes queue time, so a 30-minute timeout can expire before any worker
  picks up the job. Resubmit with `--priority interactive` or wait and retry.
- **GHDL elaboration fails**: The worker analyzes ALL .vhd files in the
  upload. Ensure no conflicting entity names. Use a clean staging directory.
- **PNR fails with unplaced ports**: Port names in the top entity must
  exactly match the `.lpf` constraint file (`clk_i`, `led_o[7:0]`).
- **Yosys crashes on PLL macros**: Use the pure-VHDL cloud top pattern.
  GHDL's Yosys plugin cannot synthesize ECP5 PLL hard macros.
- **Killing local CLI doesn't stop the job**: The server continues running.
  Use `ssynth job cancel <JOB_ID>` to stop it.
