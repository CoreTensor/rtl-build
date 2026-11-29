#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: Apache-2.0
#
"""Generate a synthesis-friendly BRAM VHDL file for Quartz RV32I or SPIRIT boot ROM.

Quartz mode: dual-port BRAM entity (Port A = instruction fetch, Port B = data R/W)
SPIRIT mode: AXI4 slave with BRAM + CLINT stub + GPIO register

Usage: gen_boot_rom.py --arch quartz|spirit <input.bin> <output.vhd> [size_bytes]
  size_bytes defaults to 4096 (4KB = 1024 x 32-bit words)
"""

import argparse
import sys


def load_binary(path):
    """Load binary file and pad to 4-byte alignment."""
    with open(path, 'rb') as f:
        data = f.read()
    if len(data) % 4 != 0:
        data += b'\x00' * (4 - len(data) % 4)
    return data


def write_ram_init(w, name, data, start_word, bank_words):
    """Write VHDL RAM initialization block for a single bank."""
    w(f"    signal {name} : ram_t := (\n")
    for i in range(bank_words):
        global_word = start_word + i
        offset = global_word * 4
        if offset < len(data):
            b = data[offset:offset + 4]
            hex_str = '%02X%02X%02X%02X' % (b[3], b[2], b[1], b[0])
        else:
            hex_str = '00000013'  # NOP
        comma = ',' if i < bank_words - 1 else ' '
        w(f'        {i} => x"{hex_str}"{comma}\n')
    w("    );\n\n")


