-- Xilinx replacement for the MiSTer SyncRamDualByteEnable (no altera_mf):
-- true dual port, single clock, byte write enables, 1-cycle read latency (XPM).
library ieee;
use ieee.std_logic_1164.all;
use IEEE.numeric_std.all;

library xpm;
use xpm.vcomponents.all;

entity SyncRamDualByteEnable is
   generic
   (
      is_simu     : std_logic;
      is_cyclone5 : std_logic := '0';
      BYTE_WIDTH  : natural := 8;
      ADDR_WIDTH  : natural := 6;
      BYTES       : natural := 4
   );
   port
   (
      clk        : in std_logic;

      addr_a     : in natural range 0 to 2**ADDR_WIDTH - 1;
      datain_a0  : in std_logic_vector((BYTE_WIDTH-1) downto 0);
      datain_a1  : in std_logic_vector((BYTE_WIDTH-1) downto 0);
      datain_a2  : in std_logic_vector((BYTE_WIDTH-1) downto 0);
      datain_a3  : in std_logic_vector((BYTE_WIDTH-1) downto 0);
      dataout_a  : out std_logic_vector((BYTES*BYTE_WIDTH-1) downto 0);
      we_a       : in std_logic := '1';
      be_a       : in  std_logic_vector (BYTES - 1 downto 0);

      addr_b     : in natural range 0 to 2**ADDR_WIDTH - 1;
      datain_b0  : in std_logic_vector((BYTE_WIDTH-1) downto 0);
      datain_b1  : in std_logic_vector((BYTE_WIDTH-1) downto 0);
      datain_b2  : in std_logic_vector((BYTE_WIDTH-1) downto 0);
      datain_b3  : in std_logic_vector((BYTE_WIDTH-1) downto 0);
      dataout_b  : out std_logic_vector((BYTES*BYTE_WIDTH-1) downto 0);
      we_b       : in std_logic := '1';
      be_b       : in  std_logic_vector (BYTES - 1 downto 0)
   );
end;

architecture rtl of SyncRamDualByteEnable is
   signal din_a : std_logic_vector(BYTES*BYTE_WIDTH-1 downto 0);
   signal din_b : std_logic_vector(BYTES*BYTE_WIDTH-1 downto 0);
   signal wea   : std_logic_vector(BYTES-1 downto 0);
   signal web   : std_logic_vector(BYTES-1 downto 0);
   signal adra  : std_logic_vector(ADDR_WIDTH-1 downto 0);
   signal adrb  : std_logic_vector(ADDR_WIDTH-1 downto 0);
begin
   din_a <= datain_a3 & datain_a2 & datain_a1 & datain_a0;
   din_b <= datain_b3 & datain_b2 & datain_b1 & datain_b0;
   wea   <= be_a when we_a = '1' else (others => '0');
   web   <= be_b when we_b = '1' else (others => '0');
   adra  <= std_logic_vector(to_unsigned(addr_a, ADDR_WIDTH));
   adrb  <= std_logic_vector(to_unsigned(addr_b, ADDR_WIDTH));

   iram : xpm_memory_tdpram
   generic map (
      MEMORY_SIZE        => (2**ADDR_WIDTH) * BYTES * BYTE_WIDTH,
      MEMORY_PRIMITIVE   => "block",
      CLOCKING_MODE      => "common_clock",
      MEMORY_INIT_FILE   => "none",
      MEMORY_INIT_PARAM  => "0",
      USE_MEM_INIT       => 0,
      WAKEUP_TIME        => "disable_sleep",
      MESSAGE_CONTROL    => 0,
      ECC_MODE           => "no_ecc",
      AUTO_SLEEP_TIME    => 0,
      USE_EMBEDDED_CONSTRAINT => 0,
      MEMORY_OPTIMIZATION => "true",
      WRITE_DATA_WIDTH_A => BYTES * BYTE_WIDTH,
      READ_DATA_WIDTH_A  => BYTES * BYTE_WIDTH,
      BYTE_WRITE_WIDTH_A => BYTE_WIDTH,
      ADDR_WIDTH_A       => ADDR_WIDTH,
      READ_RESET_VALUE_A => "0",
      READ_LATENCY_A     => 1,
      WRITE_MODE_A       => "read_first",
      WRITE_DATA_WIDTH_B => BYTES * BYTE_WIDTH,
      READ_DATA_WIDTH_B  => BYTES * BYTE_WIDTH,
      BYTE_WRITE_WIDTH_B => BYTE_WIDTH,
      ADDR_WIDTH_B       => ADDR_WIDTH,
      READ_RESET_VALUE_B => "0",
      READ_LATENCY_B     => 1,
      WRITE_MODE_B       => "read_first"
   )
   port map (
      sleep => '0',
      clka => clk, rsta => '0', ena => '1', regcea => '1', wea => wea, addra => adra, dina => din_a, douta => dataout_a,
      injectsbiterra => '0', injectdbiterra => '0', sbiterra => open, dbiterra => open,
      clkb => clk, rstb => '0', enb => '1', regceb => '1', web => web, addrb => adrb, dinb => din_b, doutb => dataout_b,
      injectsbiterrb => '0', injectdbiterrb => '0', sbiterrb => open, dbiterrb => open
   );
end rtl;
