# RK-XCZU15EG-F + RK-FH1159 HDMI FMC (pins from the vendor HDMI examples / FMC pin table)

# ---- HDMI TX reference clock : 8T49N241 Q2 -> GBTCLK1_M2C -> MGTREFCLK0 bank 229
set_property PACKAGE_PIN G8 [get_ports TX_REFCLK_P]
create_clock -period 6.734 -name hdmi_refclk [get_ports TX_REFCLK_P]

# ---- GT lanes (bank 228). Location fixed by the GT IP (X1Y4..X1Y7); pins for reference:
# TX0 R4  TX1 P6  TX2 N4  TXC M6   RX0 T2  RX1 P2  RX2 M2
set_property PACKAGE_PIN R4 [get_ports {HDMI_TX_P[0]}]
set_property PACKAGE_PIN P6 [get_ports {HDMI_TX_P[1]}]
set_property PACKAGE_PIN N4 [get_ports {HDMI_TX_P[2]}]
set_property PACKAGE_PIN M6 [get_ports {HDMI_TX_P[3]}]
set_property PACKAGE_PIN T2 [get_ports {HDMI_RX_P[0]}]
set_property PACKAGE_PIN P2 [get_ports {HDMI_RX_P[1]}]
set_property PACKAGE_PIN M2 [get_ports {HDMI_RX_P[2]}]

# ---- FMC LA signals, VADJ = 1.8 V
set_property -dict {PACKAGE_PIN U9  IOSTANDARD LVCMOS18 PULLUP true} [get_ports HDMI_CTL_SCL]
set_property -dict {PACKAGE_PIN N8  IOSTANDARD LVCMOS18 PULLUP true} [get_ports HDMI_CTL_SDA]
set_property -dict {PACKAGE_PIN L10 IOSTANDARD LVCMOS18 PULLUP true} [get_ports TX_DDC_SCL]
set_property -dict {PACKAGE_PIN N9  IOSTANDARD LVCMOS18 PULLUP true} [get_ports TX_DDC_SDA]
set_property -dict {PACKAGE_PIN M10 IOSTANDARD LVCMOS18} [get_ports HDMI_TX_EN]
set_property -dict {PACKAGE_PIN V11 IOSTANDARD LVCMOS18} [get_ports IDT_RST_N]
set_property -dict {PACKAGE_PIN U8  IOSTANDARD LVCMOS18} [get_ports IDT_LOL]
set_property -dict {PACKAGE_PIN V12 IOSTANDARD LVCMOS18} [get_ports IDT_INT]
set_property -dict {PACKAGE_PIN W7  IOSTANDARD LVCMOS18} [get_ports TX_HPD]
set_property -dict {PACKAGE_PIN K16 IOSTANDARD LVCMOS18} [get_ports RX_HPD]
set_property -dict {PACKAGE_PIN L16 IOSTANDARD LVCMOS18} [get_ports RX_PWR_DET]

# ---- board
set_property -dict {PACKAGE_PIN G11 IOSTANDARD LVCMOS33} [get_ports FAN]
set_property -dict {PACKAGE_PIN AP14 IOSTANDARD LVCMOS33} [get_ports {LED_CORE_N[0]}]
set_property -dict {PACKAGE_PIN AN14 IOSTANDARD LVCMOS33} [get_ports {LED_CORE_N[1]}]
set_property -dict {PACKAGE_PIN AP12 IOSTANDARD LVCMOS33} [get_ports {LED_CORE_N[2]}]
set_property -dict {PACKAGE_PIN D16 IOSTANDARD LVCMOS33} [get_ports PL_LED1]
set_property -dict {PACKAGE_PIN C16 IOSTANDARD LVCMOS33} [get_ports PL_LED2]
set_property -dict {PACKAGE_PIN F16 IOSTANDARD LVCMOS33} [get_ports {PL_KEY_N[0]}]
set_property -dict {PACKAGE_PIN F15 IOSTANDARD LVCMOS33} [get_ports {PL_KEY_N[1]}]

# ---- CDC: all cross-domain paths go through sync_bit / sync_bus_tgl / gray counters
set_clock_groups -asynchronous \
  -group [get_clocks -quiet clk_pl_0] \
  -group [get_clocks -quiet clk_pl_1] \
  -group [get_clocks -quiet -of_objects [get_nets clk_gba]] \
  -group [get_clocks -quiet -include_generated_clocks -of_objects [get_nets tx_clk]] \
  -group [get_clocks -quiet -of_objects [get_nets rx_clk]] \
  -group [get_clocks -quiet -of_objects [get_nets refclk_mon]]
