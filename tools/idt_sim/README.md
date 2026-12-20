# idt_sim — 8T49N241 register sequences

`harness.c` runs Xilinx's 8T49N241 driver against a register model and prints every register write.
`tools/gen_hdmi_init.py` turns the traces into the PL init ROM `rtl/hdmi_init.mem`.

The generated traces are in this folder:

* `idt_148p5.txt`: 148.5 MHz from the 40 MHz crystal (720p)
* `idt_142.txt`: 142 MHz (1280×800)

The driver source is **not** included: Xilinx's HDMI example copy carries no open-source licence.
To regenerate the traces, copy `idt_8t49n24x.c` and `idt_8t49n24x.h` here from a Vitis install, e.g.

```
<Vitis>/data/embeddedsw/XilinxProcessorIPLib/drivers/v_hdmitxss_v6_5/examples/xhdmi_example/
```

then, on Linux / WSL:

```bash
gcc -O1 -w -o idt_sim harness.c idt_8t49n24x.c -I.
./idt_sim 148500000 > idt_148p5.txt
./idt_sim 142000000 > idt_142.txt
python ../gen_hdmi_init.py idt_148p5.txt idt_142.txt ../../rtl/hdmi_init.mem
```

`xiic.h`, `xil_types.h`, `xil_assert.h` and `xstatus.h` here are minimal stand-ins for the Xilinx
BSP headers, just enough for the driver to compile on a PC.
