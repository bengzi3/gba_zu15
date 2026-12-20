// Small transaction-level I2C master (100 kHz with default divider).
// One transaction: START, addr+W, up to 3 data bytes, [RESTART, addr+R, 1 byte read], STOP.
// nwr = 0 with rd = 1 performs a plain 1-byte read.
module i2c_master #(
  parameter int CLK_HZ = 100_000_000,
  parameter int I2C_HZ = 100_000
) (
  input  logic        clk,
  input  logic        rst,
  input  logic        start,
  input  logic [6:0]  dev,
  input  logic [1:0]  nwr,
  input  logic [23:0] wdata,     // byte0 = [7:0] is sent first
  input  logic        rd,
  output logic        busy,
  output logic        done,      // 1-cycle pulse
  output logic        nack,      // valid with done
  output logic [7:0]  rdata,
  // pins
  output logic        scl_drive_low,
  output logic        sda_drive_low,
  input  logic        scl_in,
  input  logic        sda_in
);
  localparam int QDIV = CLK_HZ / (I2C_HZ * 4);

  typedef enum logic [3:0] {S_IDLE, S_START, S_TX, S_TXACK, S_RX, S_RXACK, S_RESTART, S_STOP, S_DONE} st_t;
  st_t st;

  logic [$clog2(QDIV+1)-1:0] qcnt;
  logic [1:0] q;
  logic       tick;
  logic [2:0] bitn;
  logic [7:0] sh;
  logic [2:0] byte_idx;   // 0 = addr byte, 1..nwr = data, then read phase
  logic       read_phase;
  logic       scl_o, sda_o;  // 1 = released
  logic [2:0] scl_s, sda_s;
  logic [1:0] nwr_l;
  logic [23:0] wd_l;
  logic        rd_l;
  logic [6:0]  dev_l;
  logic [15:0] stretch;

  assign scl_drive_low = !scl_o;
  assign sda_drive_low = !sda_o;
  assign busy = (st != S_IDLE);

  always_ff @(posedge clk) begin
    scl_s <= {scl_s[1:0], scl_in};
    sda_s <= {sda_s[1:0], sda_in};
  end

  // quarter-bit tick; held while the slave stretches SCL in quarter 1->2
  always_ff @(posedge clk) begin
    if (rst || st == S_IDLE) begin
      qcnt <= '0; tick <= 1'b0;
    end else if (qcnt == QDIV - 1) begin
      qcnt <= '0; tick <= 1'b1;
    end else begin
      qcnt <= qcnt + 1'b1; tick <= 1'b0;
    end
  end

  function automatic logic [7:0] wbyte(input logic [23:0] w, input logic [2:0] i);
    case (i)
      3'd1: return w[7:0];
      3'd2: return w[15:8];
      default: return w[23:16];
    endcase
  endfunction

  always_ff @(posedge clk) begin
    done <= 1'b0;
    if (rst) begin
      st <= S_IDLE; scl_o <= 1'b1; sda_o <= 1'b1; nack <= 1'b0; q <= '0; stretch <= '0;
    end else begin
      case (st)
        S_IDLE: begin
          scl_o <= 1'b1; sda_o <= 1'b1;
          if (start) begin
            dev_l <= dev; nwr_l <= nwr; wd_l <= wdata; rd_l <= rd;
            nack <= 1'b0; q <= '0; read_phase <= (nwr == 0);
            byte_idx <= '0;
            st <= S_START;
          end
        end
        default: if (tick) begin
          q <= q + 1'b1;
          case (st)
            S_START: begin
              case (q)
                0: begin sda_o <= 1'b1; scl_o <= 1'b1; end
                1: sda_o <= 1'b0;
                2: scl_o <= 1'b0;
                3: begin sh <= {dev_l, read_phase}; bitn <= 3'd7; st <= S_TX; end
              endcase
            end
            S_RESTART: begin
              case (q)
                0: begin scl_o <= 1'b0; sda_o <= 1'b1; end
                1: scl_o <= 1'b1;
                2: sda_o <= 1'b0;
                3: begin scl_o <= 1'b0; sh <= {dev_l, 1'b1}; bitn <= 3'd7; st <= S_TX; end
              endcase
            end
            S_TX: begin
              case (q)
                0: begin scl_o <= 1'b0; sda_o <= sh[7]; end
                1: scl_o <= 1'b1;
                2: if (!scl_s[2] && stretch != '1) begin q <= q; stretch <= stretch + 1'b1; end
                   else stretch <= '0;
                3: begin
                  scl_o <= 1'b0;
                  sh <= {sh[6:0], 1'b0};
                  if (bitn == 0) st <= S_TXACK; else bitn <= bitn - 1'b1;
                end
              endcase
            end
            S_TXACK: begin
              case (q)
                0: begin scl_o <= 1'b0; sda_o <= 1'b1; end
                1: scl_o <= 1'b1;
                2: if (!scl_s[2] && stretch != '1) begin q <= q; stretch <= stretch + 1'b1; end
                   else begin stretch <= '0; if (sda_s[2]) nack <= 1'b1; end
                3: begin
                  scl_o <= 1'b0;
                  if (nack) st <= S_STOP;
                  else if (read_phase) begin bitn <= 3'd7; st <= S_RX; end
                  else if (byte_idx < nwr_l) begin
                    byte_idx <= byte_idx + 1'b1;
                    sh <= wbyte(wd_l, byte_idx + 1'b1);
                    bitn <= 3'd7;
                    st <= S_TX;
                  end else if (rd_l) begin
                    read_phase <= 1'b1;
                    st <= S_RESTART;
                  end else st <= S_STOP;
                end
              endcase
            end
            S_RX: begin
              case (q)
                0: begin scl_o <= 1'b0; sda_o <= 1'b1; end
                1: scl_o <= 1'b1;
                2: if (!scl_s[2] && stretch != '1) begin q <= q; stretch <= stretch + 1'b1; end
                   else begin stretch <= '0; sh <= {sh[6:0], sda_s[2]}; end
                3: begin
                  scl_o <= 1'b0;
                  if (bitn == 0) begin rdata <= sh; st <= S_RXACK; end
                  else bitn <= bitn - 1'b1;
                end
              endcase
            end
            S_RXACK: begin // master NACK
              case (q)
                0: begin scl_o <= 1'b0; sda_o <= 1'b1; end
                1: scl_o <= 1'b1;
                2: ;
                3: begin scl_o <= 1'b0; st <= S_STOP; end
              endcase
            end
            S_STOP: begin
              case (q)
                0: begin scl_o <= 1'b0; sda_o <= 1'b0; end
                1: scl_o <= 1'b1;
                2: sda_o <= 1'b1;
                3: st <= S_DONE;
              endcase
            end
            S_DONE: begin
              done <= 1'b1;
              st <= S_IDLE;
            end
            default: st <= S_IDLE;
          endcase
        end
      endcase
    end
  end
endmodule
