// GBA core (MiSTer gba_top) + its external memories for the ZU15 board.
//   ROM      : PS DDR, read through S_AXI_HP0 (64-bit), one outstanding read.
//   WRAM     : 256 KB on-chip.
//   Save mem : 128 KB on-chip (SRAM/Flash/EEPROM bytes), second port for the PS.
// Everything here runs on clk (~100.663 MHz = 6 x 16.777216 MHz).
module gba_system (
  input  logic        clk,
  input  logic        rst,
  // control (synchronous to clk)
  input  logic        gba_on,
  input  logic [24:0] max_pak_addr,     // last valid dword address of the ROM
  input  logic        flash_1m,
  input  logic        sram_quirk,
  input  logic        memory_remap,
  input  logic        gpio_quirk,       // RTC/solar GPIO at 0x080000C4
  input  logic        sprite_quirk,
  input  logic [1:0]  blend,
  input  logic [9:0]  keys,             // GBA order: A B Sel Start R L U D R L (active high)
  input  logic        rtc_new,
  input  logic [31:0] rtc_time,
  input  logic        fast_forward,
  input  logic        pause,            // freezes the core (no reset)
  // BIOS write (synchronous to clk)
  input  logic        bios_wr,
  input  logic [11:0] bios_addr,
  input  logic [31:0] bios_data,
  // ROM AXI4 read master
  input  logic [39:0] rom_base,
  output logic [39:0] m_araddr,
  output logic [7:0]  m_arlen,
  output logic [2:0]  m_arsize,
  output logic [1:0]  m_arburst,
  output logic [3:0]  m_arcache,
  output logic [2:0]  m_arprot,
  output logic        m_arvalid,
  input  logic        m_arready,
  input  logic [63:0] m_rdata,
  input  logic        m_rvalid,
  input  logic        m_rlast,
  output logic        m_rready,
  // save memory, PS side (clk_ps domain), 32-bit words
  input  logic        clk_ps,
  input  logic [14:0] sv_addr,
  input  logic [31:0] sv_wdata,
  input  logic [3:0]  sv_we,
  output logic [31:0] sv_rdata,
  // video
  output logic [15:0] pix_addr,
  output logic [7:0]  pix_x,          // 0..239
  output logic [7:0]  pix_y,          // 0..159
  output logic [17:0] pix_data,
  output logic        pix_we,
  // audio
  output logic [15:0] snd_l,
  output logic [15:0] snd_r,
  // status
  output logic [2:0]  save_written,     // sticky {flash, sram, eeprom}, cleared by save_clear
  input  logic        save_clear,
  output logic [31:0] dbg_pc,
  output logic [31:0] rom_reads,
  output logic [31:0] cycles_missing,
  output logic        rumble
);

  // ---------------------------------------------------------------- core
  logic        sd_ena, sd_done;
  logic [24:0] sd_addr;
  logic [31:0] sd_data, sd_data2;
  logic [31:0] bus_din, bus_dout;
  logic [25:0] bus_adr;
  logic        bus_rnw, bus_ena, bus_done;
  logic [63:0] ss_din;
  logic [25:0] ss_adr;
  logic        ss_rnw, ss_ena, ss_active;
  logic [7:0]  ss_be;
  logic        ss_done;
  logic        s_eeprom, s_sram, s_flash;
  integer      px_x, px_y, px_a;

  gba_top #(
    .Softmap_GBA_Gamerom_ADDR(0),
    .Softmap_GBA_WRam_ADDR(131072),
    .Softmap_GBA_FLASH_ADDR(0),
    .Softmap_GBA_EEPROM_ADDR(0),
    .Softmap_SaveState_ADDR(58720256),
    .Softmap_Rewind_ADDR(33554432),
    .is_simu(1'b0),
    .turbosound(1'b1)
  ) u_gba (
    .clk100(clk),
    .GBA_on(gba_on),
    .GBA_lockspeed(!fast_forward),
    .GBA_cputurbo(1'b0),
    .GBA_flash_1m(flash_1m),
    .CyclePrecalc(pause ? 16'd0 : 16'd100),
    .Underclock(2'b00),
    .MaxPakAddr(max_pak_addr),
    .CyclesMissing(cycles_missing),
    .CyclesVsyncSpeed(),
    .SramFlashEnable(!sram_quirk),
    .memory_remap(memory_remap),
    .matrix_mapper(1'b0),
    .increaseSSHeaderCount(1'b1),
    .save_state(1'b0),
    .load_state(1'b0),
    .interframe_blend(blend),
    .maxpixels(sprite_quirk),
    .shade_mode(3'd0),
    .hdmode2x_bg(1'b0),
    .hdmode2x_obj(1'b0),
    .specialmodule(gpio_quirk),
    .solar_in(3'd0),
    .tilt(1'b0),
    .rewind_on(1'b0),
    .rewind_active(1'b0),
    .savestate_number(0),
    .RTC_timestampNew(rtc_new),
    .RTC_timestampIn(rtc_time),
    .RTC_timestampSaved(32'd0),
    .RTC_savedtimeIn(42'd0),
    .RTC_saveLoaded(1'b0),
    .RTC_timestampOut(),
    .RTC_savedtimeOut(),
    .RTC_inuse(),
    .cheat_clear(1'b0),
    .cheats_enabled(1'b0),
    .cheat_on(1'b0),
    .cheat_in(128'd0),
    .cheats_active(),
    .sdram_read_ena(sd_ena),
    .sdram_read_done(sd_done),
    .sdram_read_addr(sd_addr),
    .sdram_read_data(sd_data),
    .sdram_second_dword(sd_data2),
    .bus_out_Din(bus_din),
    .bus_out_Dout(bus_dout),
    .bus_out_Adr(bus_adr),
    .bus_out_rnw(bus_rnw),
    .bus_out_ena(bus_ena),
    .bus_out_done(bus_done),
    .SAVE_out_Din(ss_din),
    .SAVE_out_Dout(64'd0),
    .SAVE_out_Adr(ss_adr),
    .SAVE_out_rnw(ss_rnw),
    .SAVE_out_ena(ss_ena),
    .SAVE_out_active(ss_active),
    .SAVE_out_be(ss_be),
    .SAVE_out_done(ss_done),
    .bios_wraddr(bios_addr),
    .bios_wrdata(bios_data),
    .bios_wr(bios_wr),
    .save_eeprom(s_eeprom),
    .save_sram(s_sram),
    .save_flash(s_flash),
    .load_done(),
    .KeyA(keys[0]), .KeyB(keys[1]), .KeySelect(keys[2]), .KeyStart(keys[3]),
    .KeyRight(keys[4]), .KeyLeft(keys[5]), .KeyUp(keys[6]), .KeyDown(keys[7]),
    .KeyR(keys[8]), .KeyL(keys[9]),
    .AnalogTiltX(8'sd0), .AnalogTiltY(8'sd0),
    .Rumble(rumble),
    .GBA_BusAddr(28'd0), .GBA_BusRnW(1'b1), .GBA_BusACC(2'd0), .GBA_BusWriteData(32'd0),
    .GBA_BusReadData(), .GBA_Bus_written(1'b0),
    .pixel_out_x(px_x), .pixel_out_y(px_y), .pixel_out_addr(px_a),
    .pixel_out_data(pix_data), .pixel_out_we(pix_we),
    .largeimg_out_base(), .largeimg_out_addr(), .largeimg_out_data(), .largeimg_out_req(),
    .largeimg_out_done(1'b1), .largeimg_newframe(1'b0), .largeimg_singlebuf(1'b0),
    .sound_out_left(snd_l), .sound_out_right(snd_r),
    .debug_cpu_pc(dbg_pc), .debug_cpu_mixed(), .debug_irq(), .debug_dma(), .debug_mem()
  );
  assign pix_addr = px_a[15:0];
  assign pix_x    = px_x[7:0];
  assign pix_y    = px_y[7:0];

  always_ff @(posedge clk) ss_done <= ss_ena;

  // ---------------------------------------------------------------- save flags
  always_ff @(posedge clk) begin
    if (rst || save_clear) save_written <= '0;
    else save_written <= save_written | {s_flash, s_sram, s_eeprom};
  end

  // ---------------------------------------------------------------- ROM reader
  typedef enum logic [1:0] {R_IDLE, R_AR, R_R, R_SECOND} rst_t;
  rst_t rs;
  logic        rhalf;
  logic [31:0] rother;
  assign m_arlen   = 8'd0;
  assign m_arsize  = 3'd3;     // 8 bytes
  assign m_arburst = 2'b01;
  assign m_arcache = 4'b0011;
  assign m_arprot  = 3'b000;
  assign m_rready  = 1'b1;

  always_ff @(posedge clk) begin
    sd_done <= 1'b0;
    if (rst) begin
      rs <= R_IDLE; m_arvalid <= 1'b0; rom_reads <= '0;
    end else begin
      case (rs)
        R_IDLE: if (sd_ena) begin
          m_araddr  <= rom_base + {15'd0, sd_addr[24:1], 3'b000};
          m_arvalid <= 1'b1;
          rhalf     <= sd_addr[0];
          rs        <= R_AR;
          rom_reads <= rom_reads + 1'b1;
        end
        R_AR: if (m_arready) begin m_arvalid <= 1'b0; rs <= R_R; end
        R_R: if (m_rvalid) begin
          sd_data  <= rhalf ? m_rdata[63:32] : m_rdata[31:0];
          rother   <= rhalf ? m_rdata[31:0]  : m_rdata[63:32];
          sd_done  <= 1'b1;
          rs       <= R_SECOND;
        end
        R_SECOND: begin sd_data2 <= rother; rs <= R_IDLE; end
      endcase
    end
  end

  // ---------------------------------------------------------------- WRAM 64K x 32
  (* ram_style = "ultra" *) logic [31:0] wram [65536];
  // ---------------------------------------------------------------- save mem 32K x 32 (byte lanes)

  logic        is_wram;
  logic [15:0] wa;
  logic [16:0] sa;
  logic [1:0]  bus_pipe;
  logic        bus_rd_l, bus_wram_l;
  logic [1:0]  lane_l;
  logic [31:0] wq, sq, wq2, sq2;  // sq from XPM below
  logic [31:0] lane_w;

  assign is_wram = bus_adr >= 26'd131072;
  assign wa = bus_adr[15:0];
  assign sa = bus_adr[16:0];   // byte address in save memory
  always_comb lane_w = {4{bus_din[7:0]}};

  always_ff @(posedge clk) begin
    if (bus_ena && !bus_rnw && is_wram) wram[wa] <= bus_din;
    wq  <= wram[wa];
    wq2 <= wq;
  end

  logic [3:0] sv_lane_we;
  always_comb begin
    sv_lane_we = '0;
    if (bus_ena && !bus_rnw && !is_wram) sv_lane_we[sa[1:0]] = 1'b1;
  end
  always_ff @(posedge clk) sq2 <= sq;

  // save memory: port A = GBA (byte lanes), port B = PS (32-bit words)
  xpm_memory_tdpram #(
    .MEMORY_SIZE(32768*32), .MEMORY_PRIMITIVE("block"), .CLOCKING_MODE("independent_clock"),
    .WRITE_DATA_WIDTH_A(32), .READ_DATA_WIDTH_A(32), .BYTE_WRITE_WIDTH_A(8), .ADDR_WIDTH_A(15),
    .READ_LATENCY_A(1), .WRITE_MODE_A("read_first"),
    .WRITE_DATA_WIDTH_B(32), .READ_DATA_WIDTH_B(32), .BYTE_WRITE_WIDTH_B(8), .ADDR_WIDTH_B(15),
    .READ_LATENCY_B(1), .WRITE_MODE_B("read_first"),
    .MEMORY_INIT_PARAM("0"), .USE_MEM_INIT(0), .AUTO_SLEEP_TIME(0),
    .ECC_MODE("no_ecc"), .MEMORY_OPTIMIZATION("true"), .WAKEUP_TIME("disable_sleep")
  ) u_svm (
    .clka(clk), .rsta(1'b0), .ena(1'b1), .regcea(1'b1), .wea(sv_lane_we), .addra(sa[16:2]),
    .dina({4{bus_din[7:0]}}), .douta(sq),
    .clkb(clk_ps), .rstb(1'b0), .enb(1'b1), .regceb(1'b1), .web(sv_we), .addrb(sv_addr),
    .dinb(sv_wdata), .doutb(sv_rdata),
    .injectdbiterra(1'b0), .injectsbiterra(1'b0), .injectdbiterrb(1'b0), .injectsbiterrb(1'b0),
    .dbiterra(), .sbiterra(), .dbiterrb(), .sbiterrb(), .sleep(1'b0)
  );

  // done 3 cycles after ena (address held stable by the core until done)
  logic [2:0] bp;
  always_ff @(posedge clk) begin
    if (rst) bp <= '0;
    else bp <= {bp[1:0], bus_ena};
    if (bus_ena) begin bus_wram_l <= is_wram; lane_l <= sa[1:0]; end
  end
  assign bus_done = bp[2];
  always_comb begin
    if (bus_wram_l) bus_dout = wq2;
    else            bus_dout = {24'd0, sq2[lane_l*8 +: 8]};
  end

endmodule
