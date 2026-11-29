# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: Apache-2.0
#
FROM ubuntu:24.04

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update && apt-get install -y --no-install-recommends \
        yosys \
        yosys-plugin-ghdl \
        ghdl \
        ghdl-llvm \
        nextpnr-ecp5 \
        fpga-icestorm \
        fpga-trellis \
        binutils-riscv64-unknown-elf \
        binutils-i686-linux-gnu \
        make \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /src
