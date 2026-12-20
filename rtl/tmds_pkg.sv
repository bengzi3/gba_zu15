// TMDS (DVI 1.0 / HDMI 1.4) 8b/10b encode/decode helpers.
// Symbols are transmitted LSB first; bit 0 of the 10-bit word is sent first.
package tmds_pkg;

  localparam logic [9:0] CTRL_00 = 10'b1101010100; // c1c0 = 00
  localparam logic [9:0] CTRL_01 = 10'b0010101011; // c1c0 = 01
  localparam logic [9:0] CTRL_10 = 10'b0101010100; // c1c0 = 10
  localparam logic [9:0] CTRL_11 = 10'b1010101011; // c1c0 = 11

  function automatic logic [3:0] popcount8(input logic [7:0] v);
    logic [3:0] n;
    n = 0;
    for (int i = 0; i < 8; i++) n = n + v[i];
    return n;
  endfunction

  // Encode one symbol. disp is the running disparity (signed, in units of 1, range about +-16).
  // Returns {disp_out[5:0], symbol[9:0]}
  function automatic logic [15:0] encode(input logic [7:0] d, input logic c0, input logic c1,
                                         input logic de, input logic signed [5:0] disp);
    logic [8:0] qm;
    logic [9:0] q;
    logic [3:0] n1d, n1q, n0q;
    logic signed [5:0] dnew;
    logic signed [5:0] diff;
    if (!de) begin
      case ({c1, c0})
        2'b00: q = CTRL_00;
        2'b01: q = CTRL_01;
        2'b10: q = CTRL_10;
        default: q = CTRL_11;
      endcase
      return {6'sd0, q};
    end
    n1d = popcount8(d);
    qm[0] = d[0];
    if (n1d > 4 || (n1d == 4 && d[0] == 1'b0)) begin
      for (int i = 1; i < 8; i++) qm[i] = ~(qm[i-1] ^ d[i]);
      qm[8] = 1'b0;
    end else begin
      for (int i = 1; i < 8; i++) qm[i] = qm[i-1] ^ d[i];
      qm[8] = 1'b1;
    end
    n1q = popcount8(qm[7:0]);
    n0q = 4'd8 - n1q;
    diff = $signed({2'b00, n1q}) - $signed({2'b00, n0q});  // n1 - n0
    if (disp == 0 || n1q == n0q) begin
      q[9] = ~qm[8];
      q[8] = qm[8];
      q[7:0] = qm[8] ? qm[7:0] : ~qm[7:0];
      if (qm[8] == 1'b0) dnew = disp - diff;   // disp + (n0 - n1)
      else               dnew = disp + diff;   // disp + (n1 - n0)
    end else if ((disp > 0 && n1q > n0q) || (disp < 0 && n0q > n1q)) begin
      q[9] = 1'b1;
      q[8] = qm[8];
      q[7:0] = ~qm[7:0];
      dnew = disp + $signed({4'b0, qm[8], 1'b0}) - diff;
    end else begin
      q[9] = 1'b0;
      q[8] = qm[8];
      q[7:0] = qm[7:0];
      dnew = disp - $signed({4'b0, ~qm[8], 1'b0}) + diff;
    end
    return {dnew, q};
  endfunction

  // Is the symbol one of the four control tokens? returns {is_ctrl, c1, c0}
  function automatic logic [2:0] ctrl_decode(input logic [9:0] s);
    case (s)
      CTRL_00: return 3'b100;
      CTRL_01: return 3'b101;
      CTRL_10: return 3'b110;
      CTRL_11: return 3'b111;
      default: return 3'b000;
    endcase
  endfunction

  function automatic logic [7:0] data_decode(input logic [9:0] s);
    logic [7:0] t;
    logic [7:0] d;
    t = s[9] ? ~s[7:0] : s[7:0];
    d[0] = t[0];
    for (int i = 1; i < 8; i++) d[i] = s[8] ? (t[i] ^ t[i-1]) : ~(t[i] ^ t[i-1]);
    return d;
  endfunction

endpackage
