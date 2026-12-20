// Loopback receiver/checker for one 20-bit TMDS lane bundle (3 data lanes) on the
// GT RX user clock. Finds the 10-bit symbol alignment per lane from control-token
// statistics, decodes DVI data, computes per-frame sums identical to tmds_tx_2ppc
// and optionally captures a decimated window of one frame into BRAM.
module tmds_rx_check #(
  parameter int CAP_W = 240,
  parameter int CAP_H = 160
) (
  input  logic        clk,
  input  logic        rst,
  input  logic [19:0] lane [3],
  // results (clk domain; quasi-static, sample after frame_tick toggles)
  output logic [3:0]  align_ofs [3],
  output logic [16:0] align_hits [3],
  output logic        aligned,
  output logic [31:0] sum_s1 [3],
  output logic [31:0] sum_s2 [3],
  output logic [23:0] de_count [3],   // data symbols in last frame per lane
  output logic [11:0] line_count,     // lines (lane 0) in last frame
  output logic [31:0] frame_cnt,
  output logic        frame_tick,
  // capture control (asynchronous inputs, synchronised here)
  input  logic        cap_arm_tgl,    // toggle to arm capture of the next full frame
  input  logic [10:0] cap_x0,
  input  logic [10:0] cap_y0,
  input  logic [1:0]  cap_step_log2,  // 1..3 (step 2,4,8); 0 treated as 1
  output logic        cap_done_tgl,
  // capture memory read port (rd_clk domain)
  input  logic        rd_clk,
  input  logic [15:0] rd_addr,
  output logic [23:0] rd_data
);
  import tmds_pkg::*;

  // ---------------------------------------------------------------- alignment
  logic [19:0] prev [3];
  logic [39:0] win  [3];
  always_ff @(posedge clk) begin
    for (int l = 0; l < 3; l++) begin
      prev[l] <= lane[l];
      win[l]  <= {lane[l], prev[l]};
    end
  end

  localparam int WIN_BITS = 16;
  logic [WIN_BITS-1:0] wcnt;
  logic [16:0] hits [3][10];
  logic [16:0] best_hits [3];
  logic [3:0]  best_ofs [3];

  always_ff @(posedge clk) begin
    if (rst) begin
      wcnt <= '0;
      for (int l = 0; l < 3; l++) begin
        align_ofs[l]  <= '0;
        align_hits[l] <= '0;
        for (int k = 0; k < 10; k++) hits[l][k] <= '0;
      end
    end else begin
      wcnt <= wcnt + 1'b1;
      for (int l = 0; l < 3; l++) begin
        for (int k = 0; k < 10; k++) begin
          logic [9:0] sa, sb;
          logic [2:0] ka, kb;
          sa = win[l][k +: 10];
          sb = win[l][k + 10 +: 10];
          ka = ctrl_decode(sa);
          kb = ctrl_decode(sb);
          if (wcnt == '1) hits[l][k] <= '0;
          else hits[l][k] <= hits[l][k] + ka[2] + kb[2];
        end
      end
      if (wcnt == '1) begin
        for (int l = 0; l < 3; l++) begin
          logic [16:0] bh;
          logic [3:0]  bo;
          bh = hits[l][0];
          bo = 0;
          for (int k = 1; k < 10; k++)
            if (hits[l][k] > bh) begin bh = hits[l][k]; bo = k[3:0]; end
          align_ofs[l]  <= bo;
          align_hits[l] <= bh;
        end
      end
    end
  end

  assign aligned = (align_hits[0] > 17'd1000) && (align_hits[1] > 17'd1000) && (align_hits[2] > 17'd1000);

  // ---------------------------------------------------------------- decode
  logic [9:0]  s0 [3], s1 [3];
  logic [2:0]  k0 [3], k1 [3];   // {is_ctrl, c1, c0}
  logic [7:0]  dd0 [3], dd1 [3];
  always_ff @(posedge clk) begin
    for (int l = 0; l < 3; l++) begin
      logic [39:0] sh;
      sh = win[l] >> align_ofs[l];
      s0[l] <= sh[9:0];
      s1[l] <= sh[19:10];
    end
  end
  logic [9:0] r0 [3], r1 [3];
  always_ff @(posedge clk) begin
    for (int l = 0; l < 3; l++) begin
      r0[l]  <= s0[l];
      r1[l]  <= s1[l];
      k0[l]  <= ctrl_decode(s0[l]);
      k1[l]  <= ctrl_decode(s1[l]);
      dd0[l] <= data_decode(s0[l]);
      dd1[l] <= data_decode(s1[l]);
    end
  end

  // vsync from lane 0 control tokens (c1)
  logic vs_state, vs_prev, frame_pulse;
  always_ff @(posedge clk) begin
    if (rst) begin
      vs_state <= 1'b0; vs_prev <= 1'b0; frame_pulse <= 1'b0;
    end else begin
      if (k1[0][2])      vs_state <= k1[0][1];
      else if (k0[0][2]) vs_state <= k0[0][1];
      vs_prev     <= vs_state;
      frame_pulse <= vs_state && !vs_prev;
    end
  end

  // ---------------------------------------------------------------- sums + geometry
  logic [31:0] a1 [3], a2 [3];
  logic [23:0] dec [3];
  logic [11:0] lines;
  logic        last_d [3];
  logic [10:0] xcnt [3];
  logic [10:0] ycnt [3];

  // HDMI framing: a data island is announced by CTL2=1 (lane 2 c0) in its preamble;
  // video periods start with a 2-symbol guard band. Only video data symbols count.
  logic       di_flag;
  logic       in_per [3], per_di [3];
  logic [1:0] per_idx [3];
  localparam logic [9:0] VG_02 = 10'b1011001100;  // video guard, lanes 0 and 2
  localparam logic [9:0] VG_1  = 10'b0100110011;  // video guard, lane 1
  always_ff @(posedge clk) begin
    if (rst) di_flag <= 1'b0;
    else if (k1[2][2]) di_flag <= k1[2][0];
    else if (k0[2][2]) di_flag <= k0[2][0];
  end

  // capture control
  logic [2:0] arm_sync;
  logic       arm_pend, capturing;
  logic [4:0] step;
  always_comb step = (cap_step_log2 == 0) ? 5'd2 : (5'd1 << cap_step_log2);

  logic        we [3];
  logic [15:0] wa [3];
  logic [7:0]  wd [3];

  always_ff @(posedge clk) begin
    if (rst) begin
      frame_cnt <= '0; frame_tick <= 1'b0; lines <= '0;
      arm_sync <= '0; arm_pend <= 1'b0; capturing <= 1'b0; cap_done_tgl <= 1'b0;
      for (int l = 0; l < 3; l++) begin
        a1[l] <= '0; a2[l] <= '0; dec[l] <= '0; last_d[l] <= 1'b0; xcnt[l] <= '0; ycnt[l] <= '0;
        in_per[l] <= 1'b0; per_di[l] <= 1'b0; per_idx[l] <= '0;
        we[l] <= 1'b0;
      end
    end else begin
      arm_sync <= {arm_sync[1:0], cap_arm_tgl};
      if (arm_sync[2] != arm_sync[1]) arm_pend <= 1'b1;

      if (frame_pulse) begin
        for (int l = 0; l < 3; l++) begin
          sum_s1[l]   <= a1[l];
          sum_s2[l]   <= a2[l];
          de_count[l] <= dec[l];
          a1[l] <= '0; a2[l] <= '0; dec[l] <= '0;
          ycnt[l] <= '0;
        end
        line_count <= lines;
        lines <= '0;
        frame_cnt  <= frame_cnt + 1'b1;
        frame_tick <= ~frame_tick;
        if (capturing) begin
          capturing <= 1'b0;
          cap_done_tgl <= ~cap_done_tgl;
        end else if (arm_pend) begin
          capturing <= 1'b1;
          arm_pend <= 1'b0;
        end
      end

      for (int l = 0; l < 3; l++) begin
        logic d0, d1, endl;
        logic [10:0] p0, p1, rx, ry;
        begin : classify
          logic ip, pd;
          logic [1:0] ix;
          logic [9:0] g;
          g  = (l == 1) ? VG_1 : VG_02;
          ip = in_per[l]; pd = per_di[l]; ix = per_idx[l];
          // symbol 0
          if (k0[l][2]) begin ip = 1'b0; d0 = 1'b0; end
          else begin
            if (!ip) begin ip = 1'b1; pd = di_flag; ix = 2'd0; end
            if (pd) d0 = 1'b0;
            else if (ix < 2 && r0[l] == g) begin d0 = 1'b0; ix = ix + 1'b1; end
            else begin d0 = 1'b1; ix = 2'd2; end
          end
          // symbol 1
          if (k1[l][2]) begin ip = 1'b0; d1 = 1'b0; end
          else begin
            if (!ip) begin ip = 1'b1; pd = di_flag; ix = 2'd0; end
            if (pd) d1 = 1'b0;
            else if (ix < 2 && r1[l] == g) begin d1 = 1'b0; ix = ix + 1'b1; end
            else begin d1 = 1'b1; ix = 2'd2; end
          end
          in_per[l] <= ip; per_di[l] <= pd; per_idx[l] <= ix;
        end
        endl = (last_d[l] && !d0) || (d0 && !d1);
        last_d[l] <= d1;
        p0 = xcnt[l];
        p1 = xcnt[l] + d0;
        if (!frame_pulse) begin
          if (d0) begin
            a1[l] <= a1[l] + dd0[l] + (d1 ? dd1[l] : 8'd0);
            a2[l] <= a2[l] + (a1[l] + dd0[l]) + (d1 ? (a1[l] + dd0[l] + dd1[l]) : 32'd0);
          end else if (d1) begin
            a1[l] <= a1[l] + dd1[l];
            a2[l] <= a2[l] + (a1[l] + dd1[l]);
          end
          dec[l] <= dec[l] + d0 + d1;
          if (endl) begin
            xcnt[l] <= '0;
            ycnt[l] <= ycnt[l] + 1'b1;
            if (l == 0) lines <= lines + 1'b1;
          end else begin
            xcnt[l] <= xcnt[l] + d0 + d1;
          end
        end
        // capture write (at most one of the two symbols matches when step >= 2)
        we[l] <= 1'b0;
        ry = ycnt[l] - cap_y0;
        if (capturing && ycnt[l] >= cap_y0 && ((ry & (step - 1)) == 0) && ((ry >> cap_step_log2) < CAP_H)) begin
          rx = p0 - cap_x0;
          if (d0 && p0 >= cap_x0 && ((rx & (step - 1)) == 0) && ((rx >> cap_step_log2) < CAP_W)) begin
            we[l] <= 1'b1;
            wa[l] <= (ry >> cap_step_log2) * CAP_W + (rx >> cap_step_log2);
            wd[l] <= dd0[l];
          end
          rx = p1 - cap_x0;
          if (d1 && p1 >= cap_x0 && ((rx & (step - 1)) == 0) && ((rx >> cap_step_log2) < CAP_W)) begin
            we[l] <= 1'b1;
            wa[l] <= (ry >> cap_step_log2) * CAP_W + (rx >> cap_step_log2);
            wd[l] <= dd1[l];
          end
        end
      end
    end
  end

  // ---------------------------------------------------------------- capture RAMs
  for (genvar l = 0; l < 3; l++) begin : g_cap
    (* ram_style = "block" *) logic [7:0] mem [CAP_W*CAP_H];
    logic [7:0] q;
    always_ff @(posedge clk) if (we[l]) mem[wa[l]] <= wd[l];
    always_ff @(posedge rd_clk) q <= mem[rd_addr];
    assign rd_data[l*8 +: 8] = q;
  end

endmodule
