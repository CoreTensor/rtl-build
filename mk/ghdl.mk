# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: Apache-2.0
#
# GHDL simulator settings shared by every core.

GHDL      ?= ghdl
GHDL_STD  ?= --std=08
# Suppress IEEE assertion warnings at time 0. Clocked entity outputs have
# type-default ('U') port drivers until the first clock edge, which causes
# harmless metavalue warnings when combinational logic evaluates at @0ms.
# --assert-level=error: an assertion of severity error (or failure) stops
# the simulation with a non-zero exit, so the testbench fails.  GHDL's
# default stops only on failure, which let 'severity error' assertions
# print and still pass.
GHDL_SIM  ?= --ieee-asserts=disable-at-0 --assert-level=error

# Per-repo build state.  Each group compiles into its own GHDL workdir
# (work/<group>) so groups can run in parallel with make -j and so that
# entity names private to one group never collide with another's.
# Simulation logs go under LOGDIR instead of a fixed /tmp path, so that
# several checkouts can run tests at the same time.
LOGDIR    ?= work/logs
_ct_mklogdir := $(shell mkdir -p $(LOGDIR))

work/%:
	@mkdir -p $@ $(LOGDIR)

$(LOGDIR):
	@mkdir -p $@
