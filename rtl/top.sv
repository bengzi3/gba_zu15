// RK-XCZU15EG-F + FH1159 HDMI FMC : GBA system top.
// HDMI 720p60 output over GTH (TMDS), loopback checker on HDMI RX, MiSTer GBA core.
module top (
  // FMC HDMI board
  input  logic       TX_REFCLK_P,   // G8 : 8T49N241 Q2 (148.5 MHz after init)
  input  logic       TX_REFCLK_N,
  output logic [3:0] HDMI_TX_P,     // GTH X1Y4..X1Y7 : D0 D1 D2 CLK
  output logic [3:0] HDMI_TX_N,
  input  logic [3:0] HDMI_RX_P,     // GTH X1Y4..X1Y6 : D0 D1 D2 (X1Y7 RX unused)
  input  logic [3:0] HDMI_RX_N,
  inout  wire        HDMI_CTL_SCL,
  inout  wire        HDMI_CTL_SDA,
  output logic       HDMI_TX_EN,
  output logic       IDT_RST_N,
  input  logic       IDT_LOL,
  input  logic       IDT_INT,
  input  logic       TX_HPD,
  output logic       RX_HPD,
  input  logic       RX_PWR_DET,
  inout  wire        TX_DDC_SCL,
  inout  wire        TX_DDC_SDA,
  // board
  output logic       FAN,           // G11, high = on (no PWM)
  output logic [2:0] LED_CORE_N,    // core board {red AP12, green AN14, yellow AP14}, active low
  output logic       PL_LED1,       // D16
  output logic       PL_LED2,       // C16
  input  logic [1:0] PL_KEY_N       // {F15, F16}, active low
);
  // ------------------------------------------------------------------ PS
  logic clk100, clk25, resetn;
  logic [19:0] awaddr, araddr;
  logic awvalid, awready, wvalid, wready, bvalid, bready, arvalid, arready, rvalid, rready;
  logic [31:0] wdata, rdata;
  logic [3:0] wstrb;
  logic [1:0] bresp, rresp;
  logic [39:0] awaddr_full, araddr_full;

  // ROM read channel from the GBA core into PS DDR (S_AXI_HP0_FPD, clk_gba)
  logic        clk_gba;
  logic [39:0] rom_araddr;
  logic [7:0]  rom_arlen;
  logic [2:0]  rom_arsize, rom_arprot;
  logic [1:0]  rom_arburst;
  logic [3:0]  rom_arcache;
  logic        rom_arvalid, rom_arready, rom_rvalid, rom_rlast, rom_rready;
  logic [63:0] rom_rdata;

  sys u_sys (
    .clk100(clk100), .clk25(clk25), .resetn(resetn), .clk_gba(clk_gba),
    .S_AXI_ROM_araddr(rom_araddr), .S_AXI_ROM_arlen(rom_arlen), .S_AXI_ROM_arsize(rom_arsize),
    .S_AXI_ROM_arburst(rom_arburst), .S_AXI_ROM_arlock(1'b0), .S_AXI_ROM_arcache(rom_arcache),
    .S_AXI_ROM_arprot(rom_arprot), .S_AXI_ROM_arqos(4'd0), .S_AXI_ROM_arvalid(rom_arvalid),
    .S_AXI_ROM_arready(rom_arready), .S_AXI_ROM_rdata(rom_rdata), .S_AXI_ROM_rresp(),
    .S_AXI_ROM_rlast(rom_rlast), .S_AXI_ROM_rvalid(rom_rvalid), .S_AXI_ROM_rready(rom_rready),
    .M_AXI_CTRL_awaddr(awaddr_full), .M_AXI_CTRL_awprot(), .M_AXI_CTRL_awvalid(awvalid), .M_AXI_CTRL_awready(awready),
    .M_AXI_CTRL_wdata(wdata), .M_AXI_CTRL_wstrb(wstrb), .M_AXI_CTRL_wvalid(wvalid), .M_AXI_CTRL_wready(wready),
    .M_AXI_CTRL_bresp(bresp), .M_AXI_CTRL_bvalid(bvalid), .M_AXI_CTRL_bready(bready),
    .M_AXI_CTRL_araddr(araddr_full), .M_AXI_CTRL_arprot(), .M_AXI_CTRL_arvalid(arvalid), .M_AXI_CTRL_arready(arready),
    .M_AXI_CTRL_rdata(rdata), .M_AXI_CTRL_rresp(rresp), .M_AXI_CTRL_rvalid(rvalid), .M_AXI_CTRL_rready(rready)
  );
  assign awaddr = awaddr_full[19:0];
  assign araddr = araddr_full[19:0];

  logic rst100;
  sync_bit #(4, 1) u_rst100 (.clk(clk100), .d(!resetn), .q(rst100));

  // ------------------------------------------------------------------ register bus
  logic        wr_req, rd_req, rd_ack;
  logic [19:0] wr_addr, rd_addr;
  logic [31:0] wr_data, rd_data;
  logic [3:0]  wr_strb;

  axil_slave #(.AW(20)) u_axil (
    .clk(clk100), .rstn(!rst100),
    .s_awaddr(awaddr), .s_awvalid(awvalid), .s_awready(awready),
    .s_wdata(wdata), .s_wstrb(wstrb), .s_wvalid(wvalid), .s_wready(wready),
    .s_bresp(bresp), .s_bvalid(bvalid), .s_bready(bready),
    .s_araddr(araddr), .s_arvalid(arvalid), .s_arready(arready),
    .s_rdata(rdata), .s_rresp(rresp), .s_rvalid(rvalid), .s_rready(rready),
    .wr_req(wr_req), .wr_addr(wr_addr), .wr_data(wr_data), .wr_strb(wr_strb),
    .rd_req(rd_req), .rd_addr(rd_addr), .rd_ack(rd_ack), .rd_data(rd_data)
  );

  // ------------------------------------------------------------------ I2C + init
  logic scl_low, sda_low, scl_in, sda_in;
  IOBUF u_scl (.I(1'b0), .T(!scl_low), .O(scl_in), .IO(HDMI_CTL_SCL));
  IOBUF u_sda (.I(1'b0), .T(!sda_low), .O(sda_in), .IO(HDMI_CTL_SDA));
  logic ddc_scl_in, ddc_sda_in, ddc_scl_low, ddc_sda_low;
  IOBUF u_dscl (.I(1'b0), .T(!ddc_scl_low), .O(ddc_scl_in), .IO(TX_DDC_SCL));
  IOBUF u_dsda (.I(1'b0), .T(!ddc_sda_low), .O(ddc_sda_in), .IO(TX_DDC_SDA));

  logic        seq_restart, seq_busy, seq_err, seq_gt_reset;
  logic        vid_m800;      // 0x188: 0 = 1280x720, 1 = 1280x800
  logic [2:0]  seq_gpio;
  logic [7:0]  seq_pc;
  logic [15:0] seq_nacks;
  logic        seq_start;
  logic [6:0]  seq_dev;
  logic [1:0]  seq_nwr;
  logic [23:0] seq_wdata;

  logic        sw_start, sw_rd;
  logic [6:0]  sw_dev;
  logic [1:0]  sw_nwr;
  logic [23:0] sw_wdata;

  logic        i2c_busy, i2c_done, i2c_nack;
  logic [7:0]  i2c_rdata;

  i2c_master #(.CLK_HZ(100_000_000), .I2C_HZ(100_000)) u_i2c (
    .clk(clk100), .rst(rst100),
    .start(seq_busy ? seq_start : sw_start),
    .dev(seq_busy ? seq_dev : sw_dev),
    .nwr(seq_busy ? seq_nwr : sw_nwr),
    .wdata(seq_busy ? seq_wdata : sw_wdata),
    .rd(seq_busy ? 1'b0 : sw_rd),
    .busy(i2c_busy), .done(i2c_done), .nack(i2c_nack), .rdata(i2c_rdata),
    .scl_drive_low(scl_low), .sda_drive_low(sda_low), .scl_in(scl_in), .sda_in(sda_in)
  );

  hdmi_init_seq #(.CLK_HZ(100_000_000), .INIT_HEX("hdmi_init.mem")) u_seq (
    .clk(clk100), .rst(rst100), .restart(seq_restart), .table_sel(vid_m800),
    .i2c_start(seq_start), .i2c_dev(seq_dev), .i2c_nwr(seq_nwr), .i2c_wdata(seq_wdata),
    .i2c_done(i2c_done), .i2c_nack(i2c_nack),
    .gpio(seq_gpio), .gt_reset(seq_gt_reset), .busy(seq_busy), .error(seq_err),
    .pc_out(seq_pc), .nack_count(seq_nacks)
  );

  // ------------------------------------------------------------------ control regs
  logic [31:0] scratch;
  logic [31:0] ctrl;          // [0] gt sw reset, [3:0]... see below
  logic [3:0]  txpol, rxpol;
  logic [2:0]  gt_loopback;
  logic        gt_sw_reset, rx_dp_reset;
  logic [3:0]  gpio_ovr_val;  // {ddc_unused, rx_hpd, pll_rst_n, tx_en}
  logic        gpio_ovr_en;
  logic        cap_arm_tgl;
  logic [10:0] cap_x0, cap_y0;
  logic [1:0]  cap_step;

  logic [2:0] gpio_eff;
  assign gpio_eff   = gpio_ovr_en ? gpio_ovr_val[2:0] : seq_gpio;
  assign HDMI_TX_EN = gpio_eff[0];
  assign IDT_RST_N  = gpio_eff[1];
  assign RX_HPD     = gpio_eff[2];
  assign ddc_scl_low = 1'b0;
  assign ddc_sda_low = 1'b0;

  // ------------------------------------------------------------------ GT
  logic refclk, refclk_odiv2, refclk_mon;
  IBUFDS_GTE4 #(.REFCLK_HROW_CK_SEL(2'b00)) u_refbuf (
    .I(TX_REFCLK_P), .IB(TX_REFCLK_N), .CEB(1'b0), .O(refclk), .ODIV2(refclk_odiv2)
  );
  BUFG_GT u_refmon (.I(refclk_odiv2), .CE(1'b1), .CEMASK(1'b0), .CLR(1'b0), .CLRMASK(1'b0), .DIV(3'd0), .O(refclk_mon));

  logic        tx_clk, rx_clk, tx_active, rx_active;
  logic        tx_done, rx_done, rx_cdr_stable;
  logic [79:0] tx_data, rx_data;
  logic [3:0]  cplllock, gtpwrgood, rxpmarst_done, txpmarst_done;
  logic        gt_reset_all;
  // The CPLLs occasionally fail to lock on the first release: if the TX side is not up
  // 200 ms after the reset is released, reset the GT again (2 ms pulse) and retry.
  logic        gt_auto_rst, tx_done_w;
  logic [17:0] gtw_us;
  logic [7:0]  gtw_ms;
  logic [7:0]  gt_retries;
  sync_bit u_txdw (.clk(clk100), .d(tx_done), .q(tx_done_w));
  always_ff @(posedge clk100) begin
    if (rst100 || seq_gt_reset || gt_sw_reset || tx_done_w) begin
      gt_auto_rst <= 1'b0; gtw_us <= '0; gtw_ms <= '0;
      if (rst100) gt_retries <= '0;
    end else begin
      gtw_us <= (gtw_us == 18'd99_999) ? 18'd0 : gtw_us + 1'b1;
      if (gtw_us == 18'd99_999) gtw_ms <= gtw_ms + 1'b1;
      if (gtw_ms == 8'd200) begin gt_auto_rst <= 1'b1; if (gt_retries != 8'hFF) gt_retries <= gt_retries + 1'b1; end
      if (gtw_ms == 8'd202) begin gt_auto_rst <= 1'b0; gtw_ms <= '0; end
    end
  end
  assign gt_reset_all = seq_gt_reset | gt_sw_reset | gt_auto_rst;

  gt_hdmi u_gt (
    .gtwiz_userclk_tx_reset_in(!(&txpmarst_done)),
    .gtwiz_userclk_tx_srcclk_out(), .gtwiz_userclk_tx_usrclk_out(), .gtwiz_userclk_tx_usrclk2_out(tx_clk),
    .gtwiz_userclk_tx_active_out(tx_active),
    .gtwiz_userclk_rx_reset_in(!(&rxpmarst_done[2:0])),
    .gtwiz_userclk_rx_srcclk_out(), .gtwiz_userclk_rx_usrclk_out(), .gtwiz_userclk_rx_usrclk2_out(rx_clk),
    .gtwiz_userclk_rx_active_out(rx_active),
    .gtwiz_reset_clk_freerun_in(clk25),
    .gtwiz_reset_all_in(gt_reset_all),
    .gtwiz_reset_tx_pll_and_datapath_in(1'b0),
    .gtwiz_reset_tx_datapath_in(1'b0),
    .gtwiz_reset_rx_pll_and_datapath_in(1'b0),
    .gtwiz_reset_rx_datapath_in(rx_dp_reset),
    .gtwiz_reset_rx_cdr_stable_out(rx_cdr_stable),
    .gtwiz_reset_tx_done_out(tx_done),
    .gtwiz_reset_rx_done_out(rx_done),
    .gtwiz_userdata_tx_in(tx_data),
    .gtwiz_userdata_rx_out(rx_data),
    .drpclk_in({4{clk25}}),
    // CPLL calibration checks TXOUTCLK against the expected rate: VCO/20 counted over 16000 cycles
    // of the 25 MHz free-running clock /4, i.e. refclk*160, with 1 % tolerance. The refclk is
    // 148.5 MHz in 720p and 142 MHz in 1280x800, so the expectation follows the output mode.
    .gtwiz_gthe4_cpll_cal_txoutclk_period_in({4{vid_m800 ? 18'd22720 : 18'd23760}}),
    .gtwiz_gthe4_cpll_cal_cnt_tol_in({4{vid_m800 ? 18'd227 : 18'd238}}),
    .gtwiz_gthe4_cpll_cal_bufg_ce_in(4'b1111),
    .gthrxn_in(HDMI_RX_N), .gthrxp_in(HDMI_RX_P),
    .gtrefclk0_in({4{refclk}}),
    .loopback_in({4{gt_loopback}}),
    .rxpolarity_in(rxpol), .txpolarity_in(txpol),
    .cplllock_out(cplllock),
    .gthtxn_out(HDMI_TX_N), .gthtxp_out(HDMI_TX_P),
    .gtpowergood_out(gtpwrgood),
    .rxpmaresetdone_out(rxpmarst_done),
    .txpmaresetdone_out(txpmarst_done)
  );

  // ------------------------------------------------------------------ GBA clock: 100 MHz * 75.875 / 9 / 8.375 = 100.66335 MHz
  logic mmcm_fb, clk_gba_unbuf, gba_locked;
  MMCME4_BASE #(
    .CLKIN1_PERIOD(10.0), .CLKFBOUT_MULT_F(75.875), .DIVCLK_DIVIDE(9), .CLKOUT0_DIVIDE_F(8.375)
  ) u_mmcm_gba (
    .CLKIN1(clk100), .CLKFBIN(mmcm_fb), .CLKFBOUT(mmcm_fb), .CLKOUT0(clk_gba_unbuf),
    .CLKOUT0B(), .CLKOUT1(), .CLKOUT1B(), .CLKOUT2(), .CLKOUT2B(), .CLKOUT3(), .CLKOUT3B(),
    .CLKOUT4(), .CLKOUT5(), .CLKOUT6(), .CLKFBOUTB(), .LOCKED(gba_locked), .PWRDWN(1'b0), .RST(rst100)
  );
  BUFG u_bufg_gba (.I(clk_gba_unbuf), .O(clk_gba));

  logic gba_rst;
  sync_bit #(4, 1) u_gbarst (.clk(clk_gba), .d(rst100 | !gba_locked), .q(gba_rst));

  // control registers (clk100) -> clk_gba
  logic [31:0] gba_ctrl, gba_maxpak, gba_keys, gba_rombase, gba_rtc;
  logic [11:0] bios_addr_r;
  logic [31:0] bios_data_r;
  logic        bios_tgl, save_clr_tgl, rtc_tgl;
  logic [31:0] g_ctrl;
  logic [9:0]  g_keys;
  always_ff @(posedge clk_gba) begin
    g_ctrl <= gba_ctrl;   // quasi-static levels, double registered
    g_keys <= gba_keys[9:0];
  end
  logic [31:0] g_ctrl2; logic [9:0] g_keys2;
  always_ff @(posedge clk_gba) begin g_ctrl2 <= g_ctrl; g_keys2 <= g_keys; end
  logic g_bios_t, g_save_t, g_rtc_t;
  sync_bit u_sbt (.clk(clk_gba), .d(bios_tgl), .q(g_bios_t));
  sync_bit u_sst (.clk(clk_gba), .d(save_clr_tgl), .q(g_save_t));
  sync_bit u_srt (.clk(clk_gba), .d(rtc_tgl), .q(g_rtc_t));
  logic g_bios_d, g_save_d, g_rtc_d;
  always_ff @(posedge clk_gba) begin g_bios_d <= g_bios_t; g_save_d <= g_save_t; g_rtc_d <= g_rtc_t; end

  logic [15:0] gpix_addr;
  logic [7:0]  gpix_x, gpix_y;
  logic [17:0] gpix_data;
  logic        gpix_we;
  logic [15:0] snd_l, snd_r;
  logic [2:0]  save_written;
  logic [31:0] dbg_pc, rom_reads, cyc_miss;
  logic [14:0] sv_addr;
  logic [31:0] sv_wdata, sv_rdata;
  logic [3:0]  sv_we;
  logic        rumble;

  gba_system u_gba (
    .clk(clk_gba), .rst(gba_rst),
    .gba_on(g_ctrl2[0]), .max_pak_addr(gba_maxpak[24:0]), .flash_1m(g_ctrl2[2]), .sram_quirk(g_ctrl2[3]),
    .memory_remap(g_ctrl2[4]), .gpio_quirk(g_ctrl2[5]), .sprite_quirk(g_ctrl2[6]), .blend(g_ctrl2[9:8]),
    .keys(g_keys2), .rtc_new(g_rtc_t != g_rtc_d), .rtc_time(gba_rtc), .fast_forward(g_ctrl2[1]), .pause(g_ctrl2[18]),
    .bios_wr(g_bios_t != g_bios_d), .bios_addr(bios_addr_r), .bios_data(bios_data_r),
    .rom_base({8'd0, gba_rombase}),
    .m_araddr(rom_araddr), .m_arlen(rom_arlen), .m_arsize(rom_arsize), .m_arburst(rom_arburst),
    .m_arcache(rom_arcache), .m_arprot(rom_arprot), .m_arvalid(rom_arvalid), .m_arready(rom_arready),
    .m_rdata(rom_rdata), .m_rvalid(rom_rvalid), .m_rlast(rom_rlast), .m_rready(rom_rready),
    .clk_ps(clk100), .sv_addr(sv_addr), .sv_wdata(sv_wdata), .sv_we(sv_we), .sv_rdata(sv_rdata),
    .pix_addr(gpix_addr), .pix_x(gpix_x), .pix_y(gpix_y), .pix_data(gpix_data), .pix_we(gpix_we),
    .snd_l(snd_l), .snd_r(snd_r),
    .save_written(save_written), .save_clear(g_save_t != g_save_d),
    .dbg_pc(dbg_pc), .rom_reads(rom_reads), .cycles_missing(cyc_miss), .rumble(rumble)
  );

  // ------------------------------------------------------------------ video TX (HDMI + audio)
  logic tx_rst;
  sync_bit #(4, 1) u_txrst (.clk(tx_clk), .d(!tx_done), .q(tx_rst));

  logic [19:0] hl [3];
  logic [31:0] txs1 [3], txs2 [3], tx_frames;
  logic        tx_tick, clk_pix, pix_locked;
  logic [31:0] gba_frames;
  // menu frame buffer at 0xC0000-0xFFFFF, palette at 0x400-0x7FC (both write-only)
  logic [15:0] m_waddr;
  logic [3:0]  m_we;
  // GBA picture window / scale (0x168-0x17C), see gba_video
  logic [10:0] vid_x0, vid_y0, vid_w, vid_h;
  logic [16:0] vid_kx, vid_ky;
  logic [23:0] vid_offx, vid_offy;
  logic [15:0] vid_ikx, vid_iky;   // 2^24 / k: output pixels per source pixel, 8.8
  logic        vid_smooth;
  logic        pal_we;
  assign m_waddr = wr_addr[17:2];
  assign m_we    = (wr_req && wr_addr[19:18] == 2'b11) ? wr_strb : 4'b0000;
  assign pal_we  = wr_req && wr_addr[19:16] == 4'd0 && wr_addr[11:10] == 2'b01;
  hdmi_out u_hdmi (
    .tx_clk(tx_clk), .tx_rst(tx_rst), .dvi(gba_ctrl[25]), .mode800(vid_m800), .test_pattern(gba_ctrl[24]),
    .menu_en(gba_ctrl[26]), .menu_overlay(gba_ctrl[27]),
    .mclk(clk100), .m_waddr(m_waddr), .m_wdata(wr_data), .m_we(m_we),
    .pal_we(pal_we), .pal_addr(wr_addr[9:2]), .pal_data(wr_data[23:0]),
    .lane(hl),
    .gclk(clk_gba), .grst(gba_rst), .pix_addr(gpix_addr), .pix_x(gpix_x), .pix_y(gpix_y), .pix_data(gpix_data), .pix_we(gpix_we),
    .gba_frames(gba_frames), .snd_l(snd_l), .snd_r(snd_r), .volume_shift(gba_ctrl[31:28]),
    .win_x0(vid_x0), .win_y0(vid_y0), .win_w(vid_w), .win_h(vid_h),
    .scale_kx(vid_kx), .scale_ky(vid_ky), .scale_offx(vid_offx), .scale_offy(vid_offy),
    .scale_ikx(vid_ikx), .scale_iky(vid_iky), .smooth(vid_smooth),
    .sum_s1(txs1), .sum_s2(txs2), .frame_cnt(tx_frames), .frame_tick(tx_tick),
    .clk_pix_out(clk_pix), .pix_locked(pix_locked)
  );
  // TMDS clock lane: 5 zeros then 5 ones per 10-bit period
  assign tx_data = {20'b1111100000_1111100000, hl[2], hl[1], hl[0]};

  // ------------------------------------------------------------------ loopback RX checker
  logic rx_rst;
  sync_bit #(4, 1) u_rxrst (.clk(rx_clk), .d(!rx_done), .q(rx_rst));
  logic [19:0] rxl [3];
  assign rxl[0] = rx_data[19:0];
  assign rxl[1] = rx_data[39:20];
  assign rxl[2] = rx_data[59:40];

  logic [3:0]  al_ofs [3];
  logic [16:0] al_hits [3];
  logic        rx_aligned;
  logic [31:0] rxs1 [3], rxs2 [3], rx_frames;
  logic [23:0] rx_dec [3];
  logic [11:0] rx_lines;
  logic        rx_tick, cap_done_tgl;
  logic [15:0] cap_rd_addr;
  logic [23:0] cap_rd_data;

  tmds_rx_check u_rxc (
    .clk(rx_clk), .rst(rx_rst), .lane(rxl),
    .align_ofs(al_ofs), .align_hits(al_hits), .aligned(rx_aligned),
    .sum_s1(rxs1), .sum_s2(rxs2), .de_count(rx_dec), .line_count(rx_lines),
    .frame_cnt(rx_frames), .frame_tick(rx_tick),
    .cap_arm_tgl(cap_arm_tgl), .cap_x0(cap_x0), .cap_y0(cap_y0), .cap_step_log2(cap_step),
    .cap_done_tgl(cap_done_tgl),
    .rd_clk(clk100), .rd_addr(cap_rd_addr), .rd_data(cap_rd_data)
  );

  // ------------------------------------------------------------------ CDC into clk100
  logic [31:0] tx_snap [7];
  logic [31:0] rx_snap [7];
  logic [31:0] rx_geom [4];
  sync_bus_tgl #(32) u_cs0 (.clk(clk100), .tgl(tx_tick), .d(tx_frames), .q(tx_snap[0]), .upd());
  sync_bus_tgl #(32) u_rs0 (.clk(clk100), .tgl(rx_tick), .d(rx_frames), .q(rx_snap[0]), .upd());
  for (genvar c = 0; c < 3; c++) begin : g_cdc
    sync_bus_tgl #(32) u_t1 (.clk(clk100), .tgl(tx_tick), .d(txs1[c]), .q(tx_snap[1+2*c]), .upd());
    sync_bus_tgl #(32) u_t2 (.clk(clk100), .tgl(tx_tick), .d(txs2[c]), .q(tx_snap[2+2*c]), .upd());
    sync_bus_tgl #(32) u_r1 (.clk(clk100), .tgl(rx_tick), .d(rxs1[c]), .q(rx_snap[1+2*c]), .upd());
    sync_bus_tgl #(32) u_r2 (.clk(clk100), .tgl(rx_tick), .d(rxs2[c]), .q(rx_snap[2+2*c]), .upd());
    sync_bus_tgl #(32) u_rd (.clk(clk100), .tgl(rx_tick), .d({8'd0, rx_dec[c]}), .q(rx_geom[c]), .upd());
  end
  sync_bus_tgl #(32) u_rl (.clk(clk100), .tgl(rx_tick), .d({20'd0, rx_lines}), .q(rx_geom[3]), .upd());

  logic [31:0] align_word;
  always_ff @(posedge clk100)
    align_word <= {rx_aligned, 19'd0, al_ofs[2], al_ofs[1], al_ofs[0]};
  logic [16:0] al_hits_s [3];
  always_ff @(posedge clk100) for (int i = 0; i < 3; i++) al_hits_s[i] <= al_hits[i];

  logic cap_done_s;
  sync_bit #(3) u_capd (.clk(clk100), .d(cap_done_tgl), .q(cap_done_s));

  logic [31:0] f_tx, f_rx, f_ref, f_25;
  freq_counter u_f0 (.clk_ref(clk100), .clk_m(tx_clk), .count(f_tx));
  freq_counter u_f1 (.clk_ref(clk100), .clk_m(rx_clk), .count(f_rx));
  freq_counter u_f2 (.clk_ref(clk100), .clk_m(refclk_mon), .count(f_ref));
  freq_counter u_f3 (.clk_ref(clk100), .clk_m(clk25), .count(f_25));

  logic [31:0] st_word;
  logic tx_done_s, rx_done_s, txa_s, rxa_s, cdr_s;
  sync_bit u_s0 (.clk(clk100), .d(tx_done), .q(tx_done_s));
  sync_bit u_s1 (.clk(clk100), .d(rx_done), .q(rx_done_s));
  sync_bit u_s2 (.clk(clk100), .d(tx_active), .q(txa_s));
  sync_bit u_s3 (.clk(clk100), .d(rx_active), .q(rxa_s));
  sync_bit u_s4 (.clk(clk100), .d(rx_cdr_stable), .q(cdr_s));
  logic [3:0] cpll_s, pg_s;
  always_ff @(posedge clk100) begin cpll_s <= cplllock; pg_s <= gtpwrgood; end
  logic [6:0] gin;
  always_ff @(posedge clk100) gin <= {ddc_sda_in, ddc_scl_in, sda_in, scl_in, RX_PWR_DET, IDT_LOL, TX_HPD};
  always_comb st_word = {seq_err, seq_busy, gt_reset_all, 1'b0, cdr_s, rxa_s, txa_s, rx_done_s, tx_done_s,
                         3'd0, pg_s, cpll_s, seq_pc, 4'd0};

  // ------------------------------------------------------------------ register file
  localparam logic [31:0] ID = 32'h4742_4131;  // "GBA1"
  logic        sw_busy_flag, sw_nack_flag;
  logic        bios_wr_pend;
  logic [31:0] fe_reg;
  logic [1:0]  fan_mode;
  logic [15:0] fan_on_th, fan_off_th, temp_raw;
  logic        temp_valid, fan_on;
  logic [1:0]  pl_keys;
  logic [4:0]  bios_wait;
  logic [7:0]  sw_rdata;
  logic [1:0]  rd_pipe;
  logic [19:0] rd_addr_l;

  always_ff @(posedge clk100) begin
    sw_start    <= 1'b0;
    seq_restart <= 1'b0;
    rx_dp_reset <= 1'b0;
    if (rst100) begin
      scratch <= '0; gt_sw_reset <= 1'b0; txpol <= '0; rxpol <= '0; gt_loopback <= '0;
      gpio_ovr_en <= 1'b0; gpio_ovr_val <= '0; cap_arm_tgl <= 1'b0;
      cap_x0 <= 11'd160; cap_y0 <= 11'd40; cap_step <= 2'd2;
      sw_busy_flag <= 1'b0; sw_nack_flag <= 1'b0;
      gba_ctrl <= 32'h0100_0000; gba_maxpak <= 32'h1FFFFF; gba_keys <= '0; gba_rombase <= 32'h6000_0000; gba_rtc <= '0;
      vid_x0 <= 11'd160; vid_y0 <= 11'd40; vid_w <= 11'd960; vid_h <= 11'd640;
      vid_kx <= 17'd16384; vid_ky <= 17'd16384; vid_offx <= '0; vid_offy <= '0;
      vid_ikx <= 16'd1024; vid_iky <= 16'd1024; vid_smooth <= 1'b0; vid_m800 <= 1'b0;
      fe_reg <= '0; fan_mode <= 2'd0; fan_on_th <= 16'd41850; fan_off_th <= 16'd41206;  // 45 / 40 degC
      bios_addr_r <= '0; bios_tgl <= 1'b0; save_clr_tgl <= 1'b0; rtc_tgl <= 1'b0; bios_wr_pend <= 1'b0; bios_wait <= '0;
    end else begin
      // BIOS data register auto-increments after the GBA domain has taken the word
      if (bios_wr_pend) begin
        bios_wait <= bios_wait + 1'b1;
        if (bios_wait == 5'd31) begin bios_wr_pend <= 1'b0; bios_wait <= '0; bios_addr_r <= bios_addr_r + 1'b1; end
      end
      if (wr_req && wr_addr[19:16] == 0) begin
        case (wr_addr[11:2])
          10'h002: scratch <= wr_data;
          10'h004: begin
            gt_sw_reset <= wr_data[0];
            seq_restart <= wr_data[1];
            rx_dp_reset <= wr_data[2];
            txpol       <= wr_data[7:4];
            rxpol       <= wr_data[11:8];
            gt_loopback <= wr_data[14:12];
          end
          10'h005: begin gpio_ovr_val <= wr_data[3:0]; gpio_ovr_en <= wr_data[8]; end
          10'h009: begin  // I2C command
            sw_dev <= wr_data[6:0]; sw_rd <= wr_data[8]; sw_nwr <= wr_data[11:10];
            if (!seq_busy && !i2c_busy) begin sw_start <= 1'b1; sw_busy_flag <= 1'b1; end
          end
          10'h00A: sw_wdata <= wr_data[23:0];
          10'h040: begin gba_ctrl <= wr_data; if (wr_data[16]) save_clr_tgl <= ~save_clr_tgl; if (wr_data[17]) rtc_tgl <= ~rtc_tgl; end
          10'h041: gba_maxpak  <= wr_data;
          10'h042: gba_keys    <= wr_data;
          10'h043: gba_rombase <= wr_data;
          10'h045: bios_addr_r <= wr_data[11:0];
          10'h046: begin bios_data_r <= wr_data; bios_tgl <= ~bios_tgl; bios_wr_pend <= 1'b1; end
          10'h048: gba_rtc     <= wr_data;
          10'h054: fe_reg      <= wr_data;
          10'h055: fan_mode    <= wr_data[1:0];
          10'h056: fan_on_th   <= wr_data[15:0];
          10'h057: fan_off_th  <= wr_data[15:0];
          10'h05A: begin vid_x0 <= wr_data[10:0]; vid_y0 <= wr_data[26:16]; end
          10'h05B: begin vid_w  <= wr_data[10:0]; vid_h  <= wr_data[26:16]; end
          10'h05C: vid_kx      <= wr_data[16:0];
          10'h05D: vid_ky      <= wr_data[16:0];
          10'h05E: vid_offx    <= wr_data[23:0];
          10'h05F: vid_offy    <= wr_data[23:0];
          10'h060: begin vid_ikx <= wr_data[15:0]; vid_iky <= wr_data[31:16]; end
          10'h061: vid_smooth  <= wr_data[0];
          // output mode: a change re-runs the clock bring-up with the other 8T49N241 table
          10'h062: begin vid_m800 <= wr_data[0]; if (wr_data[0] != vid_m800) seq_restart <= 1'b1; end
          10'h024: begin cap_arm_tgl <= ~cap_arm_tgl; end
          10'h025: cap_x0 <= wr_data[10:0];
          10'h026: cap_y0 <= wr_data[10:0];
          10'h027: cap_step <= wr_data[1:0];
          default: ;
        endcase
      end
      if (i2c_done && sw_busy_flag) begin
        sw_busy_flag <= 1'b0; sw_nack_flag <= i2c_nack; sw_rdata <= i2c_rdata;
      end
    end
  end

  // save memory PS port: writes go straight through, reads use rd_addr
  always_comb begin
    sv_we    = (wr_req && wr_addr[19:17] == 3'b100) ? wr_strb : 4'b0000;
    sv_addr  = (wr_req && wr_addr[19:17] == 3'b100) ? wr_addr[16:2] : rd_addr[16:2];
    sv_wdata = wr_data;
  end

  logic [2:0] save_written_s;
  logic [31:0] gba_frames_s, dbg_pc_s, rom_reads_s, cyc_miss_s;
  always_ff @(posedge clk100) begin  // slow-changing debug values, sampled
    save_written_s <= save_written;
    gba_frames_s <= gba_frames; dbg_pc_s <= dbg_pc; rom_reads_s <= rom_reads; cyc_miss_s <= cyc_miss;
  end

  // reads: 2-cycle latency for everything (capture RAM needs 1 + mux)
  assign cap_rd_addr = rd_addr[17:2];
  logic [31:0] rmux;
  always_ff @(posedge clk100) begin
    rd_pipe <= {rd_pipe[0], rd_req};
    if (rd_req) rd_addr_l <= rd_addr;
  end
  always_comb begin
    rmux = 32'hDEAD_BEEF;
    if (rd_addr_l[19:18] == 2'b01) rmux = {8'd0, cap_rd_data};
    else if (rd_addr_l[19:17] == 3'b100) rmux = sv_rdata;
    else if (rd_addr_l[19:16] != 0) rmux = 32'hDEAD_BEEF;
    else case (rd_addr_l[11:2])
      10'h000: rmux = ID;
      10'h001: rmux = 32'h2026_1219;
      10'h002: rmux = scratch;
      10'h003: rmux = st_word;
      10'h004: rmux = {17'd0, gt_loopback, rxpol, txpol, 1'b0, 2'b00, gt_sw_reset};
      10'h005: rmux = {23'd0, gpio_ovr_en, 1'b0, gpio_eff};
      10'h006: rmux = {25'd0, gin};
      10'h007: rmux = {seq_nacks, seq_pc, 6'd0, seq_err, seq_busy};
      10'h00B: rmux = {sw_busy_flag | i2c_busy, sw_nack_flag, 22'd0, sw_rdata};
      10'h010: rmux = tx_snap[0];
      10'h011: rmux = tx_snap[1]; 10'h012: rmux = tx_snap[2];
      10'h013: rmux = tx_snap[3]; 10'h014: rmux = tx_snap[4];
      10'h015: rmux = tx_snap[5]; 10'h016: rmux = tx_snap[6];
      10'h018: rmux = rx_snap[0];
      10'h019: rmux = rx_snap[1]; 10'h01A: rmux = rx_snap[2];
      10'h01B: rmux = rx_snap[3]; 10'h01C: rmux = rx_snap[4];
      10'h01D: rmux = rx_snap[5]; 10'h01E: rmux = rx_snap[6];
      10'h020: rmux = align_word;
      10'h021: rmux = {15'd0, al_hits_s[0]};
      10'h022: rmux = {15'd0, al_hits_s[1]};
      10'h023: rmux = {15'd0, al_hits_s[2]};
      10'h024: rmux = {30'd0, cap_done_s, cap_arm_tgl};
      10'h025: rmux = {21'd0, cap_x0};
      10'h026: rmux = {21'd0, cap_y0};
      10'h027: rmux = {30'd0, cap_step};
      10'h028: rmux = rx_geom[0]; 10'h029: rmux = rx_geom[1]; 10'h02A: rmux = rx_geom[2]; 10'h02B: rmux = rx_geom[3];
      10'h040: rmux = gba_ctrl;
      10'h041: rmux = gba_maxpak;
      10'h042: rmux = gba_keys;
      10'h043: rmux = gba_rombase;
      10'h045: rmux = {20'd0, bios_addr_r};
      10'h048: rmux = gba_rtc;
      10'h04C: rmux = {28'd0, gba_locked, save_written_s};
      10'h04D: rmux = dbg_pc_s;
      10'h04E: rmux = rom_reads_s;
      10'h04F: rmux = cyc_miss_s;
      10'h050: rmux = gba_frames_s;
      10'h054: rmux = fe_reg;
      10'h055: rmux = {30'd0, fan_mode};
      10'h056: rmux = {16'd0, fan_on_th};
      10'h057: rmux = {16'd0, fan_off_th};
      10'h059: rmux = {24'd0, gt_retries};
      10'h05A: rmux = {5'd0, vid_y0, 5'd0, vid_x0};
      10'h05B: rmux = {5'd0, vid_h, 5'd0, vid_w};
      10'h05C: rmux = {15'd0, vid_kx};
      10'h05D: rmux = {15'd0, vid_ky};
      10'h05E: rmux = {8'd0, vid_offx};
      10'h05F: rmux = {8'd0, vid_offy};
      10'h060: rmux = {vid_iky, vid_ikx};
      10'h061: rmux = {31'd0, vid_smooth};
      10'h062: rmux = {31'd0, vid_m800};
      10'h058: rmux = {12'd0, pl_keys, temp_valid, fan_on, temp_raw};
      10'h030: rmux = f_tx;  10'h031: rmux = f_rx;  10'h032: rmux = f_ref;  10'h033: rmux = f_25;
      default: ;
    endcase
  end
  always_ff @(posedge clk100) begin
    rd_ack <= rd_pipe[1];
    if (rd_pipe[1]) rd_data <= rmux;
  end

  // ------------------------------------------------------------------ LED: heartbeat from TX clock
  // ------------------------------------------------------------------ fan, LEDs, PL keys
  logic        hdmi_sink_s, save_pulse;
  logic [2:0]  sw_d;
  sync_bit u_hpd (.clk(clk100), .d(TX_HPD), .q(hdmi_sink_s));
  always_ff @(posedge clk100) sw_d <= save_written_s;
  assign save_pulse = |(save_written_s & ~sw_d);
  board_io u_board (
    .clk(clk100), .rst(rst100),
    .fe_state(fe_reg[2:0]), .fe_busy(fe_reg[4]), .fe_pad(fe_reg[5]),
    .fan_mode(fan_mode), .fan_on_th(fan_on_th), .fan_off_th(fan_off_th),
    .hdmi_up(tx_done_s && !seq_busy), .hdmi_sink(hdmi_sink_s), .hdmi_err(seq_err),
    .keys_active(|gba_keys[9:0]), .save_pulse(save_pulse),
    .temp_raw(temp_raw), .temp_valid(temp_valid), .fan_on(fan_on), .pl_keys(pl_keys),
    .FAN(FAN), .LED_CORE_N(LED_CORE_N), .PL_LED1(PL_LED1), .PL_LED2(PL_LED2), .PL_KEY_N(PL_KEY_N)
  );
endmodule
