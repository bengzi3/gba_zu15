// Plays an init table on power-up (or on restart). Two tables of 256 entries: table_sel picks
// the 8T49N241 setting (0: 148.5 MHz for 720p, 1: 142 MHz for 1280x800); it is sampled at restart.
// Plays the table: FMC HDMI board GPIOs, the
// 8T49N241 clock generator and the SN65DP159 retimer over I2C, and releases the
// GT reset once the reference clock is programmed.
// Table entry (48 bit): [47:44] op, [43:37] dev, [36:35] nwr, [23:0] data
//   op 0: end            op 1: i2c write (retried on NACK)
//   op 2: delay data ms  op 3: gpio <= data[2:0] {rx_hpd, pll_rst_n, tx_en}
//   op 4: release GT reset
module hdmi_init_seq #(
  parameter int    CLK_HZ   = 100_000_000,
  parameter string INIT_HEX = "hdmi_init.mem",
  parameter int    DEPTH    = 512
) (
  input  logic        clk,
  input  logic        rst,
  input  logic        restart,
  input  logic        table_sel,
  // to I2C master (shared with software port; this module owns it while busy)
  output logic        i2c_start,
  output logic [6:0]  i2c_dev,
  output logic [1:0]  i2c_nwr,
  output logic [23:0] i2c_wdata,
  input  logic        i2c_done,
  input  logic        i2c_nack,
  output logic [2:0]  gpio,
  output logic        gt_reset,
  output logic        busy,
  output logic        error,
  output logic [7:0]  pc_out,
  output logic [15:0] nack_count
);
  (* rom_style = "distributed" *) logic [47:0] rom [DEPTH];
  initial $readmemh(INIT_HEX, rom);

  typedef enum logic [2:0] {IDLE, FETCH, EXEC, WAIT_I2C, RETRY_WAIT, DELAY, FIN} st_t;
  st_t st;
  logic [8:0]  pc;
  logic [47:0] e;
  logic [31:0] dly;
  logic [7:0]  retries;
  localparam int MS = CLK_HZ / 1000;

  assign pc_out = pc[7:0];
  assign busy = (st != IDLE) && (st != FIN);

  always_ff @(posedge clk) begin
    i2c_start <= 1'b0;
    if (rst || restart) begin
      st <= FETCH; pc <= {table_sel && !rst, 8'd0}; gpio <= 3'b000; gt_reset <= 1'b1; error <= 1'b0; nack_count <= '0;
    end else begin
      case (st)
        FETCH: begin e <= rom[pc]; st <= EXEC; end
        EXEC: begin
          case (e[47:44])
            4'd1: begin
              i2c_dev <= e[43:37]; i2c_nwr <= e[36:35]; i2c_wdata <= e[23:0];
              i2c_start <= 1'b1; retries <= '0; st <= WAIT_I2C;
            end
            4'd2: begin dly <= e[23:0] * MS; st <= DELAY; end
            4'd3: begin gpio <= e[2:0]; pc <= pc + 1'b1; st <= FETCH; end
            4'd4: begin gt_reset <= 1'b0; pc <= pc + 1'b1; st <= FETCH; end
            default: st <= FIN;
          endcase
        end
        WAIT_I2C: if (i2c_done) begin
          if (i2c_nack) begin
            nack_count <= nack_count + 1'b1;
            if (retries == 8'd200) begin error <= 1'b1; pc <= pc + 1'b1; st <= FETCH; end
            else begin retries <= retries + 1'b1; dly <= MS; st <= RETRY_WAIT; end
          end else begin
            pc <= pc + 1'b1; st <= FETCH;
          end
        end
        RETRY_WAIT: if (dly == 0) begin i2c_start <= 1'b1; st <= WAIT_I2C; end else dly <= dly - 1'b1;
        DELAY: if (dly == 0) begin pc <= pc + 1'b1; st <= FETCH; end else dly <= dly - 1'b1;
        FIN: ;
        default: st <= FIN;
      endcase
    end
  end
endmodule
