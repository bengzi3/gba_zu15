#!/usr/bin/env python3
"""Generate docs/architecture.html (bilingual zh/en, light/dark).

Every diagram is built from boxes and orthogonal arrows.  `check()` reports
arrows that pass through boxes, overlapping arrows, labels that collide with
boxes / arrows / other labels, and text that does not fit its box, for both
languages.  Run:  python docs/gen_architecture.py   (exits non-zero on errors)
"""
import html
import os
import sys

FS = {"sm": 11, "md": 13, "lg": 15}


def esc(s):
    return html.escape(s, quote=False)


def tw(s, fs):
    """Rough rendered width of s in px at font size fs (errs on the wide side)."""
    w = 0.0
    for ch in s:
        o = ord(ch)
        if o >= 0x2E80 or ch in "（）：，、。；":
            w += fs
        elif ch in "→←×÷≥≤°":
            w += fs * 0.75
        elif ch in "MW@%":
            w += fs * 0.85
        elif ch in "il.,:;|!'·/()[]":
            w += fs * 0.34
        elif ch == " ":
            w += fs * 0.3
        elif ch.isupper() or ch.isdigit() or ch in "_+=":
            w += fs * 0.64
        else:
            w += fs * 0.54
    return w


def pair(t):
    """t is a str (same in both languages) or (zh, en)."""
    if isinstance(t, tuple):
        return t
    return (t, t)


# ---------------------------------------------------------------- diagram
class D:
    def __init__(self, name, w, h, aria):
        self.name, self.w, self.h, self.aria = name, w, h, aria
        self.parts = []          # svg fragments in order
        self.boxes = []          # (id, x, y, w, h)
        self.arrows = []         # (id, [pts])
        self.labels = []         # (id, {lang: bbox})
        self.texts = []          # box text for fit checks: (boxid, lang, str, fs, avail)
        self.panels = []         # container boxes: text may sit inside them
        self.mid = "ah_" + name

    # -- primitives
    def zone(self, x, y, w, h, title, fill=True):
        cls = "zonefill" if fill else "zone"
        self.parts.append(f'<rect class="{cls}" x="{x}" y="{y}" width="{w}" height="{h}" rx="12"/>')
        self.text(x + 14, y + 26, title, "lg", "start", check=True, lid="zone:" + pair(title)[1])

    def box(self, bid, x, y, w, h, title, lines=(), kind="bx", tcls="md", r=8):
        self.parts.append(f'<rect class="{kind}" x="{x}" y="{y}" width="{w}" height="{h}" rx="{r}"/>')
        self.boxes.append((bid, x, y, w, h))
        ink = " accink" if kind == "acc" else ""
        sub = " accink" if kind == "acc" else " t2"
        tfs = FS[tcls]
        H = tfs + 16 * len(lines)
        top = y + (h - H) / 2
        tb = top + tfs * 0.82
        cx = x + w / 2
        self._t(cx, tb, title, tcls + ink, "middle")
        self._fit(bid, title, tfs, w)
        for i, ln in enumerate(lines):
            self._t(cx, tb + 16 * (i + 1), ln, "sm" + sub, "middle")
            self._fit(bid, ln, 11, w)

    def panel(self, pid, x, y, w, h, kind="bx2"):
        self.parts.append(f'<rect class="{kind}" x="{x}" y="{y}" width="{w}" height="{h}" rx="8"/>')
        self.panels.append((pid, (x, y, x + w, y + h)))

    def _fit(self, bid, t, fs, w):
        zh, en = pair(t)
        self.texts.append((bid, "zh", zh, fs, w - 10))
        self.texts.append((bid, "en", en, fs, w - 10))

    def _t(self, x, y, t, cls, anchor):
        zh, en = pair(t)
        a = f' text-anchor="{anchor}"' if anchor != "start" else ""
        y = round(y, 1)
        if zh == en:
            self.parts.append(f'<text class="{cls}" x="{x}" y="{y}"{a}>{esc(zh)}</text>')
        else:
            self.parts.append(f'<text class="{cls} zh" x="{x}" y="{y}"{a}>{esc(zh)}</text>')
            self.parts.append(f'<text class="{cls} en" x="{x}" y="{y}"{a}>{esc(en)}</text>')

    def text(self, x, y, t, cls="sm t2", anchor="start", check=True, lid=None):
        self._t(x, y, t, cls, anchor)
        if check:
            fs = FS[cls.split()[0]]
            bb = {}
            for lang, s in zip(("zh", "en"), pair(t)):
                wd = tw(s, fs)
                x0 = x if anchor == "start" else (x - wd / 2 if anchor == "middle" else x - wd)
                bb[lang] = (x0, y - fs * 0.82, x0 + wd, y + fs * 0.2)
            self.labels.append((lid or pair(t)[1], bb))

    def arrow(self, pts, kind="ln", label=None, at=None, anchor="start", lcls="sm t2", aid=None, head=True):
        for (x0, y0), (x1, y1) in zip(pts, pts[1:]):
            if x0 != x1 and y0 != y1:
                raise SystemExit(f"{self.name}: arrow segment not orthogonal {pts}")
        d = "M" + " L".join(f"{x} {y}" for x, y in pts)
        m = f' marker-end="url(#{self.mid})"' if head else ""
        self.parts.append(f'<path class="{kind}" d="{d}"{m}/>')
        self.arrows.append((aid or str(pts[0]), pts))
        if label:
            self.text(at[0], at[1], label, lcls, anchor, lid="lbl:" + pair(label)[1])

    def raw(self, s):
        self.parts.append(s)

    # -- output
    def svg(self):
        zh_aria, en_aria = pair(self.aria)
        head = (f'<svg viewBox="0 0 {self.w} {self.h}" role="img" aria-label="{esc(en_aria)}">'
                f'<title class="zh">{esc(zh_aria)}</title>'
                f'<defs><marker id="{self.mid}" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" '
                f'markerHeight="7" orient="auto-start-reverse"><path d="M0 0L10 5L0 10z" fill="currentColor"/>'
                f'</marker></defs>')
        return head + "\n".join(self.parts) + "</svg>"

    # -- checks
    def check(self):
        errs, warns = [], []

        def seg_hits_rect(p, q, r, pad=0.5):
            (x0, y0), (x1, y1) = p, q
            rx0, ry0, rx1, ry1 = r[0] + pad, r[1] + pad, r[2] - pad, r[3] - pad
            if x0 == x1:
                lo, hi = sorted((y0, y1))
                return rx0 < x0 < rx1 and lo < ry1 and hi > ry0
            lo, hi = sorted((x0, x1))
            return ry0 < y0 < ry1 and lo < rx1 and hi > rx0

        rects = [(b[0], (b[1], b[2], b[1] + b[3], b[2] + b[4])) for b in self.boxes]
        for pid, pr in self.panels:
            for bid, br in rects:
                if pr[0] < br[2] and br[0] < pr[2] and pr[1] < br[3] and br[1] < pr[3]:
                    errs.append(f"panel {pid} overlaps box {bid}")
        for i, (a, r) in enumerate(rects):
            for b, s in rects[i + 1:]:
                if r[0] < s[2] and s[0] < r[2] and r[1] < s[3] and s[1] < r[3]:
                    errs.append(f"boxes overlap: {a} / {b}")
        segs = []
        for aid, pts in self.arrows:
            for p, q in zip(pts, pts[1:]):
                segs.append((aid, p, q))
                for bid, r in rects + self.panels:
                    if seg_hits_rect(p, q, r):
                        errs.append(f"arrow {aid} passes through box {bid}")
        for i, (a, p, q) in enumerate(segs):
            for b, s, t in segs[i + 1:]:
                if a == b:
                    continue
                hv1, hv2 = p[1] == q[1], s[1] == t[1]
                if hv1 == hv2:  # parallel
                    if hv1 and abs(p[1] - s[1]) < 3:
                        lo1, hi1 = sorted((p[0], q[0])); lo2, hi2 = sorted((s[0], t[0]))
                        if lo1 < hi2 and lo2 < hi1:
                            errs.append(f"arrows overlap: {a} / {b}")
                    if not hv1 and abs(p[0] - s[0]) < 3:
                        lo1, hi1 = sorted((p[1], q[1])); lo2, hi2 = sorted((s[1], t[1]))
                        if lo1 < hi2 and lo2 < hi1:
                            errs.append(f"arrows overlap: {a} / {b}")
                else:
                    h, v = ((p, q), (s, t)) if hv1 else ((s, t), (p, q))
                    hx0, hx1 = sorted((h[0][0], h[1][0])); vy0, vy1 = sorted((v[0][1], v[1][1]))
                    if hx0 < v[0][0] < hx1 and vy0 < h[0][1] < vy1:
                        warns.append(f"arrows cross: {a} / {b}")
        for lid, bb in self.labels:
            for lang, r in bb.items():
                for bid, br in rects:
                    if r[0] < br[2] and br[0] < r[2] and r[1] < br[3] and br[1] < r[3]:
                        errs.append(f"label [{lang}] '{lid}' overlaps box {bid}")
                for pid, pr in self.panels:
                    inside = r[0] >= pr[0] + 6 and r[2] <= pr[2] - 6 and r[1] >= pr[1] + 2 and r[3] <= pr[3] - 2
                    touches = r[0] < pr[2] and pr[0] < r[2] and r[1] < pr[3] and pr[1] < r[3]
                    if touches and not inside:
                        errs.append(f"label [{lang}] '{lid}' sticks out of panel {pid}")
                for aid, p, q in segs:
                    if seg_hits_rect(p, q, r, pad=-1):
                        errs.append(f"label [{lang}] '{lid}' touches arrow {aid}")
                if r[0] < 0 or r[2] > self.w or r[1] < 0 or r[3] > self.h:
                    errs.append(f"label [{lang}] '{lid}' outside the view")
        for i, (a, ba) in enumerate(self.labels):
            for b, bb in self.labels[i + 1:]:
                for lang in ("zh", "en"):
                    r, s = ba[lang], bb[lang]
                    if r[0] < s[2] and s[0] < r[2] and r[1] < s[3] and s[1] < r[3]:
                        errs.append(f"labels overlap [{lang}]: '{a}' / '{b}'")
        for bid, lang, s, fs, avail in self.texts:
            if tw(s, fs) > avail:
                errs.append(f"text too wide [{lang}] in {bid}: '{s}' ({tw(s, fs):.0f} > {avail})")
        return errs, warns


