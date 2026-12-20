# GTH x4 (bank 228, X1Y4..X1Y7) raw 20-bit @ 742.5 Mb/s for HDMI 720p60 TMDS.
# lane0..2 = TMDS data B/G/R, lane3 = TMDS clock pattern. RX lanes 0..2 used for loopback check.
# refclk = 148.5 MHz from 8T49N241 Q2 -> GBTCLK1 (bank 229 refclk0) = "clk0+1" for quad X1Y1.
create_ip -name gtwizard_ultrascale -vendor xilinx.com -library ip -module_name gt_hdmi -dir $ip_dir
set ip [get_ips gt_hdmi]
set_property -dict [list \
  CONFIG.CHANNEL_ENABLE {X1Y7 X1Y6 X1Y5 X1Y4} \
  CONFIG.TX_MASTER_CHANNEL {X1Y4} CONFIG.RX_MASTER_CHANNEL {X1Y4} \
  CONFIG.TX_LINE_RATE {0.7425} CONFIG.TX_PLL_TYPE {CPLL} CONFIG.TX_REFCLK_FREQUENCY {148.5} \
  CONFIG.TX_DATA_ENCODING {RAW} CONFIG.TX_USER_DATA_WIDTH {20} CONFIG.TX_INT_DATA_WIDTH {20} \
  CONFIG.RX_LINE_RATE {0.7425} CONFIG.RX_PLL_TYPE {CPLL} CONFIG.RX_REFCLK_FREQUENCY {148.5} \
  CONFIG.RX_DATA_DECODING {RAW} CONFIG.RX_USER_DATA_WIDTH {20} CONFIG.RX_INT_DATA_WIDTH {20} \
  CONFIG.RX_EQ_MODE {LPM} \
  CONFIG.LOCATE_TX_USER_CLOCKING {CORE} CONFIG.LOCATE_RX_USER_CLOCKING {CORE} \
  CONFIG.FREERUN_FREQUENCY {25} \
  CONFIG.INCLUDE_CPLL_CAL {1} \
] $ip
# INCLUDE_CPLL_CAL 1: the CPLL calibration's expected TXOUTCLK rate is an input, because the
# refclk changes with the output mode (148.5 MHz for 720p, 142 MHz for 1280x800); see top.sv.
set_property -dict [list \
  CONFIG.TX_REFCLK_SOURCE {X1Y7 clk0+1 X1Y6 clk0+1 X1Y5 clk0+1 X1Y4 clk0+1} \
  CONFIG.RX_REFCLK_SOURCE {X1Y7 clk0+1 X1Y6 clk0+1 X1Y5 clk0+1 X1Y4 clk0+1} \
  CONFIG.ENABLE_OPTIONAL_PORTS {cplllock_out txpolarity_in rxpolarity_in loopback_in} \
] $ip
generate_target {instantiation_template} $ip
