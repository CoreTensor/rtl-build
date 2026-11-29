-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: Apache-2.0
--
-- Testbench for ECP5 Benchy
-- Uses fast generics for quick simulation.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_benchy is
end entity tb_benchy;

architecture sim of tb_benchy is

    constant C_CLK_FREQ : positive := 100;
    constant C_BLINK_HZ : positive := 10;
    constant C_WRAP     : positive := C_CLK_FREQ / C_BLINK_HZ;  -- 10 cycles per step
    constant C_CLK_PER  : time     := 10 ns;

    signal clk   : std_logic := '0';
    signal led    : std_logic_vector(7 downto 0);
    signal done   : boolean := false;

begin

    -- Clock generator
    clk <= not clk after C_CLK_PER / 2 when not done else '0';

    uut: entity work.benchy
        generic map (
            G_CLK_FREQ_HZ => C_CLK_FREQ,
            G_BLINK_HZ    => C_BLINK_HZ
        )
        port map (
            clk_i => clk,
            led_o => led
        );

    stim: process
        variable prev_led  : std_logic_vector(7 downto 0);
        variable changes   : natural := 0;
        variable zeros     : natural := 0;
    begin
        -- Wait for initial state to settle
        wait for C_CLK_PER;
        prev_led := led;

        -- Initial state: shift_reg = 00000001, led = NOT shift_reg = 11111110
        assert led = "11111110"
            report "FAIL: initial LED state should be 11111110, got " &
                   to_string(led)
            severity failure;

        -- Run through several blink steps and verify the pattern changes
        for i in 1 to 14 loop
            -- Wait one full wrap period
            wait for C_CLK_PER * C_WRAP;

            if led /= prev_led then
                changes := changes + 1;
            end if;
            prev_led := led;
        end loop;

        -- Expect the pattern to have changed at each step
        assert changes = 14
            report "FAIL: expected 14 LED changes, got " &
                   integer'image(changes)
            severity failure;

        -- Verify exactly one LED is lit (active-low: exactly one bit is '0')
        -- This checks the walking-one pattern is maintained
        zeros := 0;
        for b in led'range loop
            if led(b) = '0' then
                zeros := zeros + 1;
            end if;
        end loop;
        assert zeros = 1
            report "FAIL: expected exactly 1 lit LED, got " &
                   integer'image(zeros)
            severity failure;

        -- Verify knight rider bounce completes a full cycle (period=14):
        --   Steps 1-7: shift left to "10000000"
        --   Step 8: bounce, shift_reg = "01000000"
        --   Steps 9-14: shift right back to "00000001"
        -- So led = NOT "00000001" = "11111110" (back to start)
        assert led = "11111110"
            report "FAIL: after 14 steps expected LED=11111110, got " &
                   to_string(led)
            severity failure;

        report "PASS: benchy testbench completed successfully";
        done <= true;
        wait;
    end process;

end architecture sim;
