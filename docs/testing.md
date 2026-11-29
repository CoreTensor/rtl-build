<!--
SPDX-FileCopyrightText: 2026 CoreTensor Inc.
SPDX-License-Identifier: Apache-2.0
-->

# Test conventions

Tests are organized per RTL group with auto-discovery: add a testbench file
and `make check` picks it up. Broken tests go in skip lists, with a reason.

## Layout in a core repository

| Type | Location | Description |
|---|---|---|
| Unit tests | `tests/vunit/tb_<module>.vhd` | One self-checking testbench per RTL module. The file name and entity name must match (`tb_<module>`) |
| Integration tests | `tests/integration/tb_*.vhd` | Multi-module tests (jg86) |
| ISA difftests | `tests/isa/` | CPU vs QEMU comparison (jg86, quartz, spirit) |
| PSL | inside RTL | Assertion checks reported via `--psl-report` (jg86) |
| Skip lists | `tests/skip.mk` | `BROKEN_<G>` = RTL bugs to fix; `QUIRKS_<G>` = intentionally skipped (tool mismatch, spec ambiguity) |
| Discovery | `tests/tests.mk` | `<G>_TESTS_ALL` from the filesystem, minus the skip lists, gives `<G>_TESTS_ENABLED` |

The `vunit/` directory name is historical: the testbenches are plain VHDL
run directly by GHDL; VUnit is not used.

## Pass/fail

- `GROUP_RULES` (`mk/group.mk`): a testbench passes when `ghdl -r` exits 0.
  `GHDL_SIM` includes `--assert-level=error`, so any assertion of severity
  `error` or `failure` (or `std.env.stop(1)`) fails the testbench; use
  `note`/`warning` for messages that are not failures.
- A testbench that is known to fail goes on the core's skip list
  (`tests/skip.mk`) with a pointer to its BUGS.md entry; the fix commit
  removes both.
- Some CPU flows (quartz, spirit, jg86 integration) also scan the simulation
  log in `work/logs/` for failure strings; see the core's `.mk` file.

## Workdirs and parallelism

Each group compiles into its own GHDL workdir `work/<group>`. This prevents
entity-name collisions between groups and lets `make -j2 check` run groups in
parallel. A GHDL simulation can use several GB of RAM; `-j2` is a sensible
default.

## Commands

```sh
make check                    # full validation of this repository
make lint                     # analysis with --warn-error
make unit-test MODULE=alu     # one testbench (RTL=<group> if several)
```

## Adding a group to a core

1. List sources in compile order in `sources.mk`, prefixed with `$(<CORE>_DIR)`.
2. Add `tests/skip.mk` (`BROKEN_FOO :=`, `QUIRKS_FOO :=`) and `tests/tests.mk`:
   ```make
   FOO_TESTS_ALL := $(patsubst tests/vunit/tb_%.vhd,%,$(wildcard tests/vunit/tb_*.vhd))
   FOO_TESTS_ENABLED := $(filter-out $(BROKEN_FOO) $(QUIRKS_FOO),$(FOO_TESTS_ALL))
   ```
3. In the core's `.mk`: `FOO_VHDL_ALL := <deps> $(FOO_PKGS) $(FOO_RTL)` and
   `$(eval $(call GROUP_RULES,foo,FOO,tests))`.

`templates/core/` is a complete working example.