# ---------------------------------------------------------------- diagrams
def hero():
    d = D("hero", 680, 470, ("系统总览", "System overview: PS Linux loads ROMs and handles the pad; the GBA runs in the PL and reads the ROM from DDR; video leaves through GTH transceivers to the HDMI card"))
    d.zone(10, 10, 236, 450, ("PS · Linux", "PS · Linux"))
    d.zone(290, 10, 240, 450, ("PL · 硬件", "PL · hardware"))
    d.zone(550, 10, 120, 450, ("板卡 / FMC", "Board / FMC"))
    d.box("sd", 24, 56, 104, 58, ("SD 卡", "SD card"), [("gba/ 文件夹", "gba/ folder")])
    d.box("usb", 138, 56, 104, 58, ("USB 手柄", "USB pad"), ["SN30 Pro"])
    d.box("gbactl", 24, 150, 218, 64, "gbactl", [("菜单 · 按键 · 存档", "menu · input · saves")], kind="acc")
    d.box("ddr", 24, 280, 218, 54, ("DDR4 ROM 窗口", "DDR4 ROM window"), ["0x6000_0000 · 32 MB"])
    d.text(133, 356, ("PL 经 HP0 直接读 ROM", "PL reads the ROM over HP0"), "sm hiink", "middle")
    d.box("ctrl", 304, 56, 212, 58, ("寄存器 · 菜单图层", "Registers · menu layer"), ["AXI-Lite 0xA000_0000"])
    d.box("core", 304, 150, 212, 84, ("GBA 核心", "GBA core"), ["ARM7TDMI · PPU · APU · DMA", "100.663 MHz"], kind="acc", tcls="lg")
    d.box("fb", 304, 262, 212, 56, ("帧存 → HDMI 编码", "Frame buffer → HDMI"), [("缩放 · 音频数据岛", "scaling · audio islands")])
    d.box("gth", 304, 346, 212, 46, "GTH × 4 · 742.5 Mb/s")
    d.box("idt", 562, 56, 100, 50, "8T49N241", ["148.5 MHz"])
    d.box("dp", 562, 342, 100, 54, "SN65DP159", [("重定时", "retimer")])
    d.box("out", 562, 414, 100, 40, "HDMI OUT", kind="acc")
    d.arrow([(76, 114), (76, 148)], aid="sd")
    d.arrow([(190, 114), (190, 148)], aid="usb")
    d.arrow([(80, 214), (80, 278)], aid="load", label=("写入 ROM", "load ROM"), at=(88, 250))
    d.arrow([(242, 170), (268, 170), (268, 85), (302, 85)], aid="hpm0", label="HPM0", at=(272, 78))
    d.arrow([(304, 215), (278, 215), (278, 307), (244, 307)], kind="lnhi", aid="hp0")
    d.arrow([(410, 114), (410, 148)], aid="c1")
    d.arrow([(410, 234), (410, 260)], aid="c2")
    d.arrow([(410, 318), (410, 344)], aid="c3")
    d.arrow([(562, 81), (540, 81), (540, 356), (518, 356)], aid="refclk", label=("参考时钟", "refclk"), at=(546, 220))
    d.arrow([(516, 380), (560, 380)], aid="tx")
    d.arrow([(612, 396), (612, 412)], aid="out")
    return d


def arch():
    d = D("arch", 1080, 730, ("详细架构", "Detailed architecture of PS, PL and board"))
    d.zone(10, 10, 250, 706, ("PS（Cortex-A53）", "PS (Cortex-A53)"), fill=False)
    d.zone(290, 10, 558, 706, ("PL（可编程逻辑）", "PL (programmable logic)"), fill=False)
    d.zone(878, 10, 192, 706, ("FMC 子板 / 底板", "FMC card / carrier"), fill=False)
    # PS
    d.box("linux", 24, 64, 222, 70, "Linux 6.6 + busybox", ["initramfs · devtmpfs · evdev", ("/dev/mem 映射 PL 与 ROM", "/dev/mem maps PL and ROM")])
    d.box("gbactl", 24, 150, 222, 90, "gbactl", [("游戏列表 / 游戏内菜单", "game list / in-game menu"), ("载入和写回 ROM、BIOS、存档", "loads ROM, BIOS, saves"), ("手柄 → 按键寄存器", "pad → key register")], kind="acc")
    d.box("usb", 24, 256, 106, 58, "USB DWC3", [("GL3523 → 手柄", "GL3523 → pad")])
    d.box("sdhci", 140, 256, 106, 58, "SDHCI", ["FAT · gba/"])
    d.box("ddr", 24, 330, 222, 70, "DDR4 4 GB", [("保留区 0x6000_0000 起 32 MB", "32 MB reserved @ 0x6000_0000"), ("= GBA 卡带 ROM", "= GBA cartridge ROM")])
    d.box("uart", 24, 416, 106, 50, "UART0", [("串口 COM8", "console COM8")])
    d.box("mio", 140, 416, 106, 50, "MIO GPIO", [("PS 四颗灯", "4 PS LEDs")])
    d.box("axi", 24, 482, 222, 76, ("AXI 端口", "AXI ports"), [("HPM0_FPD 32 位：控制", "HPM0_FPD 32-bit: control"), ("HP0_FPD 64 位：读 ROM", "HP0_FPD 64-bit: ROM reads")], kind="bx2")
    # PL column A
    d.box("axil", 304, 64, 180, 104, ("axil_slave + 寄存器", "axil_slave + registers"), [("0x00000 控制 / 状态", "0x00000 control / status"), ("0x40000 回环截图", "0x40000 loopback capture"), ("0x80000 存档窗口", "0x80000 save window"), ("0xC0000 菜单帧存", "0xC0000 menu framebuffer")])
    d.box("gba", 304, 196, 180, 150, "gba_system", ["MiSTer gba_top (VHDL)", ("ROM 读取器 → HP0", "ROM reader → HP0"), "WRAM 256 KB · URAM", ("存档 128 KB · BRAM", "saves 128 KB · BRAM"), "clk_gba 100.663 MHz"], kind="acc", tcls="lg")
    # PL column B
    d.box("video", 504, 196, 180, 64, "gba_video", [("三缓冲 · 4 个存储体", "triple buffer · 4 banks"), ("缩放 + 锐利双线性", "scaler + sharp bilinear")])
    d.box("menu", 504, 276, 180, 56, ("菜单图层", "Menu layer"), [("640×360×8 位 + 调色板", "640×360×8 + palette")])
    d.box("hdmi", 504, 352, 180, 66, "hdmi_core · 74.25 MHz", [("TMDS · 数据岛 · 音频包", "TMDS · data islands · audio")])
    d.box("fifo", 504, 436, 180, 52, ("2:1 变速箱 FIFO", "2:1 gearbox FIFO"), [("20 位 @ 37.125 MHz", "20 bit @ 37.125 MHz")])
    d.box("gth", 504, 508, 180, 88, "GTH × 4 · bank 228", [("TX：B · G · R · 时钟", "TX: B · G · R · clock"), ("RX：回环 B · G · R", "RX: loopback B · G · R")], kind="acc")
    # PL column C
    d.box("bio", 704, 64, 130, 64, "board_io", [("SYSMON · 风扇", "SYSMON · fan"), ("LED · 按键", "LEDs · keys")])
    d.box("init", 704, 420, 130, 56, "hdmi_init_seq", [("182 条 I2C 命令", "182 I2C commands")])
    d.box("rx", 704, 540, 130, 56, "tmds_rx_check", [("对齐 · 解码 · 校验", "align · decode · sum")])
    # board
    d.box("fan", 892, 64, 164, 64, ("风扇 G11 · LED", "Fan G11 · LEDs"), [("PL 按键 F16 / F15", "PL keys F16 / F15")])
    d.box("idt", 892, 420, 164, 56, "8T49N241", ["40 MHz → 148.5 MHz"])
    d.box("dp", 892, 592, 164, 56, "SN65DP159", [("重定时 → HDMI OUT", "retimer → HDMI OUT"), ("同一条 I2C 总线配置", "set up on the same I2C")])
    d.box("hin", 892, 660, 164, 48, "HDMI IN", [("回环线接入", "loopback cable")])
    # arrows
    d.arrow([(246, 180), (268, 180), (268, 110), (302, 110)], aid="hpm0", label="HPM0", at=(272, 103))
    d.arrow([(304, 300), (278, 300), (278, 365), (248, 365)], kind="lnhi", aid="hp0", label="HP0", at=(282, 340), lcls="sm hiink")
    d.arrow([(394, 168), (394, 194)], aid="a2g")
    d.arrow([(484, 90), (694, 90), (694, 304), (686, 304)], aid="menufb", label=("菜单帧存", "menu FB"), at=(594, 83), anchor="middle")
    d.arrow([(484, 228), (502, 228)], aid="pix")
    d.arrow([(594, 260), (594, 274)], aid="v1")
    d.arrow([(594, 332), (594, 350)], aid="v2")
    d.arrow([(594, 418), (594, 434)], aid="v3")
    d.arrow([(594, 488), (594, 506)], aid="v4")
    d.arrow([(834, 96), (890, 96)], aid="fan")
    d.arrow([(834, 448), (890, 448)], aid="i2c", label="I2C", at=(862, 441), anchor="middle")
    d.arrow([(974, 476), (974, 500), (694, 500), (694, 520), (686, 520)], aid="refclk", label=("参考时钟 148.5 MHz", "refclk 148.5 MHz"), at=(800, 494), anchor="middle")
    d.arrow([(684, 560), (702, 560)], aid="rxo")
    d.arrow([(620, 596), (620, 620), (890, 620)], aid="tx", label="TX", at=(626, 612))
    d.arrow([(892, 684), (560, 684), (560, 598)], aid="rxi", label="RX", at=(566, 676))
    return d


def clocks():
    d = D("clocks", 1000, 320, ("时钟域", "Clock domains"))
    d.box("c100", 20, 30, 190, 62, "clk100 · 100 MHz", ["PS pl_clk0 (IOPLL)"])
    d.box("c25", 20, 230, 190, 62, "clk25 · 25 MHz", [("GT 复位 / DRP", "GT reset / DRP")])
    d.box("cgba", 300, 30, 200, 62, "clk_gba · 100.663 MHz", ["MMCM ×75.875 ÷9 ÷8.375"], kind="acc")
    d.box("crx", 590, 30, 190, 62, "rx_clk · 37.125 MHz", [("GT 接收（回环）", "GT receive (loopback)")])
    d.box("cpix", 590, 130, 190, 62, "clk_pix · 74.25 MHz", ["MMCM ×32 ÷16"], kind="acc")
    d.box("cref", 300, 230, 200, 62, "refclk · 148.5 MHz", [("8T49N241，I2C 配置", "8T49N241, set up over I2C")])
    d.box("ctx", 590, 230, 190, 62, "tx_clk · 37.125 MHz", ["GTH TXOUTCLK"])
    d.panel("legend", 810, 20, 180, 284)
    d.arrow([(210, 61), (298, 61)], aid="m1", label="MMCM", at=(254, 54), anchor="middle")
    d.arrow([(500, 261), (588, 261)], aid="cpll", label="CPLL", at=(544, 254), anchor="middle")
    d.arrow([(685, 230), (685, 194)], aid="m2", label="MMCM", at=(691, 216))
    d.arrow([(500, 76), (545, 76), (545, 161), (588, 161)], kind="dash", aid="d1", label=("③ 帧存 ⑤ 音频", "③ frames ⑤ audio"), at=(539, 124), anchor="end")
    d.arrow([(115, 92), (115, 175), (588, 175)], kind="dash", aid="d2", label=("③ 菜单 ① 设置", "③ menu ① settings"), at=(330, 168), anchor="middle")
    d.text(900, 44, ("跨域方式", "CDC methods"), "md", "middle")
    rows = [
        (("① sync_bit：2–4 级", "① sync_bit: 2–4 FFs"), ("复位、单比特状态", "resets, status bits")),
        (("② 切换 + 稳定总线", "② toggle + stable bus"), ("每帧一次的校验和", "per-frame checksums")),
        (("③ 双时钟 BRAM", "③ dual-clock BRAM"), ("帧存、存档、菜单、截图", "frames, saves, menu")),
        (("④ 异步 FIFO", "④ async FIFO"), ("clk_pix → tx_clk 变速箱", "clk_pix → tx_clk gearbox")),
        (("⑤ 请求 / 应答切换", "⑤ req / ack toggle"), ("BIOS 写入、音频取样", "BIOS writes, audio")),
        (("⑥ 格雷码计数器", "⑥ Gray-code counter"), ("时钟频率测量", "clock frequency meters")),
    ]
    for i, (a, b) in enumerate(rows):
        y = 74 + 40 * i
        d.text(822, y, a, "sm", "start")
        d.text(822, y + 16, b, "sm t2", "start")
    return d


