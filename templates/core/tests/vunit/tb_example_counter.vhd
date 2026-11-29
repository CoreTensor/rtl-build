-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: Apache-2.0
--
-- tb_example_counter.vhd
-- Standard: VHDL-2008
-- Self-checking testbench: GHDL exit status 0 means pass.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_example_counter is
end entity tb_example_counter;

architecture sim of tb_example_counter is
    signal clk   : std_logic := '0';
    signal rst   : std_logic := '1';
    signal en    : std_logic := '0';
    signal count : std_logic_vector(7 downto 0);
    signal done  : boolean := false;
begin
    clk <= not clk after 5 ns when not done;

    dut : entity work.example_counter
        generic map (G_WIDTH => 8)
        port map (clk_i => clk, rst_i => rst, en_i => en, count_o => count);

    stim : process
    begin
        wait until rising_edge(clk);
        rst <= '0';
        en  <= '1';
        for i in 1 to 10 loop
            wait until rising_edge(clk);
        end loop;
        wait for 1 ns;
        assert unsigned(count) = 10
            report "count = " & integer'image(to_integer(unsigned(count))) &
                   ", expected 10"
            severity failure;
        en <= '0';
        wait until rising_edge(clk);
        wait for 1 ns;
        assert unsigned(count) = 10 report "count advanced while disabled"
            severity failure;
        report "PASS: example_counter";
        done <= true;
        wait;
    end process;
end architecture sim;
