# gba_zu15 — Zynq UltraScale+ ZU15EG 上的硬件 GBA

[English](README.md)

在 RK-XCZU15EG-F 开发板的可编程逻辑（PL）里实现的 Game Boy Advance。ARM7TDMI CPU、PPU、APU、DMA、定时器全部是
逻辑电路，不是软件模拟。画面和声音经 GTH 收发器从 RK-FH1159 FMC 子板输出，HDMI 720p60，带 48 kHz 音频；
用 USB 手柄操作（已验证 8BitDo SN30 Pro）。PS 上的 Linux 负责游戏列表、从 SD 卡载入 ROM 和存档、读取手柄。

GBA 核心来自 MiSTer 的 [GBA_MiSTer](https://github.com/MiSTer-devel/GBA_MiSTer)（Robert Peip，GPL-2.0）。
本工程把它移植到 Vivado，并接上这块板子的存储、视频和输入。

![总览](docs/images/hero_zh.svg)

带框图的完整架构报告在 [`docs/architecture.html`](docs/architecture.html)（中英双语，浅色 / 深色），
下载后用浏览器打开；它由 `docs/gen_architecture.py` 生成。

## 功能

* GBA 核心跑在 100.663 MHz（6 × 16.777216 MHz），游戏速度和音调与真机一致。支持 SRAM、Flash、EEPROM 存档和卡带实时时钟。
* HDMI 直接由 GTH 收发器产生（FH1159 子板没有 HDMI 发送芯片），输出 1280×720（16:9）或 1280×800（16:10，适合 16:10 显示器），
  可随时切换。GBA 画面可选原比例 4×、等比全屏、拉伸、填充，可选锐利双线性平滑；48 kHz 立体声放在 HDMI 数据岛里，三缓冲吸收 59.73 Hz 和 60 Hz 的差。
* 游戏列表和游戏内暂停菜单由 PS 画在 PL 的叠加图层上，中英文可切换（中文文件名可以，字体为 GNU Unifont）。
* 游戏、存档、BIOS 放在 SD 卡的 `gba/` 文件夹；游戏写存档后 2 秒自动写回卡上。
* 从 SD 卡启动，约 10 秒进游戏列表。
* 温控风扇和状态指示灯，在 PL 里实现，Linux 还没起来时也照常工作。
* HDMI 回环自检：HDMI OUT 用线接回 HDMI IN 时，PL 解码收到的信号，逐帧和发送端比对校验和，还能截图。

![游戏列表](docs/images/menu_zh.png)

## 硬件

* RK-XCZU15EG-F 开发板（XCZU15EG-FFVB1156-2-I 核心板 + 底板），12 V 供电
* RK-FH1159 HDMI FMC 子板，插在 FMC HPC 上
* HDMI 显示器、USB 手柄、FAT32 格式的 SD 卡
* 启动拨码：SD 启动为 4321 → 0101（见开发板手册）；开发时用 JTAG

## 目录

| 路径 | 内容 |
|---|---|
| `rtl/` | 顶层、HDMI（TMDS、GT、I2C 初始化、回环检查）、GBA 外围、帧存、`board_io` |
| `core/` | MiSTer GBA 核心 VHDL；3 个 RAM 文件改成 Vivado 能推断的写法（见 `core/UPSTREAM.txt`） |
| `rtl_hdmi/` | 带音频的 HDMI，基于 hdl-util/hdmi（MIT / Apache-2.0）；由 `tools/apply_hdmi_audio.py` 拷入 `rtl/` |
| `constraints/` | 管脚、时钟、异步时钟组 |
| `scripts/` | `build.tcl`（建工程、综合实现、导出）、GT IP、这块板子的 PS 预设 |
| `linux/` | 设备树、内核配置片段、ATF / U-Boot / busybox 构建、initramfs、SD 启动脚本 |
| `sw/gbactl/` | Linux 前端程序 |
| `sw/vitis_*.py` | 用 Vitis 2024.2 Python API 生成 FSBL 和 PMU 固件 |
| `tools/` | XSCT 脚本（JTAG 初始化、状态、截图、JTAG 启动 Linux）、I2C 序列生成 |
| `docs/` | 架构报告、生成脚本、README 用的图 |

## 构建

需要 Windows 上的 Vivado / Vitis 2024.2 和 WSL（Ubuntu 24.04；不需要 sudo，工具装在 `~/gba_build`）。

```powershell
# PL：all = 建工程并实现（首次约 30 分钟）；impl = 增量重编
vivado -mode batch -source scripts/build.tcl -tclargs all
vivado -mode batch -source scripts/build.tcl -tclargs impl
```

Vivado 2024.2 在这个设计上多线程布线、生成比特流时偶尔会访问冲突崩溃，所以 `scripts/single_thread.tcl`
让这两步单线程跑，并关掉了实现阶段的自动报告。

```bash
# Linux 部分，在 WSL 里
bash tools/wsl_tools.sh            # 交叉编译器、dtc、mkimage 等
bash tools/wsl_fetch_sources.sh    # linux-xlnx、u-boot-xlnx、ATF、busybox（xilinx-v2024.2）
bash sw/font/build_font.sh         # GNU Unifont -> unifont.bin
bash linux/build_kernel.sh
bash linux/build_boot.sh           # bl31.elf、u-boot.elf、system.dtb、busybox
bash sw/gbactl/build.sh
bash linux/mk_sdcard.sh            # build/sd_card/gba/{Image.gz, initramfs.cpio.gz, boot.scr}
```

PMU 固件和 FSBL：`vitis -s sw/vitis_pmufw.py build/out/top.xsa <工作区>`、`vitis -s sw/vitis_boot.py ...`。
`BOOT.BIN` 用 `bootgen -arch zynqmp -image linux/boot.bif -w -o BOOT.BIN` 打包（文件见 bif 里列出的那些）。

## SD 卡

1. 把 `BOOT.BIN` 放到卡的第一个（FAT32）分区根目录，`build/sd_card/gba/` 的内容放到 `gba/`。
2. 把 `.gba` 放进 `gba/`。同名 `.sav` 是存档；同目录的 `gba_bios.bin` 作为 BIOS（没有就用核心自带的开源 BIOS）。
   本工程不包含任何 ROM 和 BIOS。
3. 拨码改成 SD 启动，上电。

## 使用

* 游戏列表：↑↓ 选择，L/R 翻页，A 或 START 开始，SELECT 或 HOME 打开设置。
* 设置（游戏列表和暂停菜单里都有）：输出分辨率（1280×720 16:9 / 1280×800 16:10，切换时黑屏约 1 秒）、
  画面（原比例 4× / 等比全屏 / 拉伸全屏 / 填充裁边）、平滑（锐利双线性，默认开）、
  交换 A/B 键（手柄标签和 GBA 位置不一致时用，比如 Xbox 手柄）、风扇、语言。设置保存在卡上的 `gba/*.txt`。
* 游戏中：按 HOME，或长按 SELECT+START 1 秒，打开暂停菜单：继续游戏、重新开始、快进、音量、上面这些设置、
  保存并回到游戏列表。按 B 回到游戏。
* D-input（HID）模式的手柄按任天堂布局映射（右 = A，下 = B）；X-input 手柄按 Xbox 布局。
  Xbox 360 Windows 版无线接收器也能用（内核 xpad 驱动；按接收器和手柄上的配对键配对）。
  在串口上运行 `killall gbactl; gbactl --keytest` 可以看原始按键。
* PS 串口是板上 USB 转串口 CH340 的第二个口，115200。调试时 `echo "DOWN A" > /tmp/inject` 可以模拟按键。

### 风扇和指示灯

风扇只能开 / 关（手册说 PWM 可能损坏风扇）。`rtl/board_io.sv` 读 SYSMON 片上温度：≥ 45°C 开，≤ 40°C 且开满 20 秒才关，
≥ 75°C 或上电还没读到温度时强制开。

| 灯 | 管脚 | 含义 |
|---|---|---|
| 核心板绿 | AN14 | 常亮：游戏中；慢闪：游戏列表；双闪：暂停；短闪：启动中 |
| 核心板黄 | AP14 | 常亮：正在载入 ROM 或写存档；闪一下：游戏刚存了档 |
| 核心板红 | AP12 | 常亮：HDMI 初始化失败或 ≥ 75°C；慢闪：没检测到手柄 |
| PL_LED1 | D16 | 常亮：HDMI 输出在工作；快闪：初始化失败 |
| PL_LED2 | C16 | 手柄有键按下时亮 |
| PS_LED1 / 2 / 3 / 4 | MIO35 / 26 / 31 / 41 | SD 卡读写 / CPU 忙 / 内核崩溃 / 心跳 |

PL_KEY1（F16）打开暂停菜单，PL_KEY2（F15）切换快进。

## 用 JTAG 开发

```powershell
xsct tools/zu15.tcl linux build/linux_out    # PMU 固件 -> FSBL -> 比特流 -> ATF -> U-Boot -> Linux
xsct tools/zu15.tcl status                   # 时钟、GT 状态、回环校验和
xsct tools/zu15.tcl capture build/shots/frame.ppm
```

`tools/zu15.tcl` 会先把启动模式强制成 JTAG，所以拨码在 SD 也能用；JTAG 模式下 U-Boot 不读卡上的 `gba/boot.scr`。
`tools/sdboot_test.tcl` 可以不拨开关模拟一次 SD 启动。

## 许可

GPL-2.0（见 `LICENSE`），因为其中包含 GPL-2.0 的 MiSTer GBA 核心。第三方部分：MiSTer GBA 核心（GPL-2.0，`core/`）、
hdl-util/hdmi（MIT 或 Apache-2.0，`rtl_hdmi/` 和 `rtl/` 里的数据包文件）、用 Xilinx HDMI 示例驱动算出的
8T49N241 / DP159 寄存器序列（驱动源码不在本仓库，见 `tools/idt_sim/README.md`）、GNU Unifont（构建时下载）。Game Boy Advance 是任天堂的商标；本工程不包含任何 ROM 或 BIOS 镜像。