def memory():
    d = D("memory", 480, 380, ("GBA 存储通路", "GBA memory paths"))
    d.box("top", 150, 20, 180, 60, "gba_top", ["ARM7TDMI · IWRAM · VRAM"], kind="acc", tcls="lg")
    d.box("cache", 20, 130, 140, 56, ("ROM 缓存", "ROM cache"), [("1024 × 64 位", "1024 × 64 bit")])
    d.box("rd", 20, 226, 140, 56, ("AXI 读取器", "AXI reader"), [("单次 8 字节", "single 8-byte reads")])
    d.box("ddr", 20, 316, 140, 48, "PS DDR · ROM", kind="bx2")
    d.box("wram", 180, 130, 130, 56, "WRAM", ["URAM 256 KB"])
    d.box("save", 330, 130, 130, 56, ("存档", "Saves"), ["BRAM 128 KB"])
    d.box("ps", 330, 226, 130, 56, ("PS（gbactl）", "PS (gbactl)"), [("读写 .sav", "reads / writes .sav")], kind="bx2")
    d.arrow([(190, 80), (190, 105), (90, 105), (90, 128)], kind="lnhi", aid="sdr", label="sdram_read", at=(140, 98), anchor="middle", lcls="sm hiink")
    d.arrow([(245, 80), (245, 128)], aid="bus", label="bus_out", at=(251, 121))
    d.arrow([(300, 80), (300, 105), (395, 105), (395, 128)], aid="bus2")
    d.arrow([(90, 186), (90, 224)], kind="lnhi", aid="miss", label=("未命中", "miss"), at=(96, 210))
    d.arrow([(90, 282), (90, 314)], kind="lnhi", aid="hp0", label="HP0", at=(96, 302))
    d.arrow([(395, 186), (395, 224)], aid="portb", label=("B 口", "port B"), at=(401, 210))
    return d


def video():
    d = D("video", 1000, 240, ("视频管线", "Video pipeline"))
    d.text(75, 28, "clk_gba · 100.663 MHz", "sm t2", "middle")
    d.text(495, 28, "clk_pix · 74.25 MHz", "sm t2", "middle")
    d.text(915, 28, "tx_clk · 37.125 MHz", "sm t2", "middle")
    d.raw('<line class="gridl" x1="155" y1="16" x2="155" y2="122"/><line class="gridl" x1="665" y1="16" x2="665" y2="122"/>')
    d.box("ppu", 10, 40, 130, 70, "GBA PPU", [("18 位 RGB666", "18-bit RGB666"), ("每帧 240×160", "240×160 a frame")])
    d.box("tb", 170, 40, 140, 70, ("三缓冲帧存", "Triple buffer"), [("3 × 38400 × 18 位", "3 × 38400 × 18 bit"), ("写满一帧才交换", "swap on full frame")], kind="acc")
    d.box("sc", 340, 40, 140, 70, ("缩放 + 合成", "Scale + blend"), [("菜单图层 / 透明色", "menu layer, key colour"), ("前看 3 个像素", "3-pixel lookahead")])
    d.box("hc", 510, 40, 140, 70, "hdmi_core", ["8b/10b TMDS", ("数据岛 + 音频", "data islands + audio")], kind="acc")
    d.box("gb", 680, 40, 130, 70, ("变速箱", "Gearbox"), [("2 符号 → 20 位", "2 symbols → 20 bit"), ("异步 FIFO", "async FIFO")])
    d.box("g3", 840, 40, 150, 70, "GTH TX × 3", ["742.5 Mb/s", "B · G · R"], kind="acc")
    d.box("dp", 600, 150, 210, 56, "SN65DP159 → HDMI OUT", [("由 PL 经 I2C 配置", "configured by the PL over I2C")], kind="bx2")
    d.box("g4", 840, 150, 150, 56, ("GTH TX 第 4 路", "GTH TX lane 4"), [("1111100000 = 时钟", "1111100000 = clock")])
    for x0, x1 in ((140, 168), (310, 338), (480, 508), (650, 678), (810, 838)):
        d.arrow([(x0, 75), (x1, 75)], aid=f"h{x0}")
    d.arrow([(915, 110), (915, 130), (705, 130), (705, 148)], aid="tx3")
    d.arrow([(840, 178), (812, 178)], aid="tx4")
    return d


def loopback():
    d = D("loop", 1000, 170, ("回环自检", "Loopback self-check"))
    bx = [
        ("txs", 10, 150, ("发送端校验和", "TX checksums"), [("每通道 Fletcher", "Fletcher per channel")], "bx"),
        ("cab", 190, 150, ("HDMI 线缆", "HDMI cable"), ["OUT → IN"], "bx2"),
        ("rx", 370, 150, "HDMI IN → GT RX", [("CDR 恢复时钟", "CDR recovers clock")], "bx"),
        ("al", 550, 150, ("符号对齐 + 解码", "Align + decode"), [("跳过保护带、数据岛", "skip guards, islands")], "bx"),
        ("rxs", 730, 120, ("接收校验和", "RX checksums"), [("比对一致", "must match")], "acc"),
        ("cap", 870, 120, ("截图", "Capture"), [("240×160 抽样", "240×160 sampled")], "bx"),
    ]
    for bid, x, w, t, ln, k in bx:
        d.box(bid, x, 50, w, 62, t, ln, kind=k)
    for x0, x1 in ((160, 188), (340, 368), (520, 548), (700, 728), (850, 868)):
        d.arrow([(x0, 81), (x1, 81)], aid=f"l{x0}")
    d.arrow([(85, 112), (85, 146), (790, 146), (790, 114)], kind="dash", aid="cmp",
            label=("两边的值都经 AXI 寄存器交给软件比较", "both sums reach software through AXI registers"), at=(440, 139), anchor="middle")
    return d


def states():
    d = D("states", 600, 320, ("gbactl 状态机", "gbactl state machine"))
    d.box("list", 20, 40, 150, 70, ("游戏列表", "Game list"), [("菜单图层 · 核心关", "menu layer · core off")], tcls="lg", r=35)
    d.box("game", 300, 40, 150, 70, ("游戏中", "In game"), [("只显示 GBA", "GBA only")], kind="acc", tcls="lg", r=35)
    d.box("menu", 300, 220, 150, 70, ("暂停菜单", "Pause menu"), [("核心暂停 · 叠加", "core paused · overlay")], tcls="lg", r=35)
    d.arrow([(170, 66), (298, 66)], aid="start", label=("A：载入游戏", "A: load game"), at=(234, 58), anchor="middle", lcls="sm")
    d.arrow([(400, 110), (400, 218)], aid="home")
    d.text(408, 160, "HOME", "sm")
    d.text(408, 176, ("SELECT+START 1 秒", "SELECT+START 1 s"), "sm")
    d.arrow([(350, 220), (350, 112)], aid="back", label=("B / 继续", "B / resume"), at=(342, 168), anchor="end", lcls="sm")
    d.arrow([(300, 275), (185, 275), (185, 95), (172, 95)], aid="quit", label=("保存并回到列表", "save & back to list"), at=(192, 205), lcls="sm")
    d.box("set", 20, 220, 150, 70, ("设置面板", "Settings"), [("输出 · 画面 · 平滑 …", "output · picture · …")], tcls="lg", r=35)
    d.arrow([(50, 110), (50, 218)], aid="setopen")
    d.text(56, 160, "SELECT", "sm")
    d.text(56, 176, "HOME", "sm")
    d.arrow([(140, 220), (140, 112)], aid="setclose", label="B", at=(146, 170), lcls="sm")
    d.arrow([(450, 255), (530, 255), (530, 75), (452, 75)], kind="dash", aid="restart", label=("重新开始", "restart"), at=(536, 168), lcls="sm t2")
    return d


def boot():
    d = D("boot", 1000, 250, ("启动链", "Boot chain"))
    d.text(10, 26, ("SD 卡启动：全部来自 BOOT.BIN 和 gba/ 文件夹，约 10 秒", "SD boot: everything comes from BOOT.BIN and the gba/ folder, about 10 s"), "sm t2")
    row = [
        ("rom", 10, 110, "BootROM", [("拨码 = SD", "DIP = SD")], "bx2"),
        ("fsbl", 145, 130, ("PMU 固件 + FSBL", "PMU fw + FSBL"), [("psu_init · PM 配置", "psu_init · PM cfg")], "bx"),
        ("bit", 300, 120, ("比特流", "Bitstream"), [("PL 开始工作", "PL starts")], "acc"),
        ("ub", 445, 120, "ATF · U-Boot", ["DTB @ 0x100000"], "bx"),
        ("scr", 590, 140, "gba/boot.scr", ["Image.gz · initramfs"], "bx"),
        ("init", 755, 110, "Linux /init", [("挂载 SD、U 盘", "mounts SD, USB")], "bx"),
        ("app", 890, 100, "gbactl", [("游戏列表", "game list")], "acc"),
    ]
    for bid, x, w, t, ln, k in row:
        d.box(bid, x, 40, w, 60, t, ln, kind=k)
    for x0, x1 in ((120, 143), (275, 298), (420, 443), (565, 588), (730, 753), (865, 888)):
        d.arrow([(x0, 70), (x1, 70)], aid=f"b{x0}")
    d.panel("jtag", 10, 140, 980, 92)
    d.text(24, 164, ("JTAG 调试（tools/zu15.tcl linux）", "JTAG debug (tools/zu15.tcl linux)"), "md")
    d.text(24, 186, ("先把启动模式强制成 JTAG → 下载 PMU 固件、运行 FSBL → 下载比特流并解除 PS-PL 隔离", "Force JTAG boot mode → load PMU firmware, run FSBL → load the bitstream and release PS-PL isolation"), "sm t2")
    d.text(24, 204, ("→ 下载 DTB、Image.gz、initramfs、启动脚本、U-Boot、ATF → 运行。JTAG 模式下 U-Boot 不读卡上的 boot.scr。", "→ load DTB, Image.gz, initramfs, script, U-Boot, ATF → run. In JTAG mode U-Boot skips the card's boot.scr."), "sm t2")
    return d


def fan():
    d = D("fan", 470, 260, ("风扇回差", "Fan hysteresis"))
    d.raw('<line class="ln" x1="50" y1="200" x2="450" y2="200" marker-end="url(#ah_fan)"/>')
    d.raw('<line class="ln" x1="50" y1="200" x2="50" y2="20" marker-end="url(#ah_fan)"/>')
    d.text(448, 218, ("时间", "time"), "sm t2", "end")
    d.text(58, 26, ("温度", "temp"), "sm t2")
    d.raw('<line class="dash" x1="50" y1="70" x2="440" y2="70"/><line class="dash" x1="50" y1="110" x2="440" y2="110"/>')
    d.text(44, 74, "45°C", "sm", "end")
    d.text(44, 114, "40°C", "sm", "end")
    d.raw('<path class="lnhi" d="M50 150 C110 140 140 90 170 70 C200 60 230 80 260 112 C290 130 320 120 350 100 C380 82 400 74 430 70"/>')
    d.raw('<rect class="acc" x="170" y="226" width="90" height="14"/><rect class="acc" x="430" y="226" width="20" height="14"/>')
    d.text(160, 237, ("风扇", "fan"), "sm", "end")
    d.text(215, 237, ("开", "on"), "sm accink", "middle", check=False)
    d.text(345, 237, ("关（未到 45°C）", "off (below 45°C)"), "sm t2", "middle")
    return d


DIAGRAMS = {f.__name__: f() for f in (hero, arch, clocks, memory, video, loopback, states, boot, fan)}


# ---------------------------------------------------------------- page helpers
def T(zh, en):
    return f'<span class="zh">{zh}</span><span class="en">{en}</span>'


def P(zh, en, cls=""):
    c = f" {cls}" if cls else ""
    return f'<p class="zh{c}">{zh}</p><p class="en{c}">{en}</p>'


def H(tag, zh, en, attrs=""):
    return f'<{tag}{attrs}>{T(zh, en)}</{tag}>'


