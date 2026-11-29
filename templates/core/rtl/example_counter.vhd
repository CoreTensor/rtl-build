-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: Apache-2.0
--
-- example_counter.vhd
-- Standard: VHDL-2008
-- Minimal synchronous counter used to self-test the rtl-build template.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity example_counter is
    generic (
        G_WIDTH : positive := 8
    );
    port (
        clk_i   : in  std_logic;
        rst_i   : in  std_logic;
        en_i    : in  std_logic;
        count_o : out std_logic_vector(G_WIDTH - 1 downto 0)
    );
end entity example_counter;

architecture rtl of example_counter is
    signal count_r : unsigned(G_WIDTH - 1 downto 0) := (others => '0');
begin
    process (clk_i)
    begin
        if rising_edge(clk_i) then
            if rst_i = '1' then
                count_r <= (others => '0');
            elsif en_i = '1' then
                count_r <= count_r + 1;
            end if;
        end if;
    end process;

    count_o <= std_logic_vector(count_r);
end architecture rtl;
