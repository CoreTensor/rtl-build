-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: Apache-2.0
--
-- Pure RTL SPI Flash JEDEC ID Reader (No CPU)
-- VHDL-2008
--
-- Eliminates CPU/AXI/SoC variables entirely. A standalone state machine
-- sends the JEDEC Read ID command (0x9F) over SPI and displays the
-- manufacturer, memory type, and capacity bytes on LEDs.
--
-- SPI Mode 0: CPOL=0, CPHA=0 (data setup on falling edge, sampled on rising)
-- Clock: sys_clk/24 = 1 MHz SPI clock (conservative for bring-up)
--
-- LED protocol:
--   Success (manufacturer = 0xC2 Macronix): knight rider sweep
--   Otherwise: cycle sync marker + manufacturer + type + capacity on LEDs

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity flash_test_top is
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
end entity flash_test_top;

architecture rtl of flash_test_top is

    -- Clock divider: 24 MHz / 24 = 1 MHz SPI clock
    -- Half-period = 12 cycles
    constant C_HALF_PERIOD : natural := 12;

    -- Reset
    signal rst_n     : std_logic := '0';
    signal rst_sync  : std_logic_vector(1 downto 0) := "00";
    signal rst_cnt   : unsigned(4 downto 0) := (others => '0');

    -- High-level FSM
    type state_t is (
        S_RESET,
        S_CS_LO,
        S_XFER_CMD,
        S_XFER_MFR,
        S_XFER_TYPE,
        S_XFER_CAP,
        S_CS_HI,
        S_DISPLAY
    );
    signal state : state_t := S_RESET;

    -- SPI byte transfer sub-FSM
    type spi_state_t is (SPI_IDLE, SPI_SETUP, SPI_CLK_HI, SPI_CLK_LO);
    signal spi_state  : spi_state_t := SPI_IDLE;
    signal bit_cnt    : unsigned(2 downto 0) := (others => '0');
    signal clk_cnt    : unsigned(3 downto 0) := (others => '0');
    signal tx_shift   : std_logic_vector(7 downto 0) := (others => '0');
    signal rx_shift   : std_logic_vector(7 downto 0) := (others => '0');
    signal spi_start  : std_logic := '0';
    signal spi_done   : std_logic := '0';
    signal spi_tx_data : std_logic_vector(7 downto 0) := (others => '0');
    signal spi_rx_data : std_logic_vector(7 downto 0) := (others => '0');

    -- SPI output registers
    signal sclk_reg  : std_logic := '0';
    signal cs_n_reg  : std_logic := '1';
    signal mosi_reg  : std_logic := '0';

    -- JEDEC ID results
    signal jedec_mfr  : std_logic_vector(7 downto 0) := (others => '0');
    signal jedec_type : std_logic_vector(7 downto 0) := (others => '0');
    signal jedec_cap  : std_logic_vector(7 downto 0) := (others => '0');

    -- Display FSM
    signal display_cnt   : unsigned(23 downto 0) := (others => '0');
    signal display_phase : unsigned(2 downto 0) := (others => '0');
    signal led_reg       : std_logic_vector(7 downto 0) := (others => '0');

    -- Knight rider
    signal kr_shift : std_logic_vector(7 downto 0) := "00000001";
    signal kr_dir   : std_logic := '0';

    -- Heartbeat
    signal heartbeat_cnt : unsigned(23 downto 0) := (others => '0');

