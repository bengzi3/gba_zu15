// Board housekeeping on clk (100 MHz): die temperature (PL SYSMON), fan on/off with
// hysteresis (the fan must not be PWM-driven), status LEDs and the two PL keys.
//
// Fan (G11, high = on): auto mode turns it on at >= on_th and off at <= off_th after a
// minimum on-time, like the factory firmware (45 / 40 degC). Above 75 degC it is forced
// on in every mode; until the first temperature reading it is on.
//
// Core-board LEDs (active low): green = system state, yellow = activity, red = fault.
// Carrier PL_LED1 = HDMI output running (fast blink: init error), PL_LED2 = pad input.
// (The FH1159 HPD line reads low even with a monitor attached, so it is not used.)
module board_io #(
  parameter int CLK_HZ = 100_000_000
) (
  input  logic        clk,
  input  logic        rst,
  // from the PS
  input  logic [2:0]  fe_state,     // 0 boot, 1 game list, 2 in game, 3 game paused (menu)
  input  logic        fe_busy,      // loading a ROM / writing a save
  input  logic        fe_pad,       // a game pad is connected
  input  logic [1:0]  fan_mode,     // 0 auto, 1 force on, 2 force off
  input  logic [15:0] fan_on_th,    // SYSMON codes
  input  logic [15:0] fan_off_th,
  // from the system
  input  logic        hdmi_up,      // GT TX running, init sequence done
  input  logic        hdmi_sink,    // monitor hot-plug detect
  input  logic        hdmi_err,     // init sequence error
  input  logic        keys_active,  // any GBA key pressed
  input  logic        save_pulse,   // the game wrote its save memory
  // status
  output logic [15:0] temp_raw,
  output logic        temp_valid,
  output logic        fan_on,
  output logic [1:0]  pl_keys,      // debounced, 1 = pressed
  // pins
  output logic        FAN,
  output logic [2:0]  LED_CORE_N,   // {red, green, yellow}, active low
  output logic        PL_LED1,
  output logic        PL_LED2,
  input  logic [1:0]  PL_KEY_N
);
  // ------------------------------------------------------------------ SYSMON temperature
  logic        den, drdy;
  logic [15:0] dout;
  SYSMONE4 #(
    .INIT_40(16'h0000), .INIT_41(16'h0000), .INIT_42(16'h1400),   // default sequencer mode, ADCCLK = DCLK/20 = 5 MHz
    .SIM_MONITOR_FILE("design.txt"), .SIM_DEVICE("ZYNQ_ULTRASCALE")
  ) u_sysmon (
    .DCLK(clk), .DEN(den), .DADDR(8'h00), .DWE(1'b0), .DI(16'h0000), .DO(dout), .DRDY(drdy),
    .RESET(rst), .CONVST(1'b0), .CONVSTCLK(1'b0),
    .VP(1'b0), .VN(1'b0), .VAUXP(16'h0000), .VAUXN(16'h0000),
    .ALM(), .OT(), .BUSY(), .CHANNEL(), .EOC(), .EOS(), .JTAGBUSY(), .JTAGLOCKED(), .JTAGMODIFIED(),
    .MUXADDR(), .I2C_SCLK(1'b1), .I2C_SDA(1'b1), .I2C_SCLK_TS(), .I2C_SDA_TS(), .SMBALERT_TS(),
    .ADC_DATA()
  );

  localparam int TICK_MS = CLK_HZ / 1000;
  logic [$clog2(TICK_MS)-1:0] mscnt;
  logic ms;
  always_ff @(posedge clk) begin
    ms <= 1'b0;
    if (rst || mscnt == TICK_MS - 1) begin mscnt <= '0; ms <= !rst; end
    else mscnt <= mscnt + 1'b1;
  end
  logic [31:0] msec;   // free-running millisecond counter for patterns
  always_ff @(posedge clk) if (rst) msec <= '0; else if (ms) msec <= msec + 1'b1;

  // read the temperature register every 100 ms
  logic [6:0] rdiv;
  logic       pend;
  always_ff @(posedge clk) begin
    den <= 1'b0;
    if (rst) begin rdiv <= '0; pend <= 1'b0; temp_valid <= 1'b0; temp_raw <= '0; end
    else begin
      if (ms) rdiv <= (rdiv == 99) ? 7'd0 : rdiv + 1'b1;
      if (ms && rdiv == 99 && !pend) begin den <= 1'b1; pend <= 1'b1; end
      if (drdy && pend) begin
        pend <= 1'b0;
        // smooth: first sample taken as is, then 1/8 IIR
        temp_raw   <= temp_valid ? temp_raw + ($signed({1'b0, dout}) - $signed({1'b0, temp_raw})) / 8 : dout;
        temp_valid <= 1'b1;
      end
    end
  end

  // ------------------------------------------------------------------ fan
  localparam logic [15:0] T_HOT = 16'd45069;   // 75 degC: (75 + 280.2309) * 65536 / 509.314
  logic        auto_on;
  logic [15:0] on_sec;     // seconds the fan has been on (auto)
  logic [9:0]  sdiv;
  always_ff @(posedge clk) begin
    if (rst) begin auto_on <= 1'b1; on_sec <= '0; sdiv <= '0; end
    else begin
      if (ms) sdiv <= (sdiv == 999) ? 10'd0 : sdiv + 1'b1;
      if (ms && sdiv == 999 && on_sec != '1) on_sec <= on_sec + 1'b1;
      if (!temp_valid) auto_on <= 1'b1;
      else if (!auto_on && temp_raw >= fan_on_th) begin auto_on <= 1'b1; on_sec <= '0; end
      else if (auto_on && temp_raw <= fan_off_th && on_sec >= 16'd20) auto_on <= 1'b0;
    end
  end
  logic hot;
  assign hot = !temp_valid || temp_raw >= T_HOT;
  always_ff @(posedge clk) begin
    case (fan_mode)
      2'd1:    fan_on <= 1'b1;
      2'd2:    fan_on <= hot;
      default: fan_on <= auto_on || hot;
    endcase
  end
  assign FAN = fan_on;

  // ------------------------------------------------------------------ keys (20 ms debounce)
  logic [1:0] ks1, ks2;
  logic [4:0] kcnt [2];
  always_ff @(posedge clk) begin
    ks1 <= ~PL_KEY_N; ks2 <= ks1;
    for (int i = 0; i < 2; i++) begin
      if (rst) begin kcnt[i] <= '0; pl_keys[i] <= 1'b0; end
      else if (ks2[i] == pl_keys[i]) kcnt[i] <= '0;
      else if (ms) begin
        if (kcnt[i] == 5'd20) begin pl_keys[i] <= ks2[i]; kcnt[i] <= '0; end
        else kcnt[i] <= kcnt[i] + 1'b1;
      end
    end
  end

  // ------------------------------------------------------------------ LEDs
  logic blink_slow, blink_fast, double_blink;
  assign blink_slow   = msec[9];                       // ~1 Hz
  assign blink_fast   = msec[7];                       // ~4 Hz
  assign double_blink = (msec[10:7] == 4'd0) || (msec[10:7] == 4'd2);

  logic g, y, r;
  // green: what the console is doing
  always_comb case (fe_state)
    3'd1:    g = blink_slow;      // game list
    3'd2:    g = 1'b1;            // playing
    3'd3:    g = double_blink;    // paused / in-game menu
    default: g = msec[8] & msec[10];  // booting: short blips
  endcase

  // yellow: busy (load/save) solid, plus a 150 ms flash when the game saves
  logic [7:0] save_flash;
  always_ff @(posedge clk) begin
    if (rst) save_flash <= '0;
    else if (save_pulse) save_flash <= 8'd150;
    else if (ms && save_flash != 0) save_flash <= save_flash - 1'b1;
  end
  assign y = fe_busy || (save_flash != 0);

  // red: HDMI init error or overheating solid, no game pad (once the front-end runs) slow blink
  logic overheat;
  assign overheat = temp_valid && temp_raw >= T_HOT;
  assign r = hdmi_err || overheat || (fe_state != 0 && !fe_pad && blink_slow && msec[11]);

  assign LED_CORE_N = ~{r, g, y};
  assign PL_LED1 = hdmi_err ? blink_fast : hdmi_up;
  assign PL_LED2 = keys_active;
endmodule