def fig(name, cap_zh, cap_en):
    return f'<figure>{DIAGRAMS[name].svg()}<figcaption>{T(cap_zh, cap_en)}</figcaption></figure>'


def table(head, rows, stack=True):
    cls = ' class="stack"' if stack else ""
    h = "".join(f"<th>{T(*c) if isinstance(c, tuple) else c}</th>" for c in head)
    body = "".join("<tr>" + "".join(f"<td>{T(*c) if isinstance(c, tuple) else c}</td>" for c in r) + "</tr>" for r in rows)
    return f'<table{cls}><thead><tr>{h}</tr></thead><tbody>{body}</tbody></table>'


def card(tz, te, bz, be):
    return f'<div class="card"><h3>{T(tz, te)}</h3><p>{T(bz, be)}</p></div>'


def lesson(az, ae, bz, be, fz, fe):
    return (f'<div class="lesson"><div><b>{T(az, ae)}</b>{T(bz, be)}</div>'
            f'<div class="fix">{T(fz, fe)}</div></div>')


# ---------------------------------------------------------------- page
CSS = """
:root{color-scheme:light dark;--page:#ffffff;--surface:#ffffff;--band:#f4f6f5;--ink:#141414;--ink2:#5c5c5c;--ink3:#8a8a8a;--grid:#e4e4e4;--border:rgba(11,11,11,.14);--track:#efefef;--mint:#b8f5d0;--mint-ink:#0b5a33;--hi:#1f8f55;--code:#f3f4f4;--box:#ffffff;--box2:#f2f5f3;--line:#3a3a3a}
@media (prefers-color-scheme: dark){:root:not([data-theme="light"]){--page:#0c0d0c;--surface:#151716;--band:#111312;--ink:#eeeeee;--ink2:#a3a3a3;--ink3:#7a7a7a;--grid:#2c2f2d;--border:rgba(255,255,255,.14);--track:#262826;--mint:#1d4a33;--mint-ink:#b8f5d0;--hi:#6fdc9d;--code:#1d201e;--box:#181a19;--box2:#1f2321;--line:#c8c8c8}}
:root[data-theme="dark"]{color-scheme:dark;--page:#0c0d0c;--surface:#151716;--band:#111312;--ink:#eeeeee;--ink2:#a3a3a3;--ink3:#7a7a7a;--grid:#2c2f2d;--border:rgba(255,255,255,.14);--track:#262826;--mint:#1d4a33;--mint-ink:#b8f5d0;--hi:#6fdc9d;--code:#1d201e;--box:#181a19;--box2:#1f2321;--line:#c8c8c8}
:root[data-theme="light"]{color-scheme:light}
@media print{html:root,html:root[data-theme="dark"],html:root:not([data-theme="light"]){color-scheme:light;--page:#ffffff;--surface:#ffffff;--band:#f4f6f5;--ink:#141414;--ink2:#5c5c5c;--ink3:#8a8a8a;--grid:#e4e4e4;--border:rgba(11,11,11,.14);--track:#efefef;--mint:#b8f5d0;--mint-ink:#0b5a33;--hi:#1f8f55;--code:#f3f4f4;--box:#ffffff;--box2:#f2f5f3;--line:#3a3a3a}}
:root:not([data-lang="en"]) .en{display:none!important}
:root[data-lang="en"] .zh{display:none!important}
*{box-sizing:border-box;min-width:0}
html{scroll-padding-top:64px}
body{margin:0;background:var(--page);color:var(--ink);font:16px/1.65 "Inter","Segoe UI","PingFang SC","Microsoft YaHei","Noto Sans CJK SC",system-ui,sans-serif;overflow-x:clip}
h1,h2,h3{font-family:"Space Grotesk","Segoe UI","PingFang SC","Microsoft YaHei",system-ui,sans-serif;line-height:1.12;margin:0}
h1{font-size:clamp(32px,5vw,50px);font-weight:700;letter-spacing:-.01em;text-wrap:balance}
h2{font-size:clamp(24px,3vw,32px);font-weight:700;margin-bottom:14px;text-wrap:balance}
h3{font-size:18px;font-weight:700;margin:22px 0 6px}
p{margin:0 0 12px;max-width:72ch}
a{color:var(--hi)}
code{font-family:"Cascadia Code",Consolas,"SFMono-Regular",monospace;font-size:.9em;background:var(--code);padding:1px 5px;border-radius:4px;overflow-wrap:anywhere}
pre{background:var(--code);padding:12px 14px;border-radius:8px;overflow-x:auto;font-size:13px;line-height:1.5}
ul{padding-left:1.2em}
.wrap{max-width:1240px;margin:0 auto;padding:0 20px}
section{padding:56px 0;border-top:1px solid var(--border)}
section.band{background:var(--band)}
.hero{position:relative;padding:64px 0 40px}
.hero .grid{display:grid;grid-template-columns:minmax(0,5fr) minmax(0,7fr);gap:36px;align-items:center}
.lede{font-size:18px;color:var(--ink2);margin-top:14px}
.field{background:var(--mint);color:var(--mint-ink);border-radius:14px;padding:22px 24px;margin-top:22px}
.field b{font-family:"Space Grotesk","Segoe UI",system-ui,sans-serif;font-size:44px;line-height:1;display:block}
.field span{font-size:14px}
.kpis{display:grid;grid-template-columns:repeat(4,minmax(0,1fr));gap:12px;margin-top:22px}
.kpi{border-top:2px solid var(--ink);padding-top:8px}
.kpi b{font-family:"Space Grotesk","Segoe UI",system-ui,sans-serif;font-size:26px;display:block}
.kpi span{font-size:13px;color:var(--ink2)}
.nav{position:sticky;top:0;z-index:5;background:var(--page);border-bottom:1px solid var(--border)}
.nav .scroll{display:flex;gap:18px;overflow-x:auto;padding:12px 20px;max-width:1240px;margin:0 auto;font-size:14px;white-space:nowrap}
.nav a{color:var(--ink2);text-decoration:none;flex:none}
.nav a:hover{color:var(--ink)}
@media(max-width:900px){.nav{position:static}}
figure{margin:18px 0 8px}
figure svg{width:100%;height:auto;display:block;color:var(--line)}
figcaption{font-size:14px;color:var(--ink2);margin-top:8px;max-width:80ch}
svg text{font-family:"Segoe UI","PingFang SC","Microsoft YaHei",system-ui,sans-serif;fill:var(--ink)}
svg .t2{fill:var(--ink2)}
svg .sm{font-size:11px}
svg .md{font-size:13px}
svg .lg{font-size:15px;font-weight:700}
svg .bx{fill:var(--box);stroke:var(--line);stroke-width:1.2}
svg .bx2{fill:var(--box2);stroke:var(--line);stroke-width:1.2}
svg .acc{fill:var(--mint);stroke:var(--line);stroke-width:1.2}
svg .zone{fill:none;stroke:var(--ink3);stroke-width:1;stroke-dasharray:5 4}
svg .zonefill{fill:var(--band);stroke:var(--border);stroke-width:1}
svg .ln{stroke:var(--line);stroke-width:1.4;fill:none;stroke-linejoin:round}
svg .lnhi{stroke:var(--hi);stroke-width:2.2;fill:none;stroke-linejoin:round}
svg .dash{stroke:var(--ink3);stroke-width:1.3;fill:none;stroke-dasharray:4 3}
svg .accink{fill:var(--mint-ink)}
svg .hiink{fill:var(--hi)}
svg .gridl{stroke:var(--grid);stroke-width:1.5;stroke-dasharray:2 3}
.cards{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:14px;margin-top:10px}
.card{background:var(--surface);border:1px solid var(--border);border-radius:10px;padding:14px 16px}
.card h3{margin:0 0 6px;font-size:16px}
.card p{font-size:15px;color:var(--ink2);margin:0}
.two{display:grid;grid-template-columns:minmax(0,1fr) minmax(0,1fr);gap:28px}
table{border-collapse:collapse;width:100%;font-size:14px;margin:10px 0}
th,td{text-align:left;padding:7px 10px;border-bottom:1px solid var(--grid);vertical-align:top}
th{color:var(--ink2);font-weight:600;border-bottom:1px solid var(--ink3)}
.xs{overflow-x:auto}
.bars{display:grid;gap:9px;margin-top:10px;max-width:720px}
.bar{display:grid;grid-template-columns:8em minmax(0,1fr) 4.5em;gap:10px;align-items:center;font-size:14px}
.bar .track{height:14px;background:var(--track);border-radius:7px;overflow:hidden}
.bar .fill{height:100%;background:var(--hi);border-radius:7px}
.bar .v{color:var(--ink2);text-align:right}
.lessons{display:grid;gap:12px;margin-top:10px}
.lesson{display:grid;grid-template-columns:minmax(0,1fr) minmax(0,1fr);gap:16px;border-bottom:1px solid var(--grid);padding-bottom:12px}
.lesson b{display:block;margin-bottom:2px}
.lesson .fix{color:var(--ink2);font-size:15px}
footer{padding:28px 0 48px;color:var(--ink2);font-size:14px;border-top:1px solid var(--border)}
@media(max-width:900px){.hero .grid,.two,.lesson{grid-template-columns:minmax(0,1fr)}.cards{grid-template-columns:repeat(2,minmax(0,1fr))}}
@media(max-width:600px){.cards,.kpis{grid-template-columns:minmax(0,1fr) minmax(0,1fr)}table{font-size:13px}.stack thead{display:none}.stack tr{display:grid;padding-block:10px}.stack td{display:flow-root;border:0;padding:3px 0;padding-inline-start:8em;text-align:start}.stack td::before{content:attr(data-lzh);float:inline-start;width:7.5em;margin-inline-start:-8em;white-space:normal;color:var(--ink2)}:root[data-lang="en"] .stack td::before{content:attr(data-len)}.stack td:empty{display:none}}
.switches{position:absolute;top:10px;right:12px;z-index:10;display:flex;gap:8px;flex-wrap:wrap;justify-content:flex-end}
.seg{display:flex;border:1px solid var(--border);border-radius:999px;overflow:hidden;background:var(--surface);font-size:12px;line-height:1.5}
.seg button{border:0;background:transparent;color:var(--ink2);padding:4px 10px;cursor:pointer;font:inherit;min-height:28px}
.seg button[aria-pressed="true"]{background:var(--track);color:var(--ink);font-weight:600}
.seg button:focus-visible{outline:2px solid var(--hi);outline-offset:-2px}
@media print{.switches,.nav{display:none}section{break-inside:avoid-page}}
"""

HEAD_JS = """(function(){var r=document.documentElement,l=null;try{var t=localStorage.getItem("page-theme");if(t==="light"||t==="dark")r.setAttribute("data-theme",t);l=localStorage.getItem("page-lang");}catch(e){}
if(l!=="zh"&&l!=="en")l="zh";r.setAttribute("data-lang",l);r.lang=l==="zh"?"zh-CN":"en";})();"""

