"""Generate rtl/hdmi_init.mem for hdmi_init_seq.sv.

The 8T49N241 register writes come from running Xilinx's
idt_8t49n24x.c (IDT_8T49N24x_Init + IDT_8T49N24x_SetClock, free-run from the
40 MHz crystal) against a register model; see tools/idt_sim/.  The trace file
is a list of "W <reg16 hex> <val hex>" lines.

Two tables of 256 entries: 0 = 148.5 MHz (720p), 1 = 142 MHz (1280x800).
Usage: python gen_hdmi_init.py <idt_148p5.txt> <idt_142.txt> <out.mem>
"""
import sys

IDT_ADDR = 0x7C
DP159_ADDR = 0x5E

OP_END, OP_I2C, OP_DELAY, OP_GPIO, OP_GT = 0, 1, 2, 3, 4
# gpio bits: [0] tx_en (DP159 OE), [1] pll_rst_n (8T49N241 nRST), [2] rx_hpd


def ent(op, dev=0, nwr=0, data=0):
    return (op << 44) | (dev << 37) | (nwr << 35) | (data & 0xFFFFFF)


def i2c(dev, *b):
    data = 0
    for i, v in enumerate(b):
        data |= v << (8 * i)
    return ent(OP_I2C, dev, len(b), data)  # nwr = data bytes after the address byte


def table(trace):
    idt = []
    for line in open(trace):
        p = line.split()
        if len(p) == 3 and p[0] == "W":
            reg, val = int(p[1], 16), int(p[2], 16)
            idt.append((reg, val))
    t = []
    # 8T49N241 reset: 20 ms was enough after power-up but not when re-programming a running
    # chip for the other output mode (it then settles at a wrong frequency), 200 ms is
    t.append(ent(OP_GPIO, data=0b000))
    t.append(ent(OP_DELAY, data=200))
    t.append(ent(OP_GPIO, data=0b010))        # release 8T49N241 reset
    t.append(ent(OP_DELAY, data=300))
    for reg, val in idt:
        t.append(i2c(IDT_ADDR, reg >> 8, reg & 0xFF, val))
    t.append(ent(OP_DELAY, data=200))         # APLL/DPLL settle
    t.append(ent(OP_GT))                      # release GT reset (refclk is up)
    t.append(ent(OP_GPIO, data=0b111))        # DP159 OE, RX HPD
    t.append(ent(OP_DELAY, data=50))
    # SN65DP159 (ES) HDMI 1.4 < 2 Gbps, same values as Xilinx dp159.c
    for reg, val in [(0x09, 0x06), (0x0B, 0x80), (0x0C, 0x48), (0x0D, 0x00), (0x0A, 0x35)]:
        t.append(i2c(DP159_ADDR, reg, val))
    t.append(ent(OP_END))
    assert len(t) <= 256, len(t)
    print(trace, "entries:", len(t), "idt writes:", len(idt))
    return t + [0] * (256 - len(t))


def main():
    t0, t1, out = sys.argv[1], sys.argv[2], sys.argv[3]
    with open(out, "w") as f:
        for e in table(t0) + table(t1):
            f.write("%012X\n" % e)


if __name__ == "__main__":
    main()
