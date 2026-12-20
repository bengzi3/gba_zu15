// 1280x720p60 HDMI 1.4 TMDS symbol generator with audio (48 kHz, 16-bit stereo).
// Derived from hdl-util/hdmi hdmi.sv (MIT OR Apache-2.0, Sameer Puri): fixed to
// VIC 4, serializer removed (the 10-bit symbols go to GTH transceivers), audio
// clock replaced by a 48 kHz enable on clk_pixel, runtime DVI/HDMI select.
module hdmi_core #(
  parameter bit [8*8-1:0]  VENDOR_NAME = {"ZU15", 32'd0},
  parameter bit [8*16-1:0] PRODUCT_DESCRIPTION = {"FPGA GBA", 64'd0}
) (
  input  logic        clk_pixel,     // 74.25 MHz
  input  logic        reset,
  input  logic        dvi,           // 1 = plain DVI (no data islands)
  input  logic [23:0] rgb,           // {R,G,B} for (cx,cy) of this cycle
  input  logic        audio_en,      // one cycle per 48 kHz sample
  input  logic [15:0] audio_l,
  input  logic [15:0] audio_r,
  output logic [9:0]  tmds [3],
  output logic [10:0] cx,
  output logic [9:0]  cy,
  output logic        de_out,        // video data period of the symbol in tmds (for checksums)
  output logic [23:0] rgb_out
);
  localparam int FW = 1650, FH = 750, SW = 1280, SH = 720;
  localparam int HS0 = 110, HSZ = 40, VS0 = 5, VSZ = 5;

  logic hsync, vsync;
  always_comb begin
    hsync = (cx >= SW + HS0 && cx < SW + HS0 + HSZ);
    if (cy == SH + VS0 - 1)            vsync = (cx >= SW + HS0);
    else if (cy == SH + VS0 + VSZ - 1) vsync = (cx < SW + HS0);
    else                               vsync = (cy >= SH + VS0 && cy < SH + VS0 + VSZ);
  end

  always_ff @(posedge clk_pixel) begin
    if (reset) begin cx <= '0; cy <= '0; end
    else begin
      cx <= (cx == FW - 1) ? 11'd0 : cx + 1'b1;
      if (cx == FW - 1) cy <= (cy == FH - 1) ? 10'd0 : cy + 1'b1;
    end
  end

  logic video_data_period;
  always_ff @(posedge clk_pixel)
    video_data_period <= !reset && cx < SW && cy < SH;

  // ---------------------------------------------------------------- HDMI periods
  logic video_guard, video_preamble;
  always_ff @(posedge clk_pixel) begin
    video_guard    <= !dvi && cx >= FW - 2 && cx < FW && (cy == FH - 1 || cy < SH - 1);
    video_preamble <= !dvi && cx >= FW - 10 && cx < FW - 2 && (cy == FH - 1 || cy < SH - 1);
  end

  // (1650-1280-2-8-4-2-2-8-4)/32 = 10 packets per line max; use 10
  localparam int NPK = 10;
  logic data_island_period_inst, packet_enable;
  assign data_island_period_inst = !dvi && cx >= SW + 14 && cx < SW + 14 + NPK * 32;
  assign packet_enable = data_island_period_inst && 5'(cx + SW + 18) == 5'd0;

  logic data_island_guard, data_island_preamble, data_island_period;
  always_ff @(posedge clk_pixel) begin
    data_island_guard    <= !dvi && ((cx >= SW + 12 && cx < SW + 14) ||
                                     (cx >= SW + 14 + NPK * 32 && cx < SW + 14 + NPK * 32 + 2));
    data_island_preamble <= !dvi && cx >= SW + 4 && cx < SW + 12;
    data_island_period   <= data_island_period_inst;
  end

  logic [23:0] header;
  logic [55:0] sub [3:0];
  logic [4:0]  packet_pixel_counter;
  logic [15:0] aw [1:0];
  assign aw[0] = audio_l;
  assign aw[1] = audio_r;
  logic video_field_end;
  assign video_field_end = cx == SW - 1 && cy == SH - 1;

  packet_picker #(
    .VIDEO_ID_CODE(4), .VIDEO_RATE(74.25E6), .IT_CONTENT(1'b1),
    .AUDIO_RATE(48000), .AUDIO_BIT_WIDTH(16),
    .VENDOR_NAME(VENDOR_NAME), .PRODUCT_DESCRIPTION(PRODUCT_DESCRIPTION),
    .SOURCE_DEVICE_INFORMATION(8'h08)   // game
  ) u_pp (
    .clk_pixel(clk_pixel), .audio_en(audio_en), .reset(reset), .video_field_end(video_field_end),
    .packet_enable(packet_enable), .packet_pixel_counter(packet_pixel_counter),
    .audio_sample_word(aw), .header(header), .sub(sub)
  );
  logic [8:0] packet_data;
  packet_assembler u_pa (
    .clk_pixel(clk_pixel), .reset(reset), .data_island_period(data_island_period),
    .header(header), .sub(sub), .packet_data(packet_data), .counter(packet_pixel_counter)
  );

  logic [2:0]  mode;
  logic [23:0] video_data;
  logic [5:0]  control_data;
  logic [11:0] data_island_data;
  always_ff @(posedge clk_pixel) begin
    if (reset) begin
      mode <= 3'd0; video_data <= '0; control_data <= '0; data_island_data <= '0;
    end else begin
      mode <= data_island_guard ? 3'd4 : data_island_period ? 3'd3 : video_guard ? 3'd2 :
              video_data_period ? 3'd1 : 3'd0;
      video_data <= rgb;
      control_data <= {{1'b0, data_island_preamble}, {1'b0, video_preamble || data_island_preamble}, {vsync, hsync}};
      data_island_data[11:4] <= packet_data[8:1];
      data_island_data[3]    <= cx != 0;
      data_island_data[2]    <= packet_data[0];
      data_island_data[1:0]  <= {vsync, hsync};
    end
  end

  // TMDS channel: video_data byte order is {R,G,B} -> channel 2,1,0
  for (genvar i = 0; i < 3; i++) begin : g_ch
    tmds_channel #(.CN(i)) u_ch (
      .clk_pixel(clk_pixel), .video_data(video_data[i*8 +: 8]),
      .data_island_data(data_island_data[i*4 +: 4]), .control_data(control_data[i*2 +: 2]),
      .mode(mode), .tmds(tmds[i])
    );
  end

  // copies aligned with the tmds outputs (tmds_channel registers mode/video_data once)
  always_ff @(posedge clk_pixel) begin
    de_out  <= (mode == 3'd1);
    rgb_out <= video_data;
  end
endmodule