def write_quartz_entity(w, addr_bits, rom_words, in_path, data):
    """Write Quartz dual-port BRAM boot ROM entity.

    For rom_words <= 1024, uses a single RAM array.
    For rom_words > 1024, splits into 1024-word banks to avoid a
    Yosys MEMORY_LIBMAP assertion with GHDL-generated 2048+ word arrays.
    """
    n_banks = (rom_words + 1023) // 1024
    bank_words = 1024
    bank_addr_bits = 10  # log2(1024)

    w("-- Auto-generated Quartz boot ROM with embedded data — DO NOT EDIT\n")
    w(f"-- Source: {in_path}, {len(data)} bytes from binary\n")
    w(f"-- ROM size: {rom_words * 4} bytes = {rom_words} x 32-bit words")
    if n_banks > 1:
        w(f" ({n_banks} x {bank_words}-word banks)")
    w("\n")
    w("--\n")
    w("-- Dual-port BRAM: Port A = instruction fetch (read-only),\n")
    w("--                 Port B = data access (read/write with byte enables)\n")
    w("-- Unconditional synchronous reads for ECP5 DP16KD inference.\n")
    w("\n")
    w("library ieee;\n")
    w("use ieee.std_logic_1164.all;\n")
    w("use ieee.numeric_std.all;\n\n")
    w("entity quartz_boot_rom is\n")
    w("    port (\n")
    w("        clk     : in  std_logic;\n")
    w("        -- Port A: instruction fetch (read-only, word-aligned)\n")
    w("        addr_a  : in  std_logic_vector(31 downto 0);\n")
    w("        rdata_a : out std_logic_vector(31 downto 0);\n")
    w("        -- Port B: data access (read/write with byte enables)\n")
    w("        addr_b  : in  std_logic_vector(31 downto 0);\n")
    w("        wdata_b : in  std_logic_vector(31 downto 0);\n")
    w("        rdata_b : out std_logic_vector(31 downto 0);\n")
    w("        we_b    : in  std_logic;\n")
    w("        be_b    : in  std_logic_vector(3 downto 0)\n")
    w("    );\n")
    w("end entity quartz_boot_rom;\n\n")
    w("architecture rtl of quartz_boot_rom is\n\n")
    w(f"    constant ADDR_BITS : natural := {addr_bits};\n\n")

    if n_banks == 1:
        # Single bank — original pattern
        w(f"    type ram_t is array (0 to {rom_words - 1}) of std_logic_vector(31 downto 0);\n\n")
        write_ram_init(w, "ram", data, 0, rom_words)
        w("    signal rdata_a_reg : std_logic_vector(31 downto 0) := (others => '0');\n")
        w("    signal rdata_b_reg : std_logic_vector(31 downto 0) := (others => '0');\n\n")
        w("begin\n\n")

        w("    ---------------------------------------------------------------------------\n")
        w("    -- Port A: instruction fetch (read-only, unconditional sync read)\n")
        w("    ---------------------------------------------------------------------------\n")
        w("    process(clk)\n")
        w("        variable idx : integer;\n")
        w("    begin\n")
        w("        if rising_edge(clk) then\n")
        w("            idx := to_integer(unsigned(addr_a(ADDR_BITS+1 downto 2)));\n")
        w("            rdata_a_reg <= ram(idx);\n")
        w("        end if;\n")
        w("    end process;\n")
        w("    rdata_a <= rdata_a_reg;\n\n")

        w("    ---------------------------------------------------------------------------\n")
        w("    -- Port B: data access (read/write with byte enables)\n")
        w("    ---------------------------------------------------------------------------\n")
        w("    process(clk)\n")
        w("        variable idx : integer;\n")
        w("    begin\n")
        w("        if rising_edge(clk) then\n")
        w("            idx := to_integer(unsigned(addr_b(ADDR_BITS+1 downto 2)));\n")
        w("            rdata_b_reg <= ram(idx);\n")
        w("            if we_b = '1' then\n")
        w("                for i in 0 to 3 loop\n")
        w("                    if be_b(i) = '1' then\n")
        w("                        ram(idx)(i*8+7 downto i*8) <= wdata_b(i*8+7 downto i*8);\n")
        w("                    end if;\n")
        w("                end loop;\n")
        w("            end if;\n")
        w("        end if;\n")
        w("    end process;\n")
        w("    rdata_b <= rdata_b_reg;\n\n")
    else:
        # Multi-bank — split into 1024-word banks for Yosys compatibility
        bank_sel_hi = bank_addr_bits + 2  # +2 for byte→word addr
        bank_sel_lo = bank_sel_hi
        bank_sel_bits = (n_banks - 1).bit_length()
        if bank_sel_bits > 1:
            bank_sel_hi = bank_sel_lo + bank_sel_bits - 1

        w(f"    type ram_t is array (0 to {bank_words - 1}) of std_logic_vector(31 downto 0);\n\n")

        for b in range(n_banks):
            start = b * bank_words
            write_ram_init(w, f"ram_{b}", data, start, bank_words)

        for b in range(n_banks):
            w(f"    signal rdata_a_{b} : std_logic_vector(31 downto 0) := (others => '0');\n")
        for b in range(n_banks):
            w(f"    signal rdata_b_{b} : std_logic_vector(31 downto 0) := (others => '0');\n")
        w(f"    signal bank_sel_a : std_logic_vector({bank_sel_bits - 1} downto 0) := (others => '0');\n")
        w(f"    signal bank_sel_b : std_logic_vector({bank_sel_bits - 1} downto 0) := (others => '0');\n\n")

        w("begin\n\n")

        # Generate per-bank dual-port processes
        for b in range(n_banks):
            w(f"    ---------------------------------------------------------------------------\n")
            w(f"    -- Bank {b}: Port A read (instruction fetch)\n")
            w(f"    ---------------------------------------------------------------------------\n")
            w(f"    port_a_{b} : process(clk)\n")
            w(f"        variable idx : integer;\n")
            w(f"    begin\n")
            w(f"        if rising_edge(clk) then\n")
            w(f"            idx := to_integer(unsigned(addr_a({bank_addr_bits + 1} downto 2)));\n")
            w(f"            rdata_a_{b} <= ram_{b}(idx);\n")
            w(f"        end if;\n")
            w(f"    end process port_a_{b};\n\n")

            w(f"    ---------------------------------------------------------------------------\n")
            w(f"    -- Bank {b}: Port B read/write (data access)\n")
            w(f"    ---------------------------------------------------------------------------\n")
            w(f"    port_b_{b} : process(clk)\n")
            w(f"        variable idx : integer;\n")
            w(f"    begin\n")
            w(f"        if rising_edge(clk) then\n")
            w(f"            idx := to_integer(unsigned(addr_b({bank_addr_bits + 1} downto 2)));\n")
            w(f"            rdata_b_{b} <= ram_{b}(idx);\n")
            w(f"            if we_b = '1' and addr_b({bank_sel_hi} downto {bank_sel_lo}) = \"{b:0{bank_sel_bits}b}\" then\n")
            w(f"                for i in 0 to 3 loop\n")
            w(f"                    if be_b(i) = '1' then\n")
            w(f"                        ram_{b}(idx)(i*8+7 downto i*8) <= wdata_b(i*8+7 downto i*8);\n")
            w(f"                    end if;\n")
            w(f"                end loop;\n")
            w(f"            end if;\n")
            w(f"        end if;\n")
            w(f"    end process port_b_{b};\n\n")

        # Register bank select (same pipeline latency as BRAM read)
        w("    ---------------------------------------------------------------------------\n")
        w("    -- Bank select registers (pipelined with BRAM read latency)\n")
        w("    ---------------------------------------------------------------------------\n")
        w("    process(clk)\n")
        w("    begin\n")
        w("        if rising_edge(clk) then\n")
        w(f"            bank_sel_a <= addr_a({bank_sel_hi} downto {bank_sel_lo});\n")
        w(f"            bank_sel_b <= addr_b({bank_sel_hi} downto {bank_sel_lo});\n")
        w("        end if;\n")
        w("    end process;\n\n")

        # Output muxes
        w("    ---------------------------------------------------------------------------\n")
        w("    -- Output muxes\n")
        w("    ---------------------------------------------------------------------------\n")

        # Port A mux
        w("    rdata_a <= ")
        for b in range(n_banks - 1):
            w(f"rdata_a_{b} when bank_sel_a = \"{b:0{bank_sel_bits}b}\" else\n                ")
        w(f"rdata_a_{n_banks - 1};\n\n")

        # Port B mux
        w("    rdata_b <= ")
        for b in range(n_banks - 1):
            w(f"rdata_b_{b} when bank_sel_b = \"{b:0{bank_sel_bits}b}\" else\n                ")
        w(f"rdata_b_{n_banks - 1};\n\n")

    w("end architecture rtl;\n")


