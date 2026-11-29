# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: Apache-2.0
#
# Thin entry point; project rules live in example.mk, shared rules in
# rtl-build/mk.  Dependency directories default to the pinned submodules and
# can be overridden, e.g. make check RTL_BUILD=../rtl-build
RTL_BUILD ?= rtl-build
CT_DEPS   := RTL_BUILD
ifeq ($(wildcard $(RTL_BUILD)/mk/core.mk),)
.DEFAULT_GOAL := help
setup: ; git submodule update --init
.DEFAULT: ; @echo "rtl-build not found at '$(RTL_BUILD)': run 'make setup' or pass RTL_BUILD=<dir>"; exit 1
else
include $(RTL_BUILD)/mk/core.mk
include example.mk
endif
