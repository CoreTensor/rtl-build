-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: Apache-2.0
--
-- ECP5 Evaluation Board "Benchy"
-- First FPGA bring-up for the CoreTensor ECP5 flow: proves toolchain + board work end-to-end.
-- Self-contained — no dependencies on any other CoreTensor RTL.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity benchy is
    generic (
        G_CLK_FREQ_HZ : positive := 12_000_000;
        G_BLINK_HZ    : positive := 2
    );
    port (
        clk_i : in  std_logic;
        led_o : out std_logic_vector(7 downto 0)
    );
end entity benchy;

architecture rtl of benchy is

    constant C_WRAP : positive := G_CLK_FREQ_HZ / G_BLINK_HZ;

    signal counter   : unsigned(23 downto 0) := (others => '0');
    signal shift_reg : std_logic_vector(7 downto 0) := "00000001";
    signal direction : std_logic := '0';  -- 0 = left, 1 = right

begin

    process (clk_i)
    begin
        if rising_edge(clk_i) then
            if to_integer(counter) = C_WRAP - 1 then
                counter <= (others => '0');

                -- Knight Rider / Larson scanner pattern
                if direction = '0' then
                    if shift_reg = "10000000" then
                        direction <= '1';
                        shift_reg <= "01000000";
                    else
                        shift_reg <= shift_reg(6 downto 0) & '0';
                    end if;
                else
                    if shift_reg = "00000001" then
                        direction <= '0';
                        shift_reg <= "00000010";
                    else
                        shift_reg <= '0' & shift_reg(7 downto 1);
                    end if;
                end if;
            else
                counter <= counter + 1;
            end if;
        end if;
    end process;

    -- Active-low LEDs on ECP5-EVN
    led_o <= not shift_reg;

end architecture rtl;