begin

    ---------------------------------------------------------------------------
    -- Reset synchronizer
    ---------------------------------------------------------------------------
    process(sys_clk)
    begin
        if rising_edge(sys_clk) then
            rst_sync <= rst_sync(0) & pll_lock;

            if rst_sync(1) = '0' then
                rst_cnt <= (others => '0');
                rst_n <= '0';
            elsif rst_cnt(4) = '0' then
                rst_cnt <= rst_cnt + 1;
                rst_n <= '0';
            else
                rst_n <= '1';
            end if;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- Heartbeat
    ---------------------------------------------------------------------------
    process(sys_clk)
    begin
        if rising_edge(sys_clk) then
            heartbeat_cnt <= heartbeat_cnt + 1;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- SPI byte transfer sub-FSM
    ---------------------------------------------------------------------------
    process(sys_clk)
    begin
        if rising_edge(sys_clk) then
            if rst_n = '0' then
                spi_state <= SPI_IDLE;
                spi_done  <= '0';
                sclk_reg  <= '0';
                bit_cnt   <= (others => '0');
                clk_cnt   <= (others => '0');
            else
                spi_done <= '0';

                case spi_state is
                    when SPI_IDLE =>
                        sclk_reg <= '0';
                        if spi_start = '1' then
                            tx_shift  <= spi_tx_data;
                            rx_shift  <= (others => '0');
                            bit_cnt   <= "111";
                            spi_state <= SPI_SETUP;
                        end if;

                    when SPI_SETUP =>
                        -- Setup MOSI on falling edge (SCLK already low)
                        mosi_reg  <= tx_shift(7);
                        tx_shift  <= tx_shift(6 downto 0) & '0';
                        clk_cnt   <= (others => '0');
                        spi_state <= SPI_CLK_HI;

                    when SPI_CLK_HI =>
                        if clk_cnt = to_unsigned(C_HALF_PERIOD - 1, 4) then
                            sclk_reg <= '1';
                            -- Sample MISO on rising edge
                            rx_shift <= rx_shift(6 downto 0) & spi_io_i(1);
                            clk_cnt  <= (others => '0');
                            spi_state <= SPI_CLK_LO;
                        else
                            clk_cnt <= clk_cnt + 1;
                        end if;

                    when SPI_CLK_LO =>
                        if clk_cnt = to_unsigned(C_HALF_PERIOD - 1, 4) then
                            sclk_reg <= '0';
                            if bit_cnt = "000" then
                                spi_rx_data <= rx_shift;
                                spi_done    <= '1';
                                spi_state   <= SPI_IDLE;
                            else
                                bit_cnt   <= bit_cnt - 1;
                                spi_state <= SPI_SETUP;
                            end if;
                        else
                            clk_cnt <= clk_cnt + 1;
                        end if;
                end case;
            end if;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- High-level FSM
    ---------------------------------------------------------------------------
    process(sys_clk)
    begin
        if rising_edge(sys_clk) then
            if rst_n = '0' then
                state     <= S_RESET;
                cs_n_reg  <= '1';
                spi_start <= '0';
            else
                spi_start <= '0';

                case state is
                    when S_RESET =>
                        cs_n_reg <= '1';
                        state    <= S_CS_LO;

                    when S_CS_LO =>
                        cs_n_reg     <= '0';
                        spi_tx_data  <= x"9F";  -- JEDEC Read ID
                        spi_start    <= '1';
                        state        <= S_XFER_CMD;

                    when S_XFER_CMD =>
                        if spi_done = '1' then
                            spi_tx_data <= x"FF";
                            spi_start   <= '1';
                            state       <= S_XFER_MFR;
                        end if;

                    when S_XFER_MFR =>
                        if spi_done = '1' then
                            jedec_mfr   <= spi_rx_data;
                            spi_tx_data <= x"FF";
                            spi_start   <= '1';
                            state       <= S_XFER_TYPE;
                        end if;

                    when S_XFER_TYPE =>
                        if spi_done = '1' then
                            jedec_type  <= spi_rx_data;
                            spi_tx_data <= x"FF";
                            spi_start   <= '1';
                            state       <= S_XFER_CAP;
                        end if;

                    when S_XFER_CAP =>
                        if spi_done = '1' then
                            jedec_cap <= spi_rx_data;
                            state     <= S_CS_HI;
                        end if;

                    when S_CS_HI =>
                        cs_n_reg <= '1';
                        state    <= S_DISPLAY;

                    when S_DISPLAY =>
                        null;  -- Stay here forever, display logic below
                end case;
            end if;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- Display: cycle JEDEC ID values on LEDs or knight rider on success
    ---------------------------------------------------------------------------
    process(sys_clk)
    begin
        if rising_edge(sys_clk) then
            if state = S_DISPLAY then
                display_cnt <= display_cnt + 1;

                if jedec_mfr = x"C2" then
                    -- Macronix detected: knight rider sweep
                    if display_cnt = 0 then
                        if kr_dir = '0' then
                            if kr_shift = "10000000" then
                                kr_dir   <= '1';
                                kr_shift <= "01000000";
                            else
                                kr_shift <= kr_shift(6 downto 0) & '0';
                            end if;
                        else
                            if kr_shift = "00000001" then
                                kr_dir   <= '0';
                                kr_shift <= "00000010";
                            else
                                kr_shift <= '0' & kr_shift(7 downto 1);
                            end if;
                        end if;
                    end if;
                    led_reg <= kr_shift;
                else
                    -- Unknown/no response: cycle values with sync marker
                    if display_cnt = 0 then
                        display_phase <= display_phase + 1;
                        if display_phase = "110" then
                            display_phase <= (others => '0');
                        end if;
                    end if;

                    case display_phase is
                        when "000" => led_reg <= x"FF";        -- Sync: all on
                        when "001" => led_reg <= jedec_mfr;    -- Manufacturer
                        when "010" => led_reg <= x"00";        -- Blank
                        when "011" => led_reg <= jedec_type;   -- Memory type
                        when "100" => led_reg <= x"00";        -- Blank
                        when "101" => led_reg <= jedec_cap;    -- Capacity
                        when others => led_reg <= x"00";       -- Blank
                    end case;
                end if;
            else
                -- Before JEDEC read completes, show progress
                led_reg <= (others => '0');
                display_cnt <= (others => '0');
                display_phase <= (others => '0');
            end if;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- Output assignments
    ---------------------------------------------------------------------------
    spi_sclk <= sclk_reg;
    spi_cs_n <= cs_n_reg;
    spi_io_o <= "000" & mosi_reg;  -- DQ0 = MOSI
    spi_io_t <= "1110";            -- DQ0 output, DQ1-3 input

    -- Active-low LEDs: LED7 = heartbeat, LED6..0 = test data
    led_o(7) <= not heartbeat_cnt(23);
    led_o(6 downto 0) <= not led_reg(6 downto 0);

end architecture rtl;
