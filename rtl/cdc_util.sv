// Small CDC helpers.
module sync_bit #(parameter int N = 3, parameter bit INIT = 0) (
  input  logic clk,
  input  logic d,
  output logic q
);
  (* ASYNC_REG = "TRUE" *) logic [N-1:0] s = {N{INIT}};
  always_ff @(posedge clk) s <= {s[N-2:0], d};
  assign q = s[N-1];
endmodule

// Captures a quasi-static bus into the destination domain whenever the source
// toggles 'tgl' (bus must be stable for several destination cycles afterwards).
module sync_bus_tgl #(parameter int W = 32) (
  input  logic         clk,
  input  logic         tgl,
  input  logic [W-1:0] d,
  output logic [W-1:0] q,
  output logic         upd    // pulse when q updated
);
  logic t;
  logic [2:0] dly;
  sync_bit #(3) u_s (.clk(clk), .d(tgl), .q(t));
  logic t_d;
  always_ff @(posedge clk) begin
    t_d <= t;
    dly <= {dly[1:0], t != t_d};
    upd <= dly[2];
    if (dly[2]) q <= d;
  end
endmodule

// Measures the frequency of clk_m in Hz-per-window counts of the reference clock.
module freq_counter #(parameter int REF_HZ = 100_000_000, parameter int WINDOW = 10_000_000) (
  input  logic        clk_ref,
  input  logic        clk_m,
  output logic [31:0] count   // clk_m edges per WINDOW clk_ref cycles
);
  logic [23:0] cm = '0;
  logic [23:0] cm_gray = '0;
  always_ff @(posedge clk_m) begin
    cm <= cm + 1'b1;
    cm_gray <= (cm + 1'b1) ^ ((cm + 1'b1) >> 1);
  end
  (* ASYNC_REG = "TRUE" *) logic [23:0] g1, g2;
  logic [23:0] bin, last;
  logic [31:0] acc;
  logic [31:0] rc;
  always_ff @(posedge clk_ref) begin
    g1 <= cm_gray; g2 <= g1;
  end
  always_comb begin
    bin[23] = g2[23];
    for (int i = 22; i >= 0; i--) bin[i] = bin[i+1] ^ g2[i];
  end
  logic [23:0] dlt;
  assign dlt = bin - last;   // 24-bit wrap-safe delta
  always_ff @(posedge clk_ref) begin
    last <= bin;
    if (rc == WINDOW - 1) begin
      rc <= '0;
      count <= acc + dlt;
      acc <= '0;
    end else begin
      rc <= rc + 1'b1;
      acc <= acc + dlt;
    end
  end
  initial begin rc = 0; acc = 0; count = 0; last = 0; end
endmodule