def write_spirit_entity(w, addr_bits, rom_words, in_path, data):
    """Write SPIRIT AXI4 boot ROM entity with CLINT and GPIO."""
    size_bytes = rom_words * 4
    w("-- Auto-generated SPIRIT AXI4 boot ROM with embedded data -- DO NOT EDIT\n")
    w(f"-- Source: {in_path}, {len(data)} bytes from binary\n")
    w(f"-- ROM size: {size_bytes} bytes = {rom_words} x 32-bit words\n")
    w("--\n")
    w("-- AXI4 slave interface (128-bit data bus)\n")
    w("-- Sequential single-word BRAM reads for ECP5 DP16KD inference\n")
    w("-- CLINT stub: mtime (0x0200BFF8), mtimecmp (0x02004000),"
      " msip (0x02000000)\n")
    w("-- GPIO register at 0xA0000030 (8-bit output)\n")
    w("\n")
    w("library ieee;\n")
    w("use ieee.std_logic_1164.all;\n")
    w("use ieee.numeric_std.all;\n")
    w("use work.axi4_pkg.all;\n\n")

    # Entity
    w("entity spirit_boot_rom is\n")
    w("    port (\n")
    w("        clk      : in  std_logic;\n")
    w("        rst      : in  std_logic;\n")
    w("        -- AXI4 slave\n")
    w("        axi_m2s  : in  axi4_m2s_t;\n")
    w("        axi_s2m  : out axi4_s2m_t;\n")
    w("        -- GPIO output\n")
    w("        gpio_out : out std_logic_vector(7 downto 0);\n")
    w("        -- Timer interrupt\n")
    w("        mtip_out : out std_logic;\n")
    w("        -- Software interrupt\n")
    w("        msip_out : out std_logic\n")
    w("    );\n")
    w("end entity spirit_boot_rom;\n\n")

    # Architecture
    w("architecture rtl of spirit_boot_rom is\n\n")

    # Constants
    w(f"    constant ADDR_BITS  : natural := {addr_bits};\n")
    w(f"    constant ROM_WORDS  : natural := {rom_words};\n\n")

    # Single RAM array (32-bit wide)
    w("    type ram_t is array (0 to ROM_WORDS-1)"
      " of std_logic_vector(31 downto 0);\n\n")
    write_ram_init(w, "ram", data, 0, rom_words)

    # BRAM read port (single-word, DP16KD-friendly)
    w("    -- BRAM read port (single-word sync read for DP16KD inference)\n")
    w(f"    signal bram_raddr : unsigned(ADDR_BITS-1 downto 0)"
      f" := (others => '0');\n")
    w("    signal bram_rdata : std_logic_vector(31 downto 0)"
      " := (others => '0');\n")
    w(f"    signal rd_base : unsigned(ADDR_BITS-1 downto 0)"
      f" := (others => '0');\n\n")

    # Latched read data from sequential BRAM reads
    w("    -- Latched read data from sequential BRAM reads\n")
    w("    signal rdata0 : std_logic_vector(31 downto 0)"
      " := (others => '0');\n")
    w("    signal rdata1 : std_logic_vector(31 downto 0)"
      " := (others => '0');\n")
    w("    signal rdata2 : std_logic_vector(31 downto 0)"
      " := (others => '0');\n\n")

    # BRAM write control
    w("    -- BRAM write control (driven by FSM)\n")
    w("    signal bram_we    : std_logic := '0';\n")
    w(f"    signal bram_waddr : unsigned(ADDR_BITS-1 downto 0)"
      f" := (others => '0');\n")
    w("    signal bram_wdata : std_logic_vector(31 downto 0)"
      " := (others => '0');\n")
    w("    signal bram_wbe   : std_logic_vector(3 downto 0)"
      " := (others => '0');\n\n")
    # Captured AXI write data/strobe for sequential BRAM writes
    w("    -- Captured AXI write data/strobes\n")
    w("    signal wr_wdata_reg : std_logic_vector(127 downto 0)"
      " := (others => '0');\n")
    w("    signal wr_wstrb_reg : std_logic_vector(15 downto 0)"
      " := (others => '0');\n")
    w(f"    signal wr_base_reg  : unsigned(ADDR_BITS-1 downto 0)"
      f" := (others => '0');\n\n")

    # AXI state machine (sequential BRAM read states)
    w("    type axi_state_t is (AXI_IDLE,\n")
    w("        AXI_RD_LAT, AXI_RD_W0, AXI_RD_W1, AXI_RD_W2, AXI_RD_W3,\n")
    w("        AXI_READ, AXI_READ_RESP,\n")
    w("        AXI_WR_W0, AXI_WR_W1, AXI_WR_W2, AXI_WR_W3,\n")
    w("        AXI_WRITE_RESP);\n")
    w("    signal axi_state : axi_state_t := AXI_IDLE;\n\n")

    # Latched address and ID
    w("    signal addr_reg : unsigned(63 downto 0) := (others => '0');\n")
    w("    signal id_reg   : std_logic_vector(AXI4_ID_WIDTH-1 downto 0)"
      " := (others => '0');\n\n")

    # CLINT registers
    w("    -- CLINT registers\n")
    w("    signal clint_mtime    : unsigned(63 downto 0)"
      " := (others => '0');\n")
    w("    signal clint_mtimecmp : unsigned(63 downto 0)"
      " := (others => '1');\n")
    w("    signal clint_msip     : std_logic_vector(63 downto 0)"
      " := (others => '0');\n\n")

    # GPIO register
    w("    -- GPIO register\n")
    w("    signal gpio_reg : std_logic_vector(7 downto 0)"
      " := (others => '0');\n\n")

    # begin
    w("begin\n\n")

    # Continuous outputs
    w("    gpio_out <= gpio_reg;\n")
    w("    mtip_out <= '1' when clint_mtime >= clint_mtimecmp"
      " else '0';\n")
    w("    msip_out <= clint_msip(0);\n\n")

    # BRAM Port A: single-word sync read
    w("    -----------------------------------------------------------"
      "--------------------\n")
    w("    -- BRAM Port A: single-word sync read (DP16KD-friendly)\n")
    w("    -- Address driven by FSM; reads one word per cycle.\n")
    w("    -----------------------------------------------------------"
      "--------------------\n")
    w("    port_a : process(clk)\n")
    w("    begin\n")
    w("        if rising_edge(clk) then\n")
    w("            bram_rdata <= ram(to_integer(bram_raddr));\n")
    w("        end if;\n")
    w("    end process port_a;\n\n")

    # BRAM Port B: write with byte enables (quartz-proven pattern)
    w("    -----------------------------------------------------------"
      "--------------------\n")
    w("    -- BRAM Port B: write with byte enables"
      " (quartz-proven DP16KD inference)\n")
    w("    -----------------------------------------------------------"
      "--------------------\n")
    w("    port_b : process(clk)\n")
    w("        variable idx : integer;\n")
    w("    begin\n")
    w("        if rising_edge(clk) then\n")
    w("            idx := to_integer(bram_waddr);\n")
    w("            if bram_we = '1' then\n")
    w("                for i in 0 to 3 loop\n")
    w("                    if bram_wbe(i) = '1' then\n")
    w("                        ram(idx)(i*8+7 downto i*8)"
      " <= bram_wdata(i*8+7 downto i*8);\n")
    w("                    end if;\n")
    w("                end loop;\n")
    w("            end if;\n")
    w("        end if;\n")
    w("    end process port_b;\n\n")

    # AXI4 state machine
    w("    -----------------------------------------------------------"
      "--------------------\n")
    w("    -- AXI4 slave state machine\n")
    w("    -- BRAM reads: sequential 4-word path"
      " (RD_LAT -> W0 -> W1 -> W2 -> W3)\n")
    w("    -- Non-BRAM reads (CLINT/GPIO): immediate path (AXI_READ)\n")
    w("    -----------------------------------------------------------"
      "--------------------\n")
    w("    axi_fsm : process(clk)\n")
    w("        variable clint_off  : unsigned(15 downto 0);\n")
    # clint_data variable removed: byte-lane logic is now per-register
    w("        variable wr_base    : unsigned(ADDR_BITS-1 downto 0);\n")
    w("        variable rd_base_v  : unsigned(ADDR_BITS-1 downto 0);\n")
    w("    begin\n")
    w("        if rising_edge(clk) then\n")
    w("            if rst = '1' then\n")
    w("                axi_state   <= AXI_IDLE;\n")
    w("                axi_s2m     <= AXI4_S2M_INIT;\n")
    w("                addr_reg    <= (others => '0');\n")
    w("                id_reg      <= (others => '0');\n")
    w("                clint_mtime <= (others => '0');\n")
    w("                clint_mtimecmp <= (others => '1');\n")
    w("                clint_msip  <= (others => '0');\n")
    w("                gpio_reg    <= (others => '0');\n")
    w("                bram_raddr  <= (others => '0');\n")
    w("                rd_base     <= (others => '0');\n")
    w("                rdata0      <= (others => '0');\n")
    w("                rdata1      <= (others => '0');\n")
    w("                rdata2      <= (others => '0');\n")
    w("                bram_we     <= '0';\n")
    w("                bram_waddr  <= (others => '0');\n")
    w("                bram_wdata  <= (others => '0');\n")
    w("                bram_wbe    <= (others => '0');\n")
    w("                wr_wdata_reg <= (others => '0');\n")
    w("                wr_wstrb_reg <= (others => '0');\n")
    w("                wr_base_reg  <= (others => '0');\n")
    w("            else\n")
    w("                -- Default: clear BRAM write enable\n")
    w("                bram_we <= '0';\n\n")
    w("                -- mtime increments every cycle\n")
    w("                clint_mtime <= clint_mtime + 1;\n\n")
    w("                case axi_state is\n\n")

    # AXI_IDLE
    w("                    when AXI_IDLE =>\n")
    w("                        axi_s2m.arready <= '1';\n")
    w("                        axi_s2m.awready <= '1';\n")
    w("                        axi_s2m.wready  <= '1';\n")
    w("                        axi_s2m.rvalid  <= '0';\n")
    w("                        axi_s2m.bvalid  <= '0';\n\n")
    w("                        if axi_m2s.arvalid = '1' then\n")
    w("                            -- Accept read request\n")
    w("                            addr_reg <= unsigned(axi_m2s.araddr);\n")
    w("                            id_reg   <= axi_m2s.arid;\n")
    w("                            axi_s2m.arready <= '0';\n")
    w("                            axi_s2m.awready <= '0';\n")
    w("                            axi_s2m.wready  <= '0';\n\n")
    w("                            if axi_m2s.araddr(31 downto 16)"
      " = x\"8000\" then\n")
    w("                                -- BRAM read: start sequential"
      " 4-word read\n")
    w("                                rd_base_v := unsigned(\n")
    w("                                    axi_m2s.araddr"
      f"(ADDR_BITS+1 downto 2));\n")
    w("                                rd_base_v(1 downto 0) := \"00\";\n")
    w("                                rd_base    <= rd_base_v;\n")
    w("                                bram_raddr <= rd_base_v;\n")
    w("                                axi_state  <= AXI_RD_LAT;\n")
    w("                            else\n")
    w("                                -- Non-BRAM (CLINT/GPIO):"
      " respond next cycle\n")
    w("                                axi_state <= AXI_READ;\n")
    w("                            end if;\n\n")

    w("                        elsif axi_m2s.awvalid = '1'"
      " and axi_m2s.wvalid = '1' then\n")
    w("                            -- Accept write\n")
    w("                            addr_reg <= unsigned(axi_m2s.awaddr);\n")
    w("                            id_reg   <= axi_m2s.awid;\n")
    w("                            axi_s2m.arready <= '0';\n")
    w("                            axi_s2m.awready <= '0';\n")
    w("                            axi_s2m.wready  <= '0';\n\n")

    # BRAM write — capture data/strobe, start sequential 4-word write
    w("                            if axi_m2s.awaddr(31 downto 16)"
      " = x\"8000\" then\n")
    w("                                -- BRAM write: capture and start"
      " sequential write\n")
    w("                                wr_base := unsigned(\n")
    w("                                    axi_m2s.awaddr"
      f"(ADDR_BITS+1 downto 2));\n")
    w("                                wr_base(1 downto 0) := \"00\";\n")
    w("                                wr_base_reg  <= wr_base;\n")
    w("                                wr_wdata_reg <= axi_m2s.wdata;\n")
    w("                                wr_wstrb_reg <= axi_m2s.wstrb;\n")
    w("                                -- Set up word 0 write\n")
    w("                                bram_waddr <= wr_base;\n")
    w("                                bram_wdata <= axi_m2s.wdata"
      "(31 downto 0);\n")
    w("                                bram_wbe   <= axi_m2s.wstrb"
      "(3 downto 0);\n")
    w("                                if axi_m2s.wstrb(3 downto 0)"
      " /= \"0000\" then\n")
    w("                                    bram_we <= '1';\n")
    w("                                end if;\n")
    w("                                axi_state <= AXI_WR_W0;\n\n")

    # CLINT write
    w("                            elsif axi_m2s.awaddr(31 downto 16)"
      " = x\"0200\" then\n")
    w("                                clint_off := unsigned(\n")
    w("                                    axi_m2s.awaddr(15 downto 0));\n")
    w("                                -- Extract write data from correct"
      " byte lane per\n")
    w("                                -- register's natural address:\n")
    w("                                --   mtime    @ 0xBFF8"
      " -> upper 64 bits\n")
    w("                                --   mtimecmp @ 0x4000"
      " -> lower 64 bits\n")
    w("                                --   msip     @ 0x0000"
      " -> lower 64 bits\n")
    w("                                if clint_off >= x\"BFF0\""
      " and clint_off <= x\"BFFF\" then\n")
    w("                                    clint_mtime"
      " <= unsigned(\n")
    w("                                        axi_m2s.wdata"
      "(127 downto 64));\n")
    w("                                elsif clint_off >= x\"4000\""
      " and clint_off <= x\"400F\" then\n")
    w("                                    clint_mtimecmp"
      " <= unsigned(\n")
    w("                                        axi_m2s.wdata"
      "(63 downto 0));\n")
    w("                                elsif clint_off >= x\"0000\""
      " and clint_off <= x\"000F\" then\n")
    w("                                    clint_msip"
      " <= axi_m2s.wdata(63 downto 0);\n")
    w("                                end if;\n\n")

    # GPIO write
    w("                            elsif axi_m2s.awaddr(31 downto 8)"
      " = x\"A00000\"\n")
    w("                                  and axi_m2s.awaddr(7 downto 0)"
      " = x\"30\" then\n")
    w("                                gpio_reg <= axi_m2s.wdata"
      "(7 downto 0);\n\n")
    w("                            end if;\n\n")
    w("                            -- CLINT/GPIO: immediate write response\n")
    w("                            if axi_m2s.awaddr(31 downto 16)"
      " /= x\"8000\" then\n")
    w("                                axi_s2m.bid    <= axi_m2s.awid;\n")
    w("                                axi_s2m.bresp  <= AXI_RESP_OKAY;\n")
    w("                                axi_s2m.bvalid <= '1';\n")
    w("                                axi_state <= AXI_WRITE_RESP;\n")
    w("                            end if;\n\n")
    w("                        end if;\n\n")

    # Sequential BRAM write states
    # IDLE sets up word 0 write; W0-W2 set up next word; W3 issues bvalid.
    # port_b executes write one cycle after signals are set.
    w("                    when AXI_WR_W0 =>\n")
    w("                        -- Word 0 write active; set up word 1\n")
    w("                        bram_waddr <= wr_base_reg + 1;\n")
    w("                        bram_wdata <= wr_wdata_reg"
      "(63 downto 32);\n")
    w("                        bram_wbe   <= wr_wstrb_reg"
      "(7 downto 4);\n")
    w("                        if wr_wstrb_reg(7 downto 4)"
      " /= \"0000\" then\n")
    w("                            bram_we <= '1';\n")
    w("                        end if;\n")
    w("                        axi_state <= AXI_WR_W1;\n\n")

    w("                    when AXI_WR_W1 =>\n")
    w("                        -- Word 1 write active; set up word 2\n")
    w("                        bram_waddr <= wr_base_reg + 2;\n")
    w("                        bram_wdata <= wr_wdata_reg"
      "(95 downto 64);\n")
    w("                        bram_wbe   <= wr_wstrb_reg"
      "(11 downto 8);\n")
    w("                        if wr_wstrb_reg(11 downto 8)"
      " /= \"0000\" then\n")
    w("                            bram_we <= '1';\n")
    w("                        end if;\n")
    w("                        axi_state <= AXI_WR_W2;\n\n")

    w("                    when AXI_WR_W2 =>\n")
    w("                        -- Word 2 write active; set up word 3\n")
    w("                        bram_waddr <= wr_base_reg + 3;\n")
    w("                        bram_wdata <= wr_wdata_reg"
      "(127 downto 96);\n")
    w("                        bram_wbe   <= wr_wstrb_reg"
      "(15 downto 12);\n")
    w("                        if wr_wstrb_reg(15 downto 12)"
      " /= \"0000\" then\n")
    w("                            bram_we <= '1';\n")
    w("                        end if;\n")
    w("                        axi_state <= AXI_WR_W3;\n\n")

    w("                    when AXI_WR_W3 =>\n")
    w("                        -- Word 3 write active; issue response\n")
    w("                        axi_s2m.bid    <= id_reg;\n")
    w("                        axi_s2m.bresp  <= AXI_RESP_OKAY;\n")
    w("                        axi_s2m.bvalid <= '1';\n")
    w("                        axi_state <= AXI_WRITE_RESP;\n\n")

    # Sequential BRAM read states
    # Timing: IDLE sets bram_raddr=base+0.
    #   RD_LAT: port_a reads ram(base+0); set bram_raddr=base+1.
    #   RD_W0: bram_rdata=ram(base+0); latch rdata0; set bram_raddr=base+2.
    #   RD_W1: bram_rdata=ram(base+1); latch rdata1; set bram_raddr=base+3.
    #   RD_W2: bram_rdata=ram(base+2); latch rdata2.
    #   RD_W3: bram_rdata=ram(base+3); compose rdata; set rvalid.
    w("                    when AXI_RD_LAT =>\n")
    w("                        -- BRAM pipeline: port_a reading"
      " ram(base+0)\n")
    w("                        bram_raddr <= rd_base + 1;\n")
    w("                        axi_state  <= AXI_RD_W0;\n\n")

    w("                    when AXI_RD_W0 =>\n")
    w("                        -- bram_rdata = ram(base+0)\n")
    w("                        rdata0     <= bram_rdata;\n")
    w("                        bram_raddr <= rd_base + 2;\n")
    w("                        axi_state  <= AXI_RD_W1;\n\n")

    w("                    when AXI_RD_W1 =>\n")
    w("                        -- bram_rdata = ram(base+1)\n")
    w("                        rdata1     <= bram_rdata;\n")
    w("                        bram_raddr <= rd_base + 3;\n")
    w("                        axi_state  <= AXI_RD_W2;\n\n")

    w("                    when AXI_RD_W2 =>\n")
    w("                        -- bram_rdata = ram(base+2)\n")
    w("                        rdata2     <= bram_rdata;\n")
    w("                        axi_state  <= AXI_RD_W3;\n\n")

    w("                    when AXI_RD_W3 =>\n")
    w("                        -- bram_rdata = ram(base+3);"
      " compose 128-bit response\n")
    w("                        axi_s2m.rid   <= id_reg;\n")
    w("                        axi_s2m.rresp <= AXI_RESP_OKAY;\n")
    w("                        axi_s2m.rlast <= '1';\n")
    w("                        axi_s2m.rvalid <= '1';\n")
    w("                        axi_s2m.rdata(31 downto 0)   <= rdata0;\n")
    w("                        axi_s2m.rdata(63 downto 32)  <= rdata1;\n")
    w("                        axi_s2m.rdata(95 downto 64)  <= rdata2;\n")
    w("                        axi_s2m.rdata(127 downto 96)"
      " <= bram_rdata;\n")
    w("                        axi_state <= AXI_READ_RESP;\n\n")

    # AXI_READ: non-BRAM reads (CLINT/GPIO)
    w("                    when AXI_READ =>\n")
    w("                        -- Non-BRAM read response"
      " (CLINT/GPIO)\n")
    w("                        axi_s2m.rid   <= id_reg;\n")
    w("                        axi_s2m.rresp <= AXI_RESP_OKAY;\n")
    w("                        axi_s2m.rlast <= '1';\n")
    w("                        axi_s2m.rvalid <= '1';\n\n")

    w("                        if addr_reg(31 downto 16)"
      " = unsigned'(x\"0200\") then\n")
    w("                            clint_off := addr_reg(15 downto 0);\n")
    w("                            -- Byte-lane placement per register's"
      " natural address:\n")
    w("                            --   mtime    @ 0xBFF8"
      " -> upper 64 bits (byte offset 8)\n")
    w("                            --   mtimecmp @ 0x4000"
      " -> lower 64 bits (byte offset 0)\n")
    w("                            --   msip     @ 0x0000"
      " -> lower 64 bits (byte offset 0)\n")
    w("                            if clint_off >= x\"BFF0\""
      " and clint_off <= x\"BFFF\" then\n")
    w("                                axi_s2m.rdata"
      " <= std_logic_vector(clint_mtime)\n")
    w("                                                 "
      "& (63 downto 0 => '0');\n")
    w("                            elsif clint_off >= x\"4000\""
      " and clint_off <= x\"400F\" then\n")
    w("                                axi_s2m.rdata"
      " <= (127 downto 64 => '0')\n")
    w("                                                 "
      "& std_logic_vector(clint_mtimecmp);\n")
    w("                            elsif clint_off >= x\"0000\""
      " and clint_off <= x\"000F\" then\n")
    w("                                axi_s2m.rdata"
      " <= (127 downto 64 => '0')\n")
    w("                                                 "
      "& clint_msip;\n")
    w("                            else\n")
    w("                                axi_s2m.rdata"
      " <= (others => '0');\n")
    w("                            end if;\n\n")

    w("                        elsif addr_reg(31 downto 8)"
      " = unsigned'(x\"A00000\")\n")
    w("                              and addr_reg(7 downto 0)"
      " = x\"30\" then\n")
    w("                            axi_s2m.rdata <= (127 downto 8 => '0')"
      " & gpio_reg;\n\n")

    w("                        else\n")
    w("                            axi_s2m.rdata <= (others => '0');\n")
    w("                        end if;\n\n")

    w("                        axi_state <= AXI_READ_RESP;\n\n")

    # AXI_READ_RESP
    w("                    when AXI_READ_RESP =>\n")
    w("                        if axi_m2s.rready = '1' then\n")
    w("                            axi_s2m.rvalid <= '0';\n")
    w("                            axi_state <= AXI_IDLE;\n")
    w("                        end if;\n\n")

    # AXI_WRITE_RESP
    w("                    when AXI_WRITE_RESP =>\n")
    w("                        if axi_m2s.bready = '1' then\n")
    w("                            axi_s2m.bvalid <= '0';\n")
    w("                            axi_state <= AXI_IDLE;\n")
    w("                        end if;\n\n")

    w("                end case;\n")
    w("            end if;\n")
    w("        end if;\n")
    w("    end process axi_fsm;\n\n")

    w("end architecture rtl;\n")


def main():
    parser = argparse.ArgumentParser(
        description='Generate boot ROM VHDL for Quartz or SPIRIT')
    parser.add_argument('--arch', required=True, choices=['quartz', 'spirit'],
                        help='Target architecture')
    parser.add_argument('input_bin', help='Input binary file')
    parser.add_argument('output_vhd', help='Output VHDL file')
    parser.add_argument('size_bytes', nargs='?', type=int, default=4096,
                        help='ROM size in bytes (default: 4096)')
    args = parser.parse_args()

    if args.arch == 'spirit':
        assert args.size_bytes % 16 == 0, \
            "ROM size must be a multiple of 16 bytes"

    data = load_binary(args.input_bin)
    rom_words = args.size_bytes // 4
    addr_bits = (rom_words - 1).bit_length()

    with open(args.output_vhd, 'w') as f:
        w = f.write
        if args.arch == 'quartz':
            write_quartz_entity(w, addr_bits, rom_words, args.input_bin, data)
        else:
            write_spirit_entity(w, addr_bits, rom_words, args.input_bin, data)

    print(f"Generated {args.output_vhd}: {rom_words} x 32-bit words "
          f"({args.size_bytes} bytes ROM, {len(data)} bytes from binary)")


if __name__ == '__main__':
    main()
