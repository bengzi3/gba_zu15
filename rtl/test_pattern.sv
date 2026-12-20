// 2-pixel-per-clock test pattern: colour bars on top, a gray ramp band, and a
// moving white box so a frozen image is obvious. Latency: 1 clock.
module test_pattern (
  input  logic        clk,
  input  logic [10:0] x,
  input  logic [10:0] y,
  input  logic [15:0] frame,
  output logic [23:0] rgb0,
  output logic [23:0] rgb1
);
  function automatic logic [23:0] px(input logic [10:0] xx, input logic [10:0] yy, input logic [15:0] f);
    logic [10:0] bx, by;
    bx = {f[7:0], 2'b00};          // box x moves 4 px / frame
    by = 11'd480;
    if (xx >= bx && xx < bx + 64 && yy >= by && yy < by + 64) return 24'hFFFFFF;
    if (yy < 360) begin
      case (xx[10:7])               // 160 px wide bars (8 bars over 1280)
        4'd0: return 24'hFFFFFF;
        4'd1: return 24'hFFFF00;
        4'd2: return 24'h00FFFF;
        4'd3: return 24'h00FF00;
        4'd4: return 24'hFF00FF;
        4'd5: return 24'hFF0000;
        4'd6: return 24'h0000FF;
        default: return 24'h000000;
      endcase
    end
    if (yy < 440) return {3{xx[10:3]}};          // gray ramp
    return {xx[7:0], yy[7:0], f[7:0]};           // gradient
  endfunction

  always_ff @(posedge clk) begin
    rgb0 <= px(x, y, frame);
    rgb1 <= px(x + 11'd1, y, frame);
  end
endmodule
