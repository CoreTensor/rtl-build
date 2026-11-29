<!--
SPDX-FileCopyrightText: 2026 CoreTensor Inc.
SPDX-License-Identifier: Apache-2.0
-->

# CoreTensor RTL Development Loop

## Micro-task Loop

```
┌─────────────────────────────────────────────────┐
│  For each micro-task:                           │
│                                                 │
│  1. PLAN     - Define single testable increment │
│  2. CODE     - Write minimal VHDL               │
│  3. TEST     - Follow tests/ patterns           │
│  4. VALIDATE - Run make check                   │
│  5. COMMIT   - Only if all validation passes    │
│  6. NEXT     - Advance to next micro-task       │
│                                                 │
│  STOP CONDITIONS:                               │
│  - Validation fails 3x on same task → escalate  │
│  - Phase complete → report, await user input    │
└─────────────────────────────────────────────────┘
```

## Test Writing

| Code Location | Test Location | Follow |
|---------------|---------------|--------|
| `rtl/<module>.vhd` | `tests/vunit/tb_<module>.vhd` | an existing `tb_*.vhd` in the same repo |
| New instruction (CPU repos) | `tests/isa/...` (see the repo's README) | an existing ISA test |
| Invariant | PSL assertions in RTL | `cpu_core.vhd` |

Patterns:
- Unit: DUT instantiation, drive inputs, assert outputs
- ISA: Assembly + expected state, difftest vs emulator
- Assertions: VHDL-2008 concurrent (zero FPGA cost)

## Validation Suite

**CRITICAL: Run `make check` before every commit.**

```bash
make check  # Full validation for this repository (see its README)
```

Debug commands:
```bash
make unit-test MODULE=alu         # Single module
make difftest-<cpu> TEST=add      # RTL vs emulator (CPU repos)
make waves-jg86 TEST=jmp          # Waveforms (jg86)
```

## Debugging Sequence

Follow in order:
1. `ghdl -a --std=08 <file>.vhd` — Syntax check
2. `make unit-test MODULE=<name>` — Isolate failing module
3. `make difftest-<cpu> TEST=<test> CYCLES=1000` — Small difftest
4. `make difftest-<cpu> TEST=<test> CYCLES=10000` — Full difftest
5. Waveforms (`--wave=<file>.ghw`) — If race condition suspected

## Panic Protocol

Stuck >3 iterations on same bug:
1. Stop coding
2. Create isolated test case in `tests/repro/issue_XXX/`
3. Update `decisions.md` with what failed and why
4. Fix only that test case
5. Verify with `make check`

## Style

- Modular: clear layers, concerns separated
- Constants: named where possible
- Assertions: PSL where feasible
