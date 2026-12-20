// Minimal AXI4-Lite slave -> simple register bus (one access at a time).
// Reads: rd_req pulse with rd_addr; the user returns rd_ack with rd_data (any latency).
// Writes: wr_req pulse with wr_addr/wr_data/wr_strb; completes immediately.
module axil_slave #(
  parameter int AW = 20
) (
  input  logic          clk,
  input  logic          rstn,
  input  logic [AW-1:0] s_awaddr,
  input  logic          s_awvalid,
  output logic          s_awready,
  input  logic [31:0]   s_wdata,
  input  logic [3:0]    s_wstrb,
  input  logic          s_wvalid,
  output logic          s_wready,
  output logic [1:0]    s_bresp,
  output logic          s_bvalid,
  input  logic          s_bready,
  input  logic [AW-1:0] s_araddr,
  input  logic          s_arvalid,
  output logic          s_arready,
  output logic [31:0]   s_rdata,
  output logic [1:0]    s_rresp,
  output logic          s_rvalid,
  input  logic          s_rready,
  // register bus
  output logic          wr_req,
  output logic [AW-1:0] wr_addr,
  output logic [31:0]   wr_data,
  output logic [3:0]    wr_strb,
  output logic          rd_req,
  output logic [AW-1:0] rd_addr,
  input  logic          rd_ack,
  input  logic [31:0]   rd_data
);
  assign s_bresp = 2'b00;
  assign s_rresp = 2'b00;

  logic aw_ok, w_ok;
  logic [AW-1:0] awa;
  logic [31:0] wd;
  logic [3:0] ws;

  always_ff @(posedge clk) begin
    wr_req <= 1'b0;
    if (!rstn) begin
      s_awready <= 1'b0; s_wready <= 1'b0; s_bvalid <= 1'b0; aw_ok <= 1'b0; w_ok <= 1'b0;
    end else begin
      s_awready <= !aw_ok && !s_bvalid && !s_awready;
      s_wready  <= !w_ok  && !s_bvalid && !s_wready;
      if (s_awvalid && s_awready) begin aw_ok <= 1'b1; awa <= s_awaddr; s_awready <= 1'b0; end
      if (s_wvalid && s_wready)   begin w_ok <= 1'b1; wd <= s_wdata; ws <= s_wstrb; s_wready <= 1'b0; end
      if (aw_ok && w_ok && !s_bvalid) begin
        wr_req <= 1'b1; wr_addr <= awa; wr_data <= wd; wr_strb <= ws;
        s_bvalid <= 1'b1; aw_ok <= 1'b0; w_ok <= 1'b0;
      end
      if (s_bvalid && s_bready) s_bvalid <= 1'b0;
    end
  end

  logic rbusy;
  always_ff @(posedge clk) begin
    rd_req <= 1'b0;
    if (!rstn) begin
      s_arready <= 1'b0; s_rvalid <= 1'b0; rbusy <= 1'b0;
    end else begin
      s_arready <= !rbusy && !s_arready;
      if (s_arvalid && s_arready) begin
        rbusy <= 1'b1; s_arready <= 1'b0; rd_req <= 1'b1; rd_addr <= s_araddr;
      end
      if (rd_ack) begin s_rvalid <= 1'b1; s_rdata <= rd_data; end
      if (s_rvalid && s_rready) begin s_rvalid <= 1'b0; rbusy <= 1'b0; end
    end
  end
endmodule