TAIL_JS = """
(function(){
var root=document.documentElement;
var titles={zh:"ZU15EG 硬件 GBA 架构报告",en:"Hardware GBA on the ZU15EG: architecture report"};
function paint(){var th=root.getAttribute("data-theme");th=th==="light"||th==="dark"?th:"system";var lg=root.getAttribute("data-lang");
document.querySelectorAll("[data-theme-choice]").forEach(function(b){b.setAttribute("aria-pressed",b.getAttribute("data-theme-choice")===th?"true":"false");});
document.querySelectorAll("[data-lang-choice]").forEach(function(b){b.setAttribute("aria-pressed",b.getAttribute("data-lang-choice")===lg?"true":"false");});
document.title=titles[lg];}
document.querySelectorAll("[data-theme-choice]").forEach(function(b){b.addEventListener("click",function(){var c=b.getAttribute("data-theme-choice");
if(c==="system"){root.removeAttribute("data-theme");try{localStorage.removeItem("page-theme");}catch(e){}}else{root.setAttribute("data-theme",c);try{localStorage.setItem("page-theme",c);}catch(e){}}paint();});});
document.querySelectorAll("[data-lang-choice]").forEach(function(b){b.addEventListener("click",function(){var c=b.getAttribute("data-lang-choice");root.setAttribute("data-lang",c);root.lang=c==="zh"?"zh-CN":"en";try{localStorage.setItem("page-lang",c);}catch(e){}paint();});});
document.querySelectorAll("table.stack").forEach(function(t){var hs=t.rows[0].cells;for(var i=1;i<t.rows.length;i++){var cs=t.rows[i].cells;for(var j=0;j<cs.length;j++){var h=hs[j];if(!h)continue;
var z=h.querySelector(".zh"),e=h.querySelector(".en");cs[j].setAttribute("data-lzh",(z||h).textContent);cs[j].setAttribute("data-len",(e||h).textContent);}}});
var util=[["查找表","LUTs",28156,341280],["触发器","Flip-flops",23276,682560],["Block RAM","Block RAM",238.5,744],["URAM","URAM",16,112],["DSP","DSP",40,3528],["GTH 通道","GTH channels",4,24]];
document.getElementById("bars").innerHTML=util.map(function(u){var p=u[2]/u[3]*100;return '<div class="bar"><span><span class="zh">'+u[0]+'</span><span class="en">'+u[1]+'</span></span><div class="track"><div class="fill" style="width:'+Math.max(p,0.6).toFixed(2)+'%"></div></div><span class="v">'+p.toFixed(1)+'%</span></div>';}).join("");
paint();
})();
"""


