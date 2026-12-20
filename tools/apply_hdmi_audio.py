"""Switch the video output from the DVI 2-pixel/clock encoder to rtl_hdmi/hdmi_out.sv
(HDMI 1.4 with 48 kHz audio, 1 pixel/clock at 74.25 MHz). Run once from the repo root."""
import os
import shutil

root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
top = os.path.join(root, "rtl", "top.sv")
s = open(top).read()

start = s.index("  // ------------------------------------------------------------------ video TX")
end = s.index("  // ------------------------------------------------------------------ loopback RX checker")
new = """  // ------------------------------------------------------------------ video TX (HDMI + audio)
  logic tx_rst;
  sync_bit #(4, 1) u_txrst (.clk(tx_clk), .d(!tx_done), .q(tx_rst));

  logic [19:0] hl [3];
  logic [31:0] txs1 [3], txs2 [3], tx_frames;
  logic        tx_tick, clk_pix, pix_locked;
  logic [31:0] gba_frames;
  hdmi_out u_hdmi (
    .tx_clk(tx_clk), .tx_rst(tx_rst), .dvi(gba_ctrl[25]), .test_pattern(gba_ctrl[24]),
    .lane(hl),
    .gclk(clk_gba), .grst(gba_rst), .pix_addr(gpix_addr), .pix_data(gpix_data), .pix_we(gpix_we),
    .gba_frames(gba_frames), .snd_l(snd_l), .snd_r(snd_r), .volume_shift(gba_ctrl[31:28]),
    .sum_s1(txs1), .sum_s2(txs2), .frame_cnt(tx_frames), .frame_tick(tx_tick),
    .clk_pix_out(clk_pix), .pix_locked(pix_locked)
  );
  // TMDS clock lane: 5 zeros then 5 ones per 10-bit period
  assign tx_data = {20'b1111100000_1111100000, hl[2], hl[1], hl[0]};

"""
s = s[:start] + new + s[end:]
open(top, "w", newline="\n").write(s)

# the HDMI sources join the build; the old 2ppc encoder/timing stay unused
for f in os.listdir(os.path.join(root, "rtl_hdmi")):
    if f.endswith(".sv"):
        shutil.copy(os.path.join(root, "rtl_hdmi", f), os.path.join(root, "rtl", f))
for f in ("tmds_tx_2ppc.sv", "video_timing_2ppc.sv"):
    p = os.path.join(root, "rtl", f)
    if os.path.exists(p):
        os.rename(p, p + ".unused")
print("applied")
