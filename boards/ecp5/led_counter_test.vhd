-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: Apache-2.0
--
-- led_counter_test.vhd
-- Minimal test: all 8 LEDs blink at different rates from a counter.
-- No SPI, no AXI, no FSM. Pure counter → LEDs.
-- If this doesn't light all LEDs, the issue is in the PLL/pin/LPF layer.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity led_counter_test is
    port (
        sys_clk  : in  std_logic;
        pll_lock : in  std_logic;
        led_o    : out std_logic_vector(7 downto 0);

        spi_sclk : out std_logic;
        spi_cs_n : out std_logic;
        spi_io_o : out std_logic_vector(3 downto 0);
        spi_io_i : in  std_logic_vector(3 downto 0);
        spi_io_t : out std_logic_vector(3 downto 0)
    );
end entity led_counter_test;

architecture rtl of led_counter_test is
    signal cnt : unsigned(27 downto 0) := (others => '0');
begin

    process(sys_clk)
    begin
        if rising_edge(sys_clk) then
            cnt <= cnt + 1;
        end if;
    end process;

    -- All 8 LEDs blink at different rates (active-low)
    led_o <= not std_logic_vector(cnt(27 downto 20));

    -- SPI pins inactive
    spi_sclk <= '0';
    spi_cs_n <= '1';
    spi_io_o <= "0000";
    spi_io_t <= "1111";

end architecture rtl;