def page():
    o = []
    a = o.append
    a('<!DOCTYPE html>\n<html lang="zh-CN">\n<head>\n<meta charset="utf-8">\n<meta name="viewport" content="width=device-width,initial-scale=1">')
    a('<title>ZU15EG 硬件 GBA 架构报告</title>')
    a('<meta name="claude:search" content="一份中英双语的工程架构报告，介绍在 Zynq UltraScale+ ZU15EG 开发板的 PL 里用硬件实现 Game Boy Advance 的整套系统。页面用多张框图讲解系统结构、时钟域、存储、HDMI 视频音频通路、回环自检、启动流程、菜单软件、风扇与指示灯，并列出功能、资源占用和设计要点。类似芯片或 FPGA 项目的设计说明书。">')
    a(f"<script>{HEAD_JS}</script>")
    a(f"<style>{CSS}</style>\n</head>\n<body>")
    a('<div class="switches">'
      '<div class="seg" role="group" aria-label="Language"><button type="button" data-lang-choice="zh">中文</button><button type="button" data-lang-choice="en">English</button></div>'
      '<div class="seg" role="group" aria-label="Theme">'
      f'<button type="button" data-theme-choice="system">{T("跟随系统", "System")}</button>'
      f'<button type="button" data-theme-choice="light">{T("浅色", "Light")}</button>'
      f'<button type="button" data-theme-choice="dark">{T("深色", "Dark")}</button></div></div>')

    # hero
    a('<header class="hero"><div class="wrap grid"><div>')
    a(H("h1", "在 ZU15EG 的 PL 里跑一台真正的 GBA", "A real GBA, built in the ZU15EG's programmable logic"))
    a(P("CPU、图形、声音、DMA、定时器全部是逻辑电路，不是软件模拟。PS 上的 Linux 只负责菜单、手柄、SD 卡和存档，画面和声音经 GTH 收发器从 FMC 子板的 HDMI 输出，1280×720 或 1280×800。",
        "CPU, graphics, sound, DMA and timers are all logic circuits, not software emulation. Linux on the PS only handles the menu, the gamepad, the SD card and saves. Picture and sound leave through GTH transceivers to the FMC card's HDMI output at 1280×720 or 1280×800.", "lede"))
    a('<div class="field"><b>8%</b>' + T("只用了 XCZU15EG 8% 的查找表：一整台 GBA、HDMI 发送与回环校验、菜单图层、温控风扇都放下了，还剩大量余量。",
                                         "of the XCZU15EG's LUTs. A whole GBA, the HDMI transmitter and loopback checker, the menu layer and fan control all fit, with plenty to spare.") + '</div>')
    a('<div class="kpis">')
    for v, zh, en in (("59.73", "GBA 帧率 fps（核心时钟 100.663 MHz）", "GBA frames per second (core at 100.663 MHz)"),
                      ("16:9 / 16:10", "HDMI 720p 或 1280×800，含 48 kHz 立体声", "HDMI 720p or 1280×800 with 48 kHz stereo"),
                      ("0", "回环逐帧校验和差异位数", "bits differing in loopback checksums"),
                      ("~10 s", "从 SD 卡上电到游戏列表", "from power-on to the game list")):
        a(f'<div class="kpi"><b>{v}</b><span>{T(zh, en)}</span></div>')
    a('</div></div>')
    a(fig("hero", "PS 只做“管家”，GBA 本身完全在 PL 里运行；ROM 放在 PS 的 DDR 里，由 PL 直接读取。",
          "The PS is only the housekeeper; the GBA runs entirely in the PL. The ROM sits in PS DDR and the PL reads it directly."))
    a('</div></header>')

    navs = [("features", "功能", "Features"), ("arch", "系统架构", "Architecture"), ("clocks", "时钟域", "Clocks"),
            ("memory", "GBA 与存储", "GBA & memory"), ("video", "HDMI 通路", "HDMI path"), ("loopback", "回环自检", "Loopback"),
            ("software", "PS 软件", "PS software"), ("boot", "启动流程", "Boot"), ("board", "风扇与指示灯", "Fan & LEDs"),
            ("lessons", "设计要点", "Lessons"), ("resources", "资源与时序", "Resources"), ("files", "目录与构建", "Files & build")]
    a('<nav class="nav"><div class="scroll">' + "".join(f'<a href="#{i}">{T(z, e)}</a>' for i, z, e in navs) + '</div></nav>')

    # features
    a('<section id="features"><div class="wrap">')
    a(H("h2", "功能一览", "Features"))
    a(P("上电后屏幕直接出现游戏列表，用手柄选游戏、玩、存档、退出，不需要电脑。",
        "Power on and the game list appears. Pick a game, play, save and quit with the gamepad; no PC needed."))
    a('<div class="cards">')
    a(card("硬件 GBA", "Hardware GBA", "MiSTer 的 GBA 核心（GPL-2.0）移植到 Vivado，按 6 × 16.777216 MHz 运行，速度和真机一致；支持 SRAM / Flash / EEPROM 存档和实时时钟。",
           "The MiSTer GBA core (GPL-2.0) ported to Vivado, running at 6 × 16.777216 MHz so speed matches real hardware. SRAM, Flash and EEPROM saves and the real-time clock work."))
    a(card("HDMI 720p / 1280×800 + 音频", "HDMI 720p / 1280×800 + audio", "输出 1280×720（16:9）或 1280×800（16:10）可随时切换；GBA 画面可选原比例 4×、等比全屏、拉伸、填充，可加锐利双线性平滑；HDMI 数据岛里带 48 kHz 16 位立体声。",
           "Output 1280×720 (16:9) or 1280×800 (16:10), switchable at run time; the GBA picture can be sharp 4×, fit, stretched or filled, with optional sharp bilinear smoothing; 48 kHz 16-bit stereo rides in HDMI data islands."))
    a(card("选游戏菜单", "Game list", "PS 端画在 PL 菜单图层上的游戏列表，中文文件名（GNU Unifont 16 点阵），记住上次玩的游戏。",
           "Drawn by the PS on a PL menu layer. Chinese file names work (GNU Unifont 16-pixel glyphs), and the last game played is remembered."))
    a(card("游戏内菜单与设置", "In-game menu and settings", "HOME 或长按 SELECT+START：暂停游戏，叠加菜单，可继续、重新开始、快进、调音量、保存并退出。输出分辨率、画面、平滑、交换 A/B、风扇、语言在暂停菜单和游戏列表的设置面板（SELECT 或 HOME）里都能改。",
           "HOME, or hold SELECT+START: the game pauses under an overlay with resume, restart, fast-forward, volume and save & quit. Output, picture, smoothing, A/B swap, fan and language can be changed there and in the game list's settings panel (SELECT or HOME)."))
    a(card("USB 手柄", "USB gamepad", "Linux evdev 读取，自动识别任天堂 / Xbox 布局，可一键交换 A/B；方向键、摇杆、肩键都支持，热插拔后重新扫描。Xbox 360 Windows 版无线接收器也能用。",
           "Read through Linux evdev, with Nintendo or Xbox face-button layout detected and a one-touch A/B swap. D-pad, stick and shoulders all work; hot-plug triggers a rescan. The Xbox 360 wireless receiver for Windows works too."))
    a(card("SD 卡游戏库", "SD card library", "ROM、同名 .sav、gba_bios.bin 放在 SD 卡 FAT 分区的 gba 文件夹；游戏写存档后 2 秒自动写回卡上。",
           "ROMs, matching .sav files and gba_bios.bin live in the gba folder of the card's FAT partition. Saves are written back 2 s after the game writes them."))
    a(card("独立启动", "Stand-alone boot", "BOOT.BIN（FSBL + PMU 固件 + 比特流 + ATF + U-Boot）放在 SD 卡，上电约 10 秒进菜单；原厂启动文件留有备份。",
           "BOOT.BIN (FSBL, PMU firmware, bitstream, ATF, U-Boot) sits on the SD card; about 10 s from power-on to the menu. The vendor's boot file is kept as a backup."))
    a(card("温控风扇与指示灯", "Fan control and LEDs", "PL 读片上温度，≥45°C 开、≤40°C 关；核心板三色灯、底板两颗 PL 灯和四颗 PS 灯都表示系统状态。",
           "The PL reads the die temperature: fan on at ≥45°C, off at ≤40°C. The three core-board LEDs, two PL LEDs and four PS LEDs all show system state."))
    a(card("可验证的 HDMI", "Verifiable HDMI", "HDMI 输出接回板上的 HDMI 输入时，PL 会解码收到的画面，逐帧和发送端比对校验和，还能截图读出。",
           "With HDMI OUT cabled back to HDMI IN, the PL decodes what it receives, compares per-frame checksums with the transmitter and can capture screenshots."))
    a('</div></div></section>')

    # architecture
    a('<section id="arch" class="band"><div class="wrap">')
    a(H("h2", "系统架构：PS 管事，PL 干活", "Architecture: the PS manages, the PL does the work"))
    a(P("ZynqMP 被切成两半。<b>PL</b> 里是所有对时序敏感的东西：GBA 核心、帧存、HDMI 编码、收发器、I2C 初始化、温控。<b>PS</b> 上跑 Linux，只做 PL 不擅长或者没必要用硬件做的事：USB 主机协议栈、FAT 文件系统、菜单文字渲染、存档文件读写。两边通过两条 AXI 通道相连。",
        "The ZynqMP is split in two. The <b>PL</b> holds everything timing-critical: the GBA core, frame buffers, HDMI encoding, transceivers, I2C bring-up and fan control. The <b>PS</b> runs Linux and does only what hardware is bad at or doesn't need to do: the USB host stack, the FAT file system, menu text rendering and save files. Two AXI ports join them."))
    a(fig("arch", "绿色块是核心数据通路。PS 只经 HPM0 写寄存器、菜单帧存和存档窗口；GBA 运行时唯一的大流量是它自己经 HP0 读 ROM。",
          "Green blocks are the main data path. The PS only writes registers, the menu framebuffer and the save window over HPM0; while a game runs, the only heavy traffic is the GBA reading its ROM over HP0."))
    a(H("h3", "为什么 ROM 放在 PS 的 DDR 里", "Why the ROM lives in PS DDR"))
    a(P("GBA 卡带最大 32 MB，片上 BRAM 和 URAM 合起来约 7 MB，放不下。板上也有 PL 侧 DDR4，但那需要 MIG 控制器和额外时钟。PS 的 DDR 已经由 FSBL 初始化好，Linux 只要在设备树里保留一段 <code>no-map</code> 内存，<code>gbactl</code> 用 <code>/dev/mem</code> 把 ROM 写进去，PL 再经 S_AXI_HP0 读取。GBA 访问卡带本来就有等待周期，加上核心自带的 1024 项 ROM 缓存，DDR 的延迟被完全吸收。",
        "A GBA cartridge can be 32 MB; on-chip BRAM and URAM together hold about 7 MB. The board has PL-side DDR4 too, but that needs a MIG controller and more clocks. PS DDR is already set up by the FSBL: Linux reserves a <code>no-map</code> region in the device tree, <code>gbactl</code> writes the ROM there through <code>/dev/mem</code>, and the PL reads it over S_AXI_HP0. Cartridge accesses have wait states anyway, and with the core's 1024-entry ROM cache the DDR latency disappears."))
    a('</div></section>')

    # clocks
    a('<section id="clocks"><div class="wrap">')
    a(H("h2", "时钟域：六个时钟，每条跨越都有固定的同步方式", "Clock domains: six clocks, a fixed method for every crossing"))
    a(P("系统里有 6 个彼此异步或成有理数关系的时钟。所有跨时钟域的信号都走下面几种固定结构之一，约束里把这些时钟组设为异步。",
        "There are six clocks, asynchronous or rationally related. Every signal that crosses between them uses one of a few fixed structures, and the constraints declare the clock groups asynchronous."))
    a(fig("clocks", "GBA 时钟必须是 16.777216 MHz 的 6 倍，游戏速度和音调才准：MMCM 的分数分频算到 100.66335 MHz，误差 0.5 ppm。像素时钟由 GT 时钟倍频得到，所以 HDMI 编码和收发器严格同频，变速箱 FIFO 的水位不会漂移。",
          "The GBA clock has to be 6 × 16.777216 MHz for correct game speed and pitch: the MMCM's fractional dividers reach 100.66335 MHz, 0.5 ppm off. The pixel clock is multiplied from the GT clock, so HDMI encoding and the transceivers are frequency-locked and the gearbox FIFO level never drifts."))
    a('</div></section>')

    # memory
    a('<section id="memory" class="band"><div class="wrap">')
    a(H("h2", "GBA 核心与它的存储", "The GBA core and its memories"))
    a('<div class="two"><div>')
    a(P("核心来自 MiSTer 的 <code>gba_top.vhd</code>，对外暴露几类存储接口，每类在这块板子上用不同的方式实现：",
        "The core is MiSTer's <code>gba_top.vhd</code>. It exposes a few memory interfaces, and each is implemented differently on this board:"))
    a(table([("接口", "Interface"), ("内容", "Holds"), ("实现", "Implementation")], [
        ["sdram_read", ("卡带 ROM，最大 32 MB", "Cartridge ROM, up to 32 MB"), ("单次 64 位 AXI 读，经 S_AXI_HP0 读 PS DDR；同一个 64 位里的另一个字一并返回", "Single 64-bit AXI reads of PS DDR over S_AXI_HP0; the other word of the 64 bits comes back too")],
        ["bus_out", ("256 KB 外部 WRAM", "256 KB external WRAM"), ("64K × 32 位 URAM", "64K × 32-bit URAM")],
        ["bus_out", ("SRAM / Flash / EEPROM 存档", "SRAM / Flash / EEPROM saves"), ("32K × 32 位真双口 BRAM，A 口按字节给 GBA，B 口给 PS 读写 .sav", "32K × 32-bit true dual-port BRAM: port A byte-wide for the GBA, port B for the PS to read and write .sav")],
        ["pixel_out", ("240×160 画面", "240×160 picture"), ("三缓冲帧存（下节）", "Triple-buffered frame store (next section)")],
        ["bios_wr", ("16 KB BIOS", "16 KB BIOS"), ("默认开源 BIOS；有 gba_bios.bin 时由 PS 逐字写入", "Open-source BIOS by default; the PS writes gba_bios.bin in when present")],
    ]))
    a(P("核心按真机节拍运行：它内部记账“现在应该是第几个 16.78 MHz 周期”，跑得快就等，访问 ROM 等慢了就追。所以 DDR 的偶发延迟不会改变游戏速度，只要平均跟得上，而 100 MHz 是 GBA 的 6 倍，余量很大。",
        "The core keeps real-hardware pace: it tracks which 16.78 MHz cycle it should be on, waits when ahead and catches up after a slow ROM fetch. Occasional DDR latency therefore never changes game speed, as long as the average keeps up, and 100 MHz is 6× the GBA clock."))
    a('</div>')
    a(fig("memory", "ROM 通路（绿色）是唯一跨出 PL 的流量；WRAM 和存档都在片上，几乎零等待。",
          "The ROM path (green) is the only traffic that leaves the PL; WRAM and saves are on chip with almost no wait."))
    a('</div></div></section>')

    # video
    a('<section id="video"><div class="wrap">')
    a(H("h2", "HDMI 通路：从 18 位像素到 742.5 Mb/s 的差分线", "HDMI path: from 18-bit pixels to 742.5 Mb/s pairs"))
    a(P("FH1159 子板没有 HDMI 发送芯片，FPGA 必须自己产生 TMDS 码流：用 GTH 收发器以原始 20 位模式直接发送，再经 SN65DP159 重定时到接口。",
        "The FH1159 card has no HDMI transmitter chip, so the FPGA generates the TMDS stream itself: GTH transceivers send it in raw 20-bit mode, and an SN65DP159 retimes it to the connector."))
    a(fig("video", "三段时钟：GBA 域写帧存，像素域读帧存并编码，收发器域发送。每个 GT 时钟周期送出 2 个 TMDS 符号，所以 37.125 MHz × 20 位 = 742.5 Mb/s，正好是 720p 的 74.25 MHz × 10。",
          "Three clock regions: the GBA domain writes frames, the pixel domain reads and encodes, the transceiver domain sends. Each GT clock carries 2 TMDS symbols, so 37.125 MHz × 20 bit = 742.5 Mb/s, exactly 720p's 74.25 MHz × 10."))
    a('<div class="two"><div>')
    a(H("h3", "三缓冲：吸收 59.73 Hz 和 60 Hz 的差", "Triple buffering: absorbing 59.73 Hz vs 60 Hz"))
    a(P("GBA 一秒 59.73 帧，HDMI 一秒 60 帧，两者永远对不齐。写端写完一整帧才把它标为“就绪”，然后去写既不是刚写完、也不是正在显示的那一块；读端只在自己的帧起点切换到最新就绪的一块。读写永远不碰同一块，没有撕裂，代价是大约每 3.7 秒重复显示一帧。",
        "The GBA makes 59.73 frames a second and HDMI shows 60, so they never line up. The writer marks a buffer ready only after a full frame, then moves to the buffer that is neither just written nor on screen; the reader switches to the newest ready buffer only at its own frame start. Reader and writer never share a buffer, so there is no tearing; the cost is one repeated frame about every 3.7 s."))
    a(H("h3", "可配置的缩放器", "A configurable scaler"))
    a(P("缩放器对每个输出像素算 <code>源坐标 = (窗口内坐标 × k + 偏移) >> 16</code>，最近邻取样。窗口位置、大小、k 和偏移都是 PS 写的寄存器，所以四种画面模式只是四组数字：原比例 4×（960×640，像素最清晰）、等比全屏（1080×720，4.5 倍）、拉伸（1280×720）、填充（宽度撑满，上下各裁掉约 12 行）。打开“平滑”时用锐利双线性（按面积混合）：只有跨在两个源像素交界上的那个输出像素按覆盖比例混合，其余像素保持原色，所以整数倍时依然完全锐利，非整数倍时不再忽粗忽细。为了每拍读出相邻的 2×2 个源像素，帧存按行、列奇偶拆成 4 个存储体。整条读出流水线 6 拍，读端用 <code>(cx+6, cy)</code> 的前看坐标去取，数据到达时正好对上。",
        "For every output pixel the scaler computes <code>source = (window coordinate × k + offset) >> 16</code>, nearest neighbour. Window position and size, k and offset are registers written by the PS, so the four picture modes are just four sets of numbers: sharp 4× (960×640), fit (1080×720, 4.5×), stretch (1280×720) and fill (full width, about 12 lines cut top and bottom). With smoothing on it does sharp bilinear (area) filtering: only an output pixel that straddles a source-pixel boundary is blended by coverage, every other pixel keeps its source colour, so integer scales stay crisp and fractional ones lose their uneven pixel widths. To read a 2×2 neighbourhood every clock the frame store is split into four banks by row and column parity. The read pipeline is 6 cycles deep, so the reader fetches the look-ahead coordinate <code>(cx+6, cy)</code> and the data arrives exactly on time."))
    a('</div><div>')
    a(H("h3", "参考时钟和重定时器由 PL 自己配置", "The PL sets up the clock chip and retimer itself"))
    a(P("8T49N241 上电没有可用输出，必须用 I2C 写入 168 个寄存器。我把 Xilinx HDMI 示例设计里的 <code>idt_8t49n24x.c</code> 在电脑上对着一个寄存器模型跑一遍，记录下它算出的写序列，生成 PL 里的命令 ROM。上电后 <code>hdmi_init_seq</code> 自己执行：复位时钟芯片 → 写 168 条 → 等锁定 → 放开 GT 复位 → 拉高 DP159 的 OE → 写 DP159 的寄存器。整个过程不需要 CPU。",
        "The 8T49N241 has no usable output at power-on until 168 registers are written over I2C. The <code>idt_8t49n24x.c</code> driver from Xilinx's HDMI example design was run on a PC against a register model, its write sequence recorded, and turned into a command ROM in the PL. At power-on <code>hdmi_init_seq</code> runs it alone: reset the clock chip → 168 writes → wait for lock → release GT reset → raise the DP159's OE → write the DP159's registers. No CPU involved."))
    a(H("h3", "两种输出模式", "Two output modes"))
    a(P("16:10 的显示器收到 720p 会在上下加黑边，所以还有一个 1280×800（CVT 减消隐，71 MHz）模式。切换时 PS 只写一个寄存器：初始化序列器换用第二张表，把 8T49N241 改成 142 MHz，GT 的倍频比不变（710 / 142 = 742.5 / 148.5 = 5），线速率和像素时钟就一起变了；HDMI 时序、音频节拍、AVI InfoFrame（VIC 0）和缩放参数跟着切换。",
        "A 16:10 monitor letterboxes 720p, so there is also a 1280×800 mode (CVT reduced blanking, 71 MHz). Switching is one register write: the init sequencer plays its second table, moving the 8T49N241 to 142 MHz; the GT multiplier stays the same (710 / 142 = 742.5 / 148.5 = 5), so line rate and pixel clock follow, and the HDMI timing, audio tick, AVI InfoFrame (VIC 0) and scaler settings switch with it."))
    a(H("h3", "音频", "Audio"))
    a(P("48 kHz 节拍由像素时钟精确分出（每 12375 个时钟 8 次），每拍向 GBA 时钟域“要”一个样本。HDMI 数据岛、音频采样包、时钟恢复包和 InfoFrame 来自 hdl-util/hdmi（MIT / Apache-2.0），改成了每像素一个时钟的 74.25 MHz 版本。",
        "The 48 kHz tick is derived exactly from the pixel clock (8 ticks per 12375 clocks), and each tick requests one sample from the GBA domain. Data islands, audio sample packets, clock regeneration packets and InfoFrames come from hdl-util/hdmi (MIT / Apache-2.0), adapted to one clock per pixel at 74.25 MHz."))
    a('</div></div></div></section>')

    # loopback
    a('<section id="loopback" class="band"><div class="wrap">')
    a(H("h2", "回环自检：用板子自己的 HDMI 输入看输出", "Loopback self-check: the board watches its own output"))
    a(P("开发时手边没有显示器也能确认输出正确：把 HDMI OUT 用线接回 HDMI IN，同一组 GTH 的接收端把信号收回来。PL 里的检查器先在 10 种比特偏移里找控制符号出现最多的那一个来对齐，再解 TMDS 码，识别 HDMI 的保护带和数据岛，只统计视频数据。每帧算两个累加和，和发送端算的比对。",
        "With no monitor at hand the output can still be proven correct: cable HDMI OUT back to HDMI IN and the same GTH quad receives it. The checker aligns by picking whichever of the 10 bit offsets shows the most control symbols, decodes TMDS, recognises guard bands and data islands, and sums only video data. Two running sums per frame are compared with the transmitter's."))
    a(fig("loopback", "结果：测试图、游戏画面、带音频数据岛的 HDMI 模式下，三个颜色通道的校验和都逐位一致。报告开发过程中的截图都来自这个截图功能。",
          "Result: test pattern, game picture and HDMI mode with audio islands all give bit-identical checksums on all three channels. Every screenshot taken during development came from this capture path."))
    a('</div></section>')

    # software
    a('<section id="software"><div class="wrap">')
    a(H("h2", "PS 软件：一个约 1000 行的 C 程序", "PS software: one C program of about 1000 lines"))
    a('<div class="two"><div>')
    a(P("<code>gbactl</code> 是静态链接的单个程序，开机由 initramfs 的 <code>/init</code> 启动。它把 PL 的 1 MB 寄存器窗口和 32 MB ROM 窗口都用 <code>/dev/mem</code>（O_SYNC）映射进来。",
        "<code>gbactl</code> is a single statically linked program started by the initramfs <code>/init</code>. It maps the PL's 1 MB register window and the 32 MB ROM window with <code>/dev/mem</code> (O_SYNC)."))
    a('<ul class="zh"><li><b>菜单</b>：在内存里画 640×360 的 8 位画布，用 GNU Unifont 渲染中文，只把变化了的 32 位字写进 PL 菜单帧存。游戏内菜单把底色设成调色板 0 号，PL 把 0 号当透明，于是暂停的游戏画面透出来。</li>'
      '<li><b>载入游戏</b>：读 ROM 文件，按 64 位对齐写进保留内存（设备内存映射不能用 memcpy 的非对齐访问），扫描 <code>FLASH1M_V</code> / <code>SRAM_V</code> / <code>EEPROM_V</code> 判断存档类型和大小，按游戏代码套用 MiSTer 的兼容性表，再写 BIOS、存档、RTC 时间，最后放开核心。</li>'
      '<li><b>手柄</b>：遍历 <code>/dev/input/event*</code>，按厂商和名字判断按键布局；方向键的 HAT 和左摇杆都映射成方向。</li>'
      '<li><b>存档</b>：核心每次写存档存储器会在寄存器里置位；最后一次写入 2 秒后，读出存档窗口，写到临时文件、fsync、再改名，断电也不会留下半个文件。</li></ul>')
    a('<ul class="en"><li><b>Menu</b>: draws a 640×360 8-bit canvas in memory, renders Chinese with GNU Unifont, and writes only changed 32-bit words to the PL menu framebuffer. The in-game menu uses palette index 0 as background, which the PL treats as transparent, so the paused game shows through.</li>'
      '<li><b>Loading a game</b>: reads the ROM and writes it 64-bit aligned into reserved memory (Device mappings forbid memcpy\'s unaligned accesses), scans for <code>FLASH1M_V</code> / <code>SRAM_V</code> / <code>EEPROM_V</code> to find the save type and size, applies MiSTer\'s compatibility table by game code, writes BIOS, save and RTC time, and finally releases the core.</li>'
      '<li><b>Gamepad</b>: walks <code>/dev/input/event*</code> and picks the face-button layout by vendor and name; the D-pad hat and left stick both map to directions.</li>'
      '<li><b>Saves</b>: the core sets a flag whenever it writes save memory; 2 s after the last write the save window is read, written to a temporary file, fsync\'d and renamed, so a power cut never leaves half a file.</li></ul>')
    a('</div>')
    a(fig("states", "游戏列表、设置面板、游戏中、暂停菜单四个状态。核心板的绿色指示灯跟着显示：慢闪是列表，常亮是游戏中，双闪是暂停。",
          "Four states: game list, settings panel, in game, pause menu. The green core-board LED follows them: slow blink in the list, solid in game, double blink when paused."))
    a('</div></div></section>')

    # boot
    a('<section id="boot" class="band"><div class="wrap">')
    a(H("h2", "启动流程：同一套文件，两种启动方式", "Boot: one set of files, two ways to start"))
    a(fig("boot", "内核、U-Boot、ATF、busybox 都是在 WSL 里不用 root 自己编的（xilinx-v2024.2），FSBL 和 PMU 固件用 Vitis 2024.2 的 Python API 从 XSA 生成，BOOT.BIN 用 bootgen 打包。",
          "Kernel, U-Boot, ATF and busybox are built in WSL without root (xilinx-v2024.2); FSBL and PMU firmware come from the XSA through the Vitis 2024.2 Python API, and bootgen packs BOOT.BIN."))
    a(P("设备树是手写的最小版本：只开 UART0、SD 卡、USB（只用 USB2）、以太网和 RTC；禁用板载 eMMC（里面是原厂系统，不碰）；给 ROM 保留 32 MB <code>no-map</code> 内存；USB3320 PHY 的复位在 MIO44，交给 dwc3-xilinx 驱动翻转。",
        "The device tree is a hand-written minimum: UART0, SD, USB (USB2 only), Ethernet and RTC. The on-board eMMC is disabled because it holds the vendor's system. 32 MB is reserved <code>no-map</code> for the ROM, and the USB3320 PHY reset on MIO44 is handed to the dwc3-xilinx driver."))
    a('</div></section>')

    # board
    a('<section id="board"><div class="wrap">')
    a(H("h2", "风扇与指示灯：不依赖 Linux 的板级管家", "Fan and LEDs: board housekeeping without Linux"))
    a('<div class="two"><div>')
    a(P("风扇只能整开整关（手册说 PWM 可能损坏风扇）。<code>board_io.sv</code> 在 PL 里直接读 SYSMON 片上温度，每 100 ms 一次并做 1/8 平滑，用和原厂固件一样的回差规则。放在 PL 里的好处是：Linux 卡死或还没启动时，风扇照样按温度工作。",
        "The fan is strictly on or off (the manual warns PWM can damage it). <code>board_io.sv</code> reads the SYSMON die temperature every 100 ms with 1/8 smoothing and applies the same hysteresis as the vendor firmware. Living in the PL means the fan keeps working even if Linux hangs or has not booted yet."))
    a('<ul class="zh"><li>≥ 45°C 开，≤ 40°C 且已开满 20 秒才关</li><li>≥ 75°C 任何模式都强制开，红灯常亮</li><li>上电还没读到温度前先开着</li><li>游戏内菜单可切换 自动 / 常开 / 关</li></ul>')
    a('<ul class="en"><li>On at ≥ 45°C; off at ≤ 40°C once it has run 20 s</li><li>Forced on at ≥ 75°C in any mode, red LED solid</li><li>On from power-up until the first reading</li><li>Auto / always on / off from the in-game menu</li></ul>')
    a('</div>')
    a(fig("fan", "两条阈值之间温度来回小幅波动时，风扇状态保持不变，不会频繁启停。",
          "Small swings between the two thresholds leave the fan as it is, so it doesn't cycle on and off."))
    a('</div><div class="xs">')
    a(table([("灯", "LED"), ("位置", "Where"), ("驱动", "Driven by"), ("含义", "Meaning")], [
        [("绿", "Green"), ("核心板 AN14", "Core board AN14"), "PL", ("慢闪：游戏列表；常亮：游戏中；双闪：暂停；短闪：启动中", "slow blink: game list; solid: in game; double blink: paused; short blink: starting")],
        [("黄", "Yellow"), ("核心板 AP14", "Core board AP14"), "PL", ("常亮：正在载入 ROM 或写存档；闪一下：游戏刚存了档", "solid: loading a ROM or writing a save; one flash: the game just saved")],
        [("红", "Red"), ("核心板 AP12", "Core board AP12"), "PL", ("常亮：HDMI 初始化失败或过热；慢闪：没检测到手柄", "solid: HDMI bring-up failed or overheating; slow blink: no gamepad")],
        ["PL_LED1", ("底板 D16", "Carrier D16"), "PL", ("常亮：HDMI 输出在工作；快闪：初始化失败", "solid: HDMI output running; fast blink: bring-up failed")],
        ["PL_LED2", ("底板 C16", "Carrier C16"), "PL", ("手柄有键按下时亮", "lit while any pad button is held")],
        ["PS_LED1 / 2", "MIO35 / MIO26", "Linux", ("SD 卡读写 / CPU 忙", "SD activity / CPU busy")],
        ["PS_LED3 / 4", "MIO31 / MIO41", "Linux", ("内核崩溃（红）/ 心跳", "kernel panic (red) / heartbeat")],
    ]))
    a('</div>')
    a(P("底板两颗 PL 按键：F16 打开游戏内菜单（等同 HOME），F15 切换快进。",
        "The two carrier PL keys: F16 opens the in-game menu (same as HOME), F15 toggles fast-forward."))
    a('</div></section>')

    # lessons
    a('<section id="lessons" class="band"><div class="wrap">')
    a(H("h2", "设计要点：真正决定成败的十件事", "Lessons: ten things that decided success"))
    a(P("大部分时间花在了下面这些地方。左边是现象，右边是原因和做法。",
        "Most of the effort went here. Left: what happened. Right: why, and what fixed it."))
    a('<div class="lessons">')
    L = [
        ("MiSTer 核心综合出 40 万个触发器，耗时 60 分钟", "The MiSTer core synthesised into 400k flip-flops in 60 minutes",
         "远超器件容量。", "Far beyond the device.",
         "原核心的通用双口 RAM 在一个进程里写两个端口，Quartus 能推断、Vivado 不能，几块大 RAM 被拆成寄存器。改成“每口一个进程 + 共享变量”和 XPM 实例后，综合 4 分钟，查找表只用 8%。",
         "The core's generic dual-port RAMs write both ports from one process. Quartus infers RAM from that, Vivado doesn't, so the large RAMs became registers. Rewritten as one process per port with a shared variable, plus XPM instances: 4-minute synthesis and 8% of LUTs."),
        ("HDMI 要从收发器直接发", "HDMI had to come straight from transceivers", "子板没有发送芯片。", "The card has no transmitter chip.",
         "GTH 原始 20 位模式，742.5 Mb/s；第 4 路发 1111100000 当 TMDS 时钟。像素时钟由 GT 时钟倍频，保证严格同频。",
         "GTH raw 20-bit mode at 742.5 Mb/s; lane 4 sends 1111100000 as the TMDS clock. The pixel clock is multiplied from the GT clock so the two are frequency-locked."),
        ("时钟芯片上电没有输出", "The clock chip has no output at power-on", "没有参考时钟，GT 起不来。", "No reference clock, no GT.",
         "离线运行厂商驱动、记录 I2C 序列，做成 PL 里的命令 ROM，上电自动配置，遇到 NACK 会重试。",
         "Run the vendor driver offline, record its I2C sequence, and play it from a PL command ROM at power-on, retrying on NACK."),
        ("GT 偶尔一路 CPLL 锁不上", "One GT CPLL occasionally failed to lock", "画面出不来，手动复位就好。", "No picture until a manual reset.",
         "PL 看门狗：放开复位 200 ms 内发送端没就绪就再复位一次，次数记在寄存器里。",
         "A PL watchdog: if TX isn't ready 200 ms after reset release, reset again and count it in a register."),
        ("没有显示器也要验证输出", "Proving the output without a monitor", "不能只靠“看起来对”。", "Looking right isn't proof.",
         "HDMI 回环 + 接收端解码 + 逐帧校验和比对 + 截图，输出是否逐位正确有了客观判据。",
         "HDMI loopback, receive-side decoding, per-frame checksum comparison and capture give an objective bit-exact test."),
        ("JTAG 启动 Linux 时 U-Boot 卡在串口初始化", "U-Boot hung initialising the UART when booted over JTAG", "", "",
         "PMU 固件没有收到功耗管理配置对象，拒绝了串口的电源请求。必须先跑 FSBL；FSBL 没装比特流时，还要手动解除 PS-PL 隔离并释放 PL 复位，否则访问 PL 会把总线挂死。",
         "The PMU firmware had no power-management configuration object and refused the UART's power request. The FSBL must run first; when it hasn't loaded the bitstream, PS-PL isolation and PL reset must be released by hand or any PL access hangs the bus."),
        ("USB 手柄识别不到", "The USB gamepad never enumerated", "根集线器下面是空的。", "Nothing below the root hub.",
         "USB3320 的复位脚在 MIO44，没人去放开。设备树里给 dwc3 加 <code>reset-gpios</code>。",
         "The USB3320's reset is on MIO44 and nobody released it. Adding <code>reset-gpios</code> to the dwc3 node fixed it."),
        ("把 ROM 写进保留内存时进程崩溃", "Writing the ROM into reserved memory crashed the program", "", "",
         "<code>/dev/mem</code> 的 O_SYNC 映射是设备内存，不允许非对齐访问；glibc 的 memcpy 会做非对齐读写。改成 64 位对齐逐字写。",
         "An O_SYNC <code>/dev/mem</code> mapping is Device memory, where unaligned access faults, and glibc's memcpy does unaligned accesses. Aligned 64-bit word writes fixed it."),
        ("拨码改到 SD 后 JTAG 调试乱了", "JTAG debugging broke once the DIP switch said SD", "复位后跑的是卡上的旧系统。", "A reset ran the old system from the card.",
         "启动模式覆盖寄存器 0xFF5E0200 写 0x0100 强制 JTAG；也用它在不拨开关的情况下模拟 SD 启动做验证。",
         "Writing 0x0100 to the boot-mode override register 0xFF5E0200 forces JTAG; the same register simulates an SD boot for testing without touching the switch."),
        ("Vivado 2024.2 随机崩溃", "Vivado 2024.2 crashed at random", "多线程布线、时序分析、生成比特流时访问冲突。", "Access violations in multi-threaded routing, timing and bitgen.",
         "布线和生成比特流两步单线程，关掉实现阶段的自动报告；同时打开增量综合与实现，缩短改 RTL 后的重编时间。",
         "Route and bitgen run single-threaded and the implementation auto-reports are off; incremental synthesis and implementation keep rebuilds short."),
    ]
    for l in L:
        a(lesson(*l))
    a('</div></div></section>')

    # resources
    a('<section id="resources"><div class="wrap">')
    a(H("h2", "资源与时序：九成以上的逻辑还空着", "Resources and timing: over 90% of the logic is still free"))
    a('<div class="two"><div><div class="bars" id="bars"></div>')
    a(P("时序全部满足：最差建立裕量 +1.886 ns，最差保持裕量 +0.004 ns，66469 个端点没有失败的路径。",
        "All timing is met: worst setup slack +1.886 ns, worst hold slack +0.004 ns, no failing paths among 66469 endpoints.", ""))
    a('</div><div>')
    a(table([("部件", "Block"), ("主要占用", "Main resources")], [
        [("GBA 核心", "GBA core"), ("大部分查找表；BRAM 用于 VRAM、IWRAM、调色板、OAM、ROM 缓存、BIOS", "most LUTs; BRAM for VRAM, IWRAM, palette, OAM, ROM cache and BIOS")],
        ["WRAM", ("16 块 URAM", "16 URAM blocks")],
        [("GBA 帧存", "GBA frame store"), ("3 × 38400 × 18 位 BRAM，按奇偶分 4 个存储体", "3 × 38400 × 18-bit BRAM in 4 parity banks")],
        [("缩放与平滑", "Scaler and smoothing"), ("DSP 乘法器：坐标、权重和三通道混合", "DSP multipliers: coordinates, weights, three-channel blend")],
        [("菜单帧存", "Menu framebuffer"), ("640 × 360 × 8 位 BRAM", "640 × 360 × 8-bit BRAM")],
        [("回环截图", "Loopback capture"), ("3 × 38400 × 8 位 BRAM", "3 × 38400 × 8-bit BRAM")],
        [("收发器与时钟", "Transceivers & clocks"), ("4 个 GTHE4 通道、2 个 MMCM、SYSMON", "4 GTHE4 channels, 2 MMCMs, SYSMON")],
    ]))
    a('</div></div></div></section>')

    # files
    a('<section id="files" class="band"><div class="wrap">')
    a(H("h2", "目录与构建", "Files and build"))
    a('<div class="two"><div class="xs">')
    a(table([("路径", "Path"), ("内容", "Contents")], [
        ["<code>rtl/</code>", ("顶层、GBA 外围、帧存、HDMI 编码与回环、I2C 初始化、board_io", "top level, GBA glue, frame stores, HDMI encode and loopback, I2C bring-up, board_io")],
        ["<code>core/</code>", ("MiSTer GBA 核心 VHDL（3 个 RAM 文件为 Vivado 改写）", "MiSTer GBA core VHDL (3 RAM files rewritten for Vivado)")],
        ["<code>rtl_hdmi/</code>", ("基于 hdl-util/hdmi 的数据岛与音频源文件", "data-island and audio sources based on hdl-util/hdmi")],
        ["<code>constraints/</code>", ("管脚、时钟和异步时钟组", "pins, clocks, asynchronous clock groups")],
        ["<code>scripts/</code>", ("build.tcl（建工程、综合实现、导出）、GT IP 配置", "build.tcl (project, synthesis, implementation, export), GT IP setup")],
        ["<code>linux/</code>", ("设备树、内核配置片段、U-Boot / ATF / busybox 构建、initramfs、SD 启动脚本", "device tree, kernel config fragment, U-Boot / ATF / busybox builds, initramfs, SD boot script")],
        ["<code>sw/</code>", ("gbactl、字库打包、Vitis 生成 FSBL / PMU 固件的脚本", "gbactl, font packing, Vitis scripts for FSBL / PMU firmware")],
        ["<code>tools/</code>", ("XSCT 调试与启动、截图拼接、I2C 序列生成、串口记录", "XSCT debug and boot, capture stitching, I2C sequence generation, serial logging")],
        ["<code>docs/</code>", ("本报告和生成它的脚本", "this report and the script that generates it")],
    ]))
    a('</div><div>')
    a('<pre>vivado -mode batch -source scripts/build.tcl -tclargs all\nbash linux/build_kernel.sh\nbash linux/build_boot.sh\nbash sw/gbactl/build.sh\nbash linux/mk_sdcard.sh\nxsct tools/zu15.tcl linux build/linux_out</pre>')
    a(P("第一行生成比特流和 XSA；中间几步在 WSL 里生成内核、引导程序、前端程序和 SD 卡内容；最后一行是开发时的 JTAG 启动。细节见 <code>README.md</code>。",
        "The first line builds the bitstream and XSA; the middle steps build the kernel, boot loaders, front end and SD card contents in WSL; the last is the JTAG boot used during development. See <code>README.md</code> for details."))
    a('</div></div></div></section>')

    a('<footer><div class="wrap">' + T(
        "硬件：RK-XCZU15EG-F 开发板（XCZU15EG-FFVB1156-2-I）+ RK-FH1159 HDMI FMC 子板。工具：Vivado / Vitis 2024.2，linux-xlnx xilinx-v2024.2。GBA 核心：MiSTer GBA_MiSTer（GPL-2.0）；HDMI 数据岛：hdl-util/hdmi（MIT / Apache-2.0）；字体：GNU Unifont；8T49N241 / DP159 寄存器值：用 Xilinx HDMI 示例驱动算出（驱动源码不在本仓库）。",
        "Hardware: RK-XCZU15EG-F board (XCZU15EG-FFVB1156-2-I) with the RK-FH1159 HDMI FMC card. Tools: Vivado / Vitis 2024.2, linux-xlnx xilinx-v2024.2. GBA core: MiSTer GBA_MiSTer (GPL-2.0); HDMI data islands: hdl-util/hdmi (MIT / Apache-2.0); font: GNU Unifont; 8T49N241 / DP159 register values: computed with Xilinx's HDMI example driver (its source is not in this repository).") + '</div></footer>')
    a(f"<script>{TAIL_JS}</script>\n</body>\n</html>\n")
    return "\n".join(o)


