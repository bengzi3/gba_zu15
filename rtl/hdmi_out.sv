// HDMI 720p60 output path: 74.25 MHz pixel clock derived from the 37.125 MHz GT TX
// user clock, HDMI symbol generation with audio, and a 2:1 gearbox (through a small
// async FIFO) into the three 20-bit GT data lanes. Pixel source: GBA framebuffer
// (gba_video, latency 3) or test pattern, addressed with look-ahead coordinates.
module hdmi_out (
  input  logic        tx_clk,          // 37.125 MHz GT user clock (BUFG_GT)
  input  logic        tx_rst,
  input  logic        dvi,             // 1 = DVI, 0 = HDMI with audio
  input  logic        mode800,         // 1 = 1280x800 (pixel clock 71 MHz from a 142 MHz refclk)
  input  logic        test_pattern,
  input  logic        menu_en,         // show the menu layer
  input  logic        menu_overlay,    // menu colour index 0 is transparent (game shows through)
  // menu layer, written by the PS (mclk domain): 640x360 8-bit indexed, 2x scaled
  input  logic        mclk,
  input  logic [15:0] m_waddr,         // 32-bit word address (4 pixels)
  input  logic [31:0] m_wdata,
  input  logic [3:0]  m_we,
  input  logic        pal_we,
  input  logic [7:0]  pal_addr,
  input  logic [23:0] pal_data,
  output logic [19:0] lane [3],        // to GT (tx_clk domain)
  // GBA framebuffer write side
  input  logic        gclk,
  input  logic        grst,
  input  logic [15:0] pix_addr,
  input  logic [7:0]  pix_x,
  input  logic [7:0]  pix_y,
  input  logic [17:0] pix_data,
  input  logic        pix_we,
  output logic [31:0] gba_frames,
  // GBA audio (gclk domain)
  input  logic [15:0] snd_l,
  input  logic [15:0] snd_r,
  input  logic [3:0]  volume_shift,    // attenuation (right shift), synchronous-ish static
  // GBA picture window and scale (static, set by the PS)
  input  logic [10:0] win_x0, win_y0, win_w, win_h,
  input  logic [16:0] scale_kx, scale_ky,
  input  logic [23:0] scale_offx, scale_offy,
  input  logic [15:0] scale_ikx, scale_iky,
  input  logic        smooth,
  // checksums (clk_pix domain, like tmds_tx_2ppc)
  output logic [31:0] sum_s1 [3],
  output logic [31:0] sum_s2 [3],
  output logic [31:0] frame_cnt,
  output logic        frame_tick,
  output logic        clk_pix_out,
  output logic        pix_locked
);
  // ------------------------------------------------------------ pixel clock
  logic fb, clk_pix_u, clk_pix;
  MMCME4_BASE #(
    .CLKIN1_PERIOD(26.936), .CLKFBOUT_MULT_F(32.0), .DIVCLK_DIVIDE(1), .CLKOUT0_DIVIDE_F(16.0)
  ) u_mmcm (
    .CLKIN1(tx_clk), .CLKFBIN(fb), .CLKFBOUT(fb), .CLKOUT0(clk_pix_u),
    .CLKOUT0B(), .CLKOUT1(), .CLKOUT1B(), .CLKOUT2(), .CLKOUT2B(), .CLKOUT3(), .CLKOUT3B(),
    .CLKOUT4(), .CLKOUT5(), .CLKOUT6(), .CLKFBOUTB(), .LOCKED(pix_locked), .PWRDWN(1'b0), .RST(tx_rst)
  );
  BUFG u_bufg (.I(clk_pix_u), .O(clk_pix));
  assign clk_pix_out = clk_pix;

  logic prst;
  sync_bit #(4, 1) u_prst (.clk(clk_pix), .d(tx_rst | !pix_locked), .q(prst));
  logic dvi_s, tp_s, m800;
  sync_bit u_dvi (.clk(clk_pix), .d(dvi), .q(dvi_s));
  sync_bit u_m800 (.clk(clk_pix), .d(mode800), .q(m800));
  logic [10:0] FWm;    // frame width
  logic [9:0]  FHm, SHm, MY0;   // frame height, active height, menu layer top
  assign FWm = m800 ? 11'd1440 : 11'd1650;
  assign FHm = m800 ? 10'd823  : 10'd750;
  assign SHm = m800 ? 10'd800  : 10'd720;
  assign MY0 = m800 ? 10'd40   : 10'd0;
  sync_bit u_tps (.clk(clk_pix), .d(test_pattern), .q(tp_s));

  // ------------------------------------------------------------ audio: 48 kHz strobe, exact:
  // 8 per 12375 clocks at 74.25 MHz, 6 per 8875 clocks at 71 MHz
  logic [13:0] aacc, astep, amod;
  logic        audio_en;
  assign astep = m800 ? 14'd6 : 14'd8;
  assign amod  = m800 ? 14'd8875 : 14'd12375;
  always_ff @(posedge clk_pix) begin
    if (prst) begin aacc <= '0; audio_en <= 1'b0; end
    else if (aacc + astep >= amod) begin aacc <= aacc + astep - amod; audio_en <= 1'b1; end
    else begin aacc <= aacc + astep; audio_en <= 1'b0; end
  end
  // sample-on-demand from the GBA domain (toggle request / acknowledge)
  logic req_t, ack_g, ack_s;
  logic [31:0] hold_g;
  logic req_g, req_gd;
  sync_bit u_req (.clk(gclk), .d(req_t), .q(req_g));
  always_ff @(posedge gclk) begin
    req_gd <= req_g;
    if (req_g != req_gd) begin hold_g <= {snd_l, snd_r}; ack_g <= req_g; end
  end
  sync_bit u_ack (.clk(clk_pix), .d(ack_g), .q(ack_s));
  logic ack_sd;
  logic signed [15:0] aud_l, aud_r;
  always_ff @(posedge clk_pix) begin
    if (prst) begin req_t <= 1'b0; ack_sd <= 1'b0; aud_l <= '0; aud_r <= '0; end
    else begin
      if (audio_en) req_t <= ~req_t;
      ack_sd <= ack_s;
      if (ack_s != ack_sd) begin
        aud_l <= $signed(hold_g[31:16]) >>> volume_shift;
        aud_r <= $signed(hold_g[15:0])  >>> volume_shift;
      end
    end
  end

  // ------------------------------------------------------------ HDMI core + pixel source
  logic [10:0] cx;
  logic [9:0]  cy;
  logic [23:0] rgb;
  logic [9:0]  tm [3];
  logic        de_q;
  logic [23:0] rgb_q;
  hdmi_core u_core (
    .clk_pixel(clk_pix), .reset(prst), .dvi(dvi_s), .m800(m800), .rgb(rgb),
    .audio_en(audio_en), .audio_l(aud_l), .audio_r(aud_r),
    .tmds(tm), .cx(cx), .cy(cy), .de_out(de_q), .rgb_out(rgb_q)
  );

  // look-ahead coordinates: sources have LAT cycles of latency, hdmi_core wants rgb for (cx,cy) now
  localparam int LAT = 3;
  logic [10:0] lx;
  logic [9:0]  ly;
  always_comb begin
    if (cx + LAT >= FWm) begin
      lx = cx + LAT - FWm;
      ly = (cy >= FHm - 1) ? 10'd0 : cy + 1'b1;
    end else begin
      lx = cx + LAT;
      ly = cy;
    end
  end
  logic fstart;
  assign fstart = (lx == 0) && (ly == 0);
  // the GBA scaler has one more cycle of latency than the other sources
  localparam int LATG = 6;
  logic [10:0] gx;
  logic [9:0]  gy;
  always_comb begin
    if (cx + LATG >= FWm) begin
      gx = cx + LATG - FWm;
      gy = (cy >= FHm - 1) ? 10'd0 : cy + 1'b1;
    end else begin
      gx = cx + LATG;
      gy = cy;
    end
  end

  logic [23:0] gv, gv1, tpix, tp1, tp2;
  gba_video u_gv (
    .wclk(gclk), .wrst(grst), .pix_addr(pix_addr), .pix_x(pix_x), .pix_y(pix_y), .pix_data(pix_data), .pix_we(pix_we),
    .frames_done(gba_frames),
    .vclk(clk_pix), .vrst(prst), .x(gx), .y({1'b0, gy}), .frame_start((gx == 0) && (gy == 0)),
    .rgb0(gv), .rgb1(gv1), .border(24'h000000),
    .win_x0(win_x0), .win_y0(win_y0), .win_w(win_w), .win_h(win_h),
    .kx(scale_kx), .ky(scale_ky), .offx(scale_offx), .offy(scale_offy),
    .ikx(scale_ikx), .iky(scale_iky), .smooth(smooth)
  );
  logic [15:0] tframe;
  always_ff @(posedge clk_pix) if (prst) tframe <= '0; else if (fstart) tframe <= tframe + 1'b1;
  test_pattern u_tp (.clk(clk_pix), .x(lx), .y({1'b0, ly}), .frame(tframe), .rgb0(tpix), .rgb1());
  always_ff @(posedge clk_pix) begin tp1 <= tpix; tp2 <= tp1; end
  // ------------------------------------------------------------ menu layer (latency 3, like gba_video)
  logic menu_s, ovl_s;
  sync_bit u_mens (.clk(clk_pix), .d(menu_en), .q(menu_s));
  sync_bit u_ovls (.clk(clk_pix), .d(menu_overlay), .q(ovl_s));
  // the 640x360 layer, 2x scaled, covers lines MY0..MY0+719 (centred in 1280x800)
  logic [17:0] maddr;
  logic [7:0]  midx, midx_d;
  logic [23:0] mrgb;
  logic [9:0]  mly;
  logic        min1, min2, min3;
  assign mly = ly - MY0;
  always_ff @(posedge clk_pix) begin
    maddr <= {mly[9:1], 9'd0} + {mly[9:1], 7'd0} + lx[10:1];  // (mly/2)*640 + lx/2
    min1  <= (ly >= MY0) && (ly < MY0 + 10'd720);
    min2  <= min1;
    min3  <= min2;
  end
  xpm_memory_sdpram #(
    .MEMORY_SIZE(57600*32), .MEMORY_PRIMITIVE("block"), .CLOCKING_MODE("independent_clock"),
    .WRITE_DATA_WIDTH_A(32), .BYTE_WRITE_WIDTH_A(8), .ADDR_WIDTH_A(16),
    .READ_DATA_WIDTH_B(8), .ADDR_WIDTH_B(18), .READ_LATENCY_B(1), .WRITE_MODE_B("read_first"),
    .MEMORY_INIT_PARAM("0"), .USE_MEM_INIT(0), .AUTO_SLEEP_TIME(0), .ECC_MODE("no_ecc"),
    .MEMORY_OPTIMIZATION("true"), .WAKEUP_TIME("disable_sleep"), .USE_EMBEDDED_CONSTRAINT(0)
  ) u_menu (
    .clka(mclk), .ena(1'b1), .wea(m_we), .addra(m_waddr), .dina(m_wdata),
    .clkb(clk_pix), .rstb(1'b0), .enb(1'b1), .regceb(1'b1), .addrb(maddr), .doutb(midx),
    .injectdbiterra(1'b0), .injectsbiterra(1'b0), .dbiterrb(), .sbiterrb(), .sleep(1'b0)
  );
  (* ram_style = "distributed" *) logic [23:0] pal [256];
  always_ff @(posedge mclk) if (pal_we) pal[pal_addr] <= pal_data;
  always_ff @(posedge clk_pix) begin mrgb <= pal[midx]; midx_d <= midx; end

  // full menu: layer, black above/below it; overlay: index 0 and outside the layer show the game
  assign rgb = tp_s ? tp2 :
               (menu_s && !ovl_s) ? (min3 ? mrgb : 24'h000000) :
               (menu_s && min3 && midx_d != 8'd0) ? mrgb : gv;

  // ------------------------------------------------------------ checksums over the video symbols
  logic vs_q, vs_qd;
  logic [31:0] a1 [3], a2 [3];
  assign vs_q = (cy >= SHm + 10'd5 && cy < SHm + 10'd10);
  always_ff @(posedge clk_pix) begin
    if (prst) begin
      vs_qd <= 1'b0; frame_cnt <= '0; frame_tick <= 1'b0;
      for (int c = 0; c < 3; c++) begin a1[c] <= '0; a2[c] <= '0; end
    end else begin
      vs_qd <= vs_q;
      if (vs_q && !vs_qd) begin
        for (int c = 0; c < 3; c++) begin
          sum_s1[c] <= a1[c]; sum_s2[c] <= a2[c]; a1[c] <= '0; a2[c] <= '0;
        end
        frame_cnt <= frame_cnt + 1'b1;
        frame_tick <= ~frame_tick;
      end else if (de_q) begin
        for (int c = 0; c < 3; c++) begin
          a1[c] <= a1[c] + rgb_q[c*8 +: 8];
          a2[c] <= a2[c] + a1[c] + rgb_q[c*8 +: 8];
        end
      end
    end
  end

  // ------------------------------------------------------------ 2:1 gearbox into the GT clock domain
  logic        phase;
  logic [29:0] first;
  logic [59:0] wdata;
  logic        wen;
  always_ff @(posedge clk_pix) begin
    if (prst) begin phase <= 1'b0; wen <= 1'b0; end
    else begin
      phase <= ~phase;
      wen <= phase;
      if (!phase) first <= {tm[2], tm[1], tm[0]};
      else wdata <= {tm[2], first[29:20], tm[1], first[19:10], tm[0], first[9:0]};
    end
  end
  logic [59:0] rdata;
  logic        empty, rd_en, wr_rst_busy, rd_rst_busy, prog_empty, started;
  xpm_fifo_async #(
    .FIFO_MEMORY_TYPE("distributed"), .FIFO_WRITE_DEPTH(16), .WRITE_DATA_WIDTH(60), .READ_DATA_WIDTH(60),
    .READ_MODE("fwft"), .FIFO_READ_LATENCY(0), .CDC_SYNC_STAGES(2), .RELATED_CLOCKS(0),
    .PROG_EMPTY_THRESH(5), .USE_ADV_FEATURES("0200"), .DOUT_RESET_VALUE("0"), .ECC_MODE("no_ecc"),
    .FULL_RESET_VALUE(0), .PROG_FULL_THRESH(10), .RD_DATA_COUNT_WIDTH(5), .WR_DATA_COUNT_WIDTH(5),
    .SIM_ASSERT_CHK(0), .WAKEUP_TIME(0)
  ) u_fifo (
    .wr_clk(clk_pix), .rst(prst), .wr_en(wen && !wr_rst_busy), .din(wdata), .full(), .wr_rst_busy(wr_rst_busy),
    .rd_clk(tx_clk), .rd_en(rd_en), .dout(rdata), .empty(empty), .rd_rst_busy(rd_rst_busy),
    .prog_empty(prog_empty), .sleep(1'b0), .injectsbiterr(1'b0), .injectdbiterr(1'b0),
    .almost_empty(), .almost_full(), .data_valid(), .dbiterr(), .sbiterr(), .overflow(),
    .prog_full(), .rd_data_count(), .underflow(), .wr_ack(), .wr_data_count()
  );
  always_ff @(posedge tx_clk) begin
    if (tx_rst) started <= 1'b0;
    else if (!prog_empty && !rd_rst_busy) started <= 1'b1;
  end
  assign rd_en = started && !empty;
  always_ff @(posedge tx_clk) begin
    lane[0] <= rd_en ? rdata[19:0]  : 20'hD5354;   // ctrl tokens if starved
    lane[1] <= rd_en ? rdata[39:20] : 20'hD5354;
    lane[2] <= rd_en ? rdata[59:40] : 20'hD5354;
  end
endmodule
