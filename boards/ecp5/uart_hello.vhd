-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: Apache-2.0
--
-- UART Hello bench test — sends "Hello, FPGA!\r\n" every ~1 second
-- LED[0] = heartbeat blink, LED[7] = TX active

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity uart_hello is
    generic (
        G_CLK_FREQ_HZ : natural := 24_000_000
    );
    port (
        sys_clk  : in  std_logic;
        pll_lock : in  std_logic;
        led_o    : out std_logic_vector(7 downto 0);
        uart_tx  : out std_logic
    );
end entity uart_hello;

architecture rtl of uart_hello is
    -- "Hello, FPGA!\r\n"
    constant MSG_LEN : natural := 14;
    type msg_array_t is array(0 to MSG_LEN - 1) of std_logic_vector(7 downto 0);
    constant MSG : msg_array_t := (
        x"48", x"65", x"6C", x"6C", x"6F", x"2C", x"20",  -- "Hello, "
        x"46", x"50", x"47", x"41", x"21",                  -- "FPGA!"
        x"0D", x"0A"                                          -- "\r\n"
    );

    -- Reset synchronizer
    signal rst_sr : std_logic_vector(3 downto 0) := (others => '1');
    signal rst    : std_logic;

    -- UART signals
    signal tx_data  : std_logic_vector(7 downto 0) := (others => '0');
    signal tx_start : std_logic := '0';
    signal tx_busy  : std_logic;

    -- FSM
    type state_t is (ST_IDLE, ST_SEND, ST_WAIT);
    signal state   : state_t := ST_IDLE;
    signal char_idx : natural range 0 to MSG_LEN - 1 := 0;

    -- Delay counter (~1 second)
    constant DELAY_TICKS : natural := G_CLK_FREQ_HZ;
    signal delay_cnt : natural range 0 to DELAY_TICKS - 1 := 0;

    -- Heartbeat (toggle ~2 Hz)
    constant HEARTBEAT_TICKS : natural := G_CLK_FREQ_HZ / 4;
    signal hb_cnt : natural range 0 to HEARTBEAT_TICKS - 1 := 0;
    signal hb_led : std_logic := '1';

    -- LED active-low
    signal led_r : std_logic_vector(7 downto 0) := (others => '1');
begin

    -- Reset: hold until PLL locks
    process(sys_clk)
    begin
        if rising_edge(sys_clk) then
            rst_sr <= rst_sr(2 downto 0) & (not pll_lock);
        end if;
    end process;
    rst <= rst_sr(3);

    -- UART transmitter
    u_tx : entity work.uart_tx
        generic map (
            G_CLK_FREQ_HZ => G_CLK_FREQ_HZ,
            G_BAUD        => 115200
        )
        port map (
            clk      => sys_clk,
            rst      => rst,
            tx_data  => tx_data,
            tx_start => tx_start,
            tx_busy  => tx_busy,
            tx_pin   => uart_tx
        );

    -- Message FSM
    process(sys_clk)
    begin
        if rising_edge(sys_clk) then
            if rst = '1' then
                state    <= ST_IDLE;
                char_idx <= 0;
                tx_start <= '0';
                delay_cnt <= 0;
            else
                tx_start <= '0';

                case state is
                    when ST_IDLE =>
                        if delay_cnt = DELAY_TICKS - 1 then
                            delay_cnt <= 0;
                            char_idx  <= 0;
                            state     <= ST_SEND;
                        else
                            delay_cnt <= delay_cnt + 1;
                        end if;

                    when ST_SEND =>
                        if tx_busy = '0' then
                            tx_data  <= MSG(char_idx);
                            tx_start <= '1';
                            state    <= ST_WAIT;
                        end if;

                    when ST_WAIT =>
                        if tx_busy = '0' and tx_start = '0' then
                            if char_idx = MSG_LEN - 1 then
                                state <= ST_IDLE;
                            else
                                char_idx <= char_idx + 1;
                                state    <= ST_SEND;
                            end if;
                        end if;
                end case;
            end if;
        end if;
    end process;

    -- Heartbeat LED
    process(sys_clk)
    begin
        if rising_edge(sys_clk) then
            if rst = '1' then
                hb_cnt <= 0;
                hb_led <= '1';
            else
                if hb_cnt = HEARTBEAT_TICKS - 1 then
                    hb_cnt <= 0;
                    hb_led <= not hb_led;
                else
                    hb_cnt <= hb_cnt + 1;
                end if;
            end if;
        end if;
    end process;

    -- LED outputs (active-low)
    led_r(0) <= hb_led;
    led_r(6 downto 1) <= (others => '1');  -- off
    led_r(7) <= '1' when state = ST_IDLE else '0';  -- TX active indicator
    led_o <= led_r;

end architecture rtl;