SVG_STYLE = """
text{font-family:"Segoe UI","PingFang SC","Microsoft YaHei","Noto Sans CJK SC",system-ui,sans-serif;fill:#141414}
.t2{fill:#5c5c5c}.sm{font-size:11px}.md{font-size:13px}.lg{font-size:15px;font-weight:700}
.bx{fill:#fff;stroke:#3a3a3a;stroke-width:1.2}.bx2{fill:#f2f5f3;stroke:#3a3a3a;stroke-width:1.2}
.acc{fill:#b8f5d0;stroke:#3a3a3a;stroke-width:1.2}.zone{fill:none;stroke:#8a8a8a;stroke-width:1;stroke-dasharray:5 4}
.zonefill{fill:#f4f6f5;stroke:rgba(11,11,11,.14)}.ln{stroke:#3a3a3a;stroke-width:1.4;fill:none}
.lnhi{stroke:#1f8f55;stroke-width:2.2;fill:none}.dash{stroke:#8a8a8a;stroke-width:1.3;fill:none;stroke-dasharray:4 3}
.accink{fill:#0b5a33}.hiink{fill:#1f8f55}.gridl{stroke:#e4e4e4;stroke-width:1.5;stroke-dasharray:2 3}
"""


def standalone_svg(d, lang):
    """A self-contained light-theme SVG of one diagram in one language (for README images)."""
    other = "en" if lang == "zh" else "zh"
    body = d.svg().replace("<svg ", '<svg xmlns="http://www.w3.org/2000/svg" color="#3a3a3a" ', 1)
    style = f"<style>{SVG_STYLE}.{other}{{display:none}}</style>"
    i = body.index(">") + 1
    bg = f'<rect width="{d.w}" height="{d.h}" fill="#ffffff"/>'
    return body[:i] + style + bg + body[i:]


def main():
    bad = 0
    for name, d in DIAGRAMS.items():
        errs, warns = d.check()
        for e in errs:
            print(f"ERROR {name}: {e}")
        for w in warns:
            print(f"warn  {name}: {w}")
        bad += len(errs)
    out = os.path.join(os.path.dirname(os.path.abspath(__file__)), "architecture.html")
    with open(out, "w", encoding="utf-8", newline="\n") as f:
        f.write(page())
    img = os.path.join(os.path.dirname(out), "images")
    os.makedirs(img, exist_ok=True)
    for name in ("hero", "arch"):
        for lang in ("zh", "en"):
            with open(os.path.join(img, f"{name}_{lang}.svg"), "w", encoding="utf-8", newline="\n") as f:
                f.write(standalone_svg(DIAGRAMS[name], lang))
    print(f"wrote {out}; {bad} error(s)")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
