-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: Apache-2.0
--
-- Standalone UART transmitter for ECP5 FPGA bench tests
-- 8N1 format, single-byte at a time, oversampled baud counter

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity uart_tx is
    generic (
        G_CLK_FREQ_HZ : natural := 24_000_000;
        G_BAUD        : natural := 115200
    );
    port (
        clk      : in  std_logic;
        rst      : in  std_logic;
        tx_data  : in  std_logic_vector(7 downto 0);
        tx_start : in  std_logic;
        tx_busy  : out std_logic;
        tx_pin   : out std_logic
    );
end entity uart_tx;

architecture rtl of uart_tx is
    constant CLKS_PER_BIT : natural := G_CLK_FREQ_HZ / G_BAUD;

    type state_t is (ST_IDLE, ST_START, ST_DATA, ST_STOP);
    signal state   : state_t := ST_IDLE;
    signal baud_cnt : natural range 0 to CLKS_PER_BIT - 1 := 0;
    signal bit_idx  : natural range 0 to 7 := 0;
    signal shift_r  : std_logic_vector(7 downto 0) := (others => '0');
begin

    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                state   <= ST_IDLE;
                tx_pin  <= '1';
                tx_busy <= '0';
                baud_cnt <= 0;
                bit_idx  <= 0;
            else
                case state is
                    when ST_IDLE =>
                        tx_pin  <= '1';
                        tx_busy <= '0';
                        if tx_start = '1' then
                            shift_r  <= tx_data;
                            state    <= ST_START;
                            tx_busy  <= '1';
                            baud_cnt <= 0;
                        end if;

                    when ST_START =>
                        tx_pin <= '0';  -- start bit
                        if baud_cnt = CLKS_PER_BIT - 1 then
                            baud_cnt <= 0;
                            bit_idx  <= 0;
                            state    <= ST_DATA;
                        else
                            baud_cnt <= baud_cnt + 1;
                        end if;

                    when ST_DATA =>
                        tx_pin <= shift_r(bit_idx);
                        if baud_cnt = CLKS_PER_BIT - 1 then
                            baud_cnt <= 0;
                            if bit_idx = 7 then
                                state <= ST_STOP;
                            else
                                bit_idx <= bit_idx + 1;
                            end if;
                        else
                            baud_cnt <= baud_cnt + 1;
                        end if;

                    when ST_STOP =>
                        tx_pin <= '1';  -- stop bit
                        if baud_cnt = CLKS_PER_BIT - 1 then
                            state <= ST_IDLE;
                        else
                            baud_cnt <= baud_cnt + 1;
                        end if;
                end case;
            end if;
        end if;
    end process;

end architecture rtl;
