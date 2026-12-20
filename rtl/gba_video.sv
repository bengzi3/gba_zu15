// Triple-buffered GBA framebuffer (240x160, 18-bit) written in the GBA clock domain and
// scaled into a window of the 1280x720 stream. The window and the scale are set by the PS.
//
// For every output pixel the source position is p = (window coordinate * k + off), 16.16.
// Nearest neighbour takes pixel floor(p). With `smooth` set, the scaler does sharp bilinear
// (area) filtering: an output pixel that straddles a source-pixel boundary is blended by how
// much of it lies on each side, every other output pixel stays a pure source pixel. Integer
// scales therefore stay perfectly sharp.
//
// To read a 2x2 neighbourhood every clock, the frame is split into four banks by row and
// column parity: (x, x+1) and (y, y+1) always fall in different banks.
module gba_video (
  // GBA side
  input  logic        wclk,
  input  logic        wrst,
  input  logic [15:0] pix_addr,
  input  logic [7:0]  pix_x,
  input  logic [7:0]  pix_y,
  input  logic [17:0] pix_data,
  input  logic        pix_we,
  output logic [31:0] frames_done,
  // video side
  input  logic        vclk,
  input  logic        vrst,
  input  logic [10:0] x,
  input  logic [10:0] y,
  input  logic        frame_start,
  output logic [23:0] rgb0,   // latency 6
  output logic [23:0] rgb1,
  input  logic [23:0] border,
  // scaler setup (quasi-static, any clock domain)
  input  logic [10:0] win_x0, win_y0, win_w, win_h,
  input  logic [16:0] kx, ky,     // source pixels per output pixel, 16.16
  input  logic [23:0] offx, offy, // source offset, 16.16
  input  logic [15:0] ikx, iky,   // 2^24 / k (output pixels per source pixel, 8.8)
  input  logic        smooth
);
  localparam int FB = 38400;
  localparam int BQ = 9600;       // one buffer of one bank: 80 rows x 120 columns

  (* ram_style = "block" *) logic [17:0] mem0 [3*BQ];   // even row, even column
  (* ram_style = "block" *) logic [17:0] mem1 [3*BQ];   // even row, odd column
  (* ram_style = "block" *) logic [17:0] mem2 [3*BQ];   // odd row,  even column
  (* ram_style = "block" *) logic [17:0] mem3 [3*BQ];   // odd row,  odd column

  // ------------------------------------------------ writer
  logic [1:0]  wbuf, ready_buf;
  logic        ready_tgl;
  logic [1:0]  disp_s1, disp_s2, disp_s3;
  logic [1:0]  disp_v;   // reader's buffer (vclk)
  logic [14:0] wbase, waddr;

  always_ff @(posedge wclk) begin
    disp_s1 <= disp_v; disp_s2 <= disp_s1; disp_s3 <= disp_s2;
  end

  always_comb begin
    case (wbuf) 2'd0: wbase = 0; 2'd1: wbase = BQ; default: wbase = 2*BQ; endcase
    waddr = wbase + {pix_y[7:1], 7'd0} - {pix_y[7:1], 3'd0} + pix_x[7:1];   // (y/2)*120 + x/2
  end

  always_ff @(posedge wclk) begin
    if (pix_we) begin
      case ({pix_y[0], pix_x[0]})
        2'b00: mem0[waddr] <= pix_data;
        2'b01: mem1[waddr] <= pix_data;
        2'b10: mem2[waddr] <= pix_data;
        default: mem3[waddr] <= pix_data;
      endcase
    end
  end

  always_ff @(posedge wclk) begin
    if (wrst) begin
      wbuf <= 2'd1; ready_buf <= 2'd0; ready_tgl <= 1'b0; frames_done <= '0;
    end else if (pix_we && pix_addr == FB - 1) begin
      ready_buf   <= wbuf;
      ready_tgl   <= ~ready_tgl;
      frames_done <= frames_done + 1'b1;
      // next = the buffer that is neither just-finished nor being displayed
      if (disp_s3 == disp_s2) wbuf <= 2'd3 - wbuf - disp_s3;
      else                    wbuf <= 2'd3 - wbuf - disp_s2;
    end
  end

  // ------------------------------------------------ reader buffer switch
  logic [2:0] rt_s;
  logic       rt_seen;
  logic [1:0] rb_s1, rb_s2;
  always_ff @(posedge vclk) begin
    rt_s  <= {rt_s[1:0], ready_tgl};
    rb_s1 <= ready_buf; rb_s2 <= rb_s1;
    if (vrst) begin
      disp_v <= 2'd0; rt_seen <= 1'b0;
    end else if (frame_start && (rt_s[2] != rt_seen)) begin
      // ready_buf was stable long before ready_tgl toggled
      disp_v  <= rb_s2;
      rt_seen <= rt_s[2];
    end
  end

  // ------------------------------------------------ scaler setup into vclk (static registers)
  logic [10:0] x0_a, y0_a, w_a, h_a, x0_v, y0_v, x1_v, y1_v;
  logic [16:0] kx_a, ky_a, kx_v, ky_v;
  logic [23:0] ox_a, oy_a, ox_v, oy_v;
  logic [15:0] ikx_a, iky_a, ikx_v, iky_v;
  logic        sm_a, sm_v;
  always_ff @(posedge vclk) begin
    x0_a <= win_x0; y0_a <= win_y0; w_a <= win_w; h_a <= win_h;
    kx_a <= kx; ky_a <= ky; ox_a <= offx; oy_a <= offy; ikx_a <= ikx; iky_a <= iky; sm_a <= smooth;
    x0_v <= x0_a; y0_v <= y0_a; x1_v <= x0_a + w_a; y1_v <= y0_a + h_a;
    kx_v <= kx_a; ky_v <= ky_a; ox_v <= ox_a; oy_v <= oy_a; ikx_v <= ikx_a; iky_v <= iky_a; sm_v <= sm_a;
  end

  logic [14:0] rbase;
  always_comb case (disp_v) 2'd0: rbase = 0; 2'd1: rbase = BQ; default: rbase = 2*BQ; endcase

  // ------------------------------------------------ pipeline
  // 1: window-relative coordinates
  logic        in1;
  logic [10:0] rx, ry;
  always_ff @(posedge vclk) begin
    rx  <= x - x0_v;
    ry  <= y - y0_v;
    in1 <= (x >= x0_v) && (x < x1_v) && (y >= y0_v) && (y < y1_v);
  end

  // 2: source position (DSP)
  logic        in2;
  logic [28:0] px, py;
  always_ff @(posedge vclk) begin
    px  <= rx * kx_v + ox_v;
    py  <= ry * ky_v + oy_v;
    in2 <= in1;
  end

  // 3: integer / fraction, the 2x2 neighbourhood addresses, blend numerators
  logic [7:0]  sx, sy;
  logic        sx_last, sy_last;
  logic signed [18:0] tx, ty;
  always_comb begin
    sx_last = (px[28:24] != 0) || (px[23:16] >= 8'd239);
    sy_last = (py[28:24] != 0) || (py[23:16] >= 8'd159);
    sx = sx_last ? 8'd239 : px[23:16];
    sy = sy_last ? 8'd159 : py[23:16];
    // the part of this output pixel's footprint [p, p+k) that lies past the next boundary
    tx = $signed({3'b0, px[15:0]}) + $signed({2'b0, kx_v}) - 19'sd65536;
    ty = $signed({3'b0, py[15:0]}) + $signed({2'b0, ky_v}) - 19'sd65536;
  end

  logic        in3, sxp3, syp3;
  logic [14:0] a_ee, a_eo, a_oe, a_oo;   // row parity, column parity
  logic [16:0] nx3, ny3;
  logic [7:0]  ce, co, re, ro;
  always_comb begin
    // the even and the odd one of (sx, sx+1) and of (sy, sy+1)
    // (x+1 = 240 and y+1 = 160 do not exist; their weight is 0, read a valid neighbour instead)
    ce = sx[0] ? ((sx == 8'd239) ? 8'd238 : sx + 8'd1) : sx;   co = sx[0] ? sx : sx + 8'd1;
    re = sy[0] ? ((sy == 8'd159) ? 8'd158 : sy + 8'd1) : sy;   ro = sy[0] ? sy : sy + 8'd1;
  end
  function automatic logic [14:0] baddr(input logic [14:0] base, input logic [7:0] r, input logic [7:0] c);
    return base + {r[7:1], 7'd0} - {r[7:1], 3'd0} + c[7:1];
  endfunction
  always_ff @(posedge vclk) begin
    a_ee <= baddr(rbase, re, ce);
    a_eo <= baddr(rbase, re, co);
    a_oe <= baddr(rbase, ro, ce);
    a_oo <= baddr(rbase, ro, co);
    sxp3 <= sx[0];
    syp3 <= sy[0];
    // no blending at the last source column / row, or when smoothing is off; straddles under
    // 1/64 source pixel are rounding error of k (e.g. 1/5 is not exact in 16.16), not edges
    nx3  <= (!sm_v || sx_last || tx <= 19'sd1024) ? 17'd0 : tx[16:0];
    ny3  <= (!sm_v || sy_last || ty <= 19'sd1024) ? 17'd0 : ty[16:0];
    in3  <= in2;
  end

  // 4: read the four banks; weights (out of 256) = n * (2^24 / k) >> 16
  logic        in4, sxp4, syp4;
  logic [17:0] q_ee, q_eo, q_oe, q_oo;
  logic [32:0] wxp, wyp;
  always_ff @(posedge vclk) begin
    q_ee <= mem0[a_ee];
    q_eo <= mem1[a_eo];
    q_oe <= mem2[a_oe];
    q_oo <= mem3[a_oo];
    wxp  <= nx3 * ikx_v;
    wyp  <= ny3 * iky_v;
    sxp4 <= sxp3; syp4 <= syp3; in4 <= in3;
  end

  // 5: pick (x, x+1) x (y, y+1) out of the banks, blend horizontally
  logic [17:0] p00, p01, p10, p11;
  logic [8:0]  wx, wy;
  always_comb begin
    // row y comes from the even banks when y is even
    p00 = syp4 ? (sxp4 ? q_oo : q_oe) : (sxp4 ? q_eo : q_ee);   // (x,   y)
    p01 = syp4 ? (sxp4 ? q_oe : q_oo) : (sxp4 ? q_ee : q_eo);   // (x+1, y)
    p10 = syp4 ? (sxp4 ? q_eo : q_ee) : (sxp4 ? q_oo : q_oe);   // (x,   y+1)
    p11 = syp4 ? (sxp4 ? q_ee : q_eo) : (sxp4 ? q_oe : q_oo);   // (x+1, y+1)
    wx  = (wxp[32:16] >= 17'd256) ? 9'd256 : wxp[24:16];
    wy  = (wyp[32:16] >= 17'd256) ? 9'd256 : wyp[24:16];
  end
  logic        in5;
  logic [8:0]  wy5;
  logic [14:0] h0 [3], h1 [3];   // 6-bit channel * 256
  always_ff @(posedge vclk) begin
    for (int c = 0; c < 3; c++) begin
      h0[c] <= p00[c*6 +: 6] * (9'd256 - wx) + p01[c*6 +: 6] * wx;
      h1[c] <= p10[c*6 +: 6] * (9'd256 - wx) + p11[c*6 +: 6] * wx;
    end
    wy5 <= wy; in5 <= in4;
  end

  // 6: blend vertically
  logic        in6;
  logic [22:0] v [3];            // 6-bit channel * 65536
  always_ff @(posedge vclk) begin
    for (int c = 0; c < 3; c++) v[c] <= h0[c] * (9'd256 - wy5) + h1[c] * wy5;
    in6 <= in5;
  end

  // 6-bit channel with 16 fraction bits -> 8 bits (63.0 -> 255)
  logic [7:0] c8 [3];
  always_comb for (int c = 0; c < 3; c++) c8[c] = v[c][21:14] + {6'd0, v[c][21:20]};
  // channels in the 18-bit word are {r6, g6, b6}: index 2 = red
  assign rgb0 = in6 ? {c8[2], c8[1], c8[0]} : border;
  assign rgb1 = rgb0;
endmodule
