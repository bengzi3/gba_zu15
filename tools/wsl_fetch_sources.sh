#!/bin/bash
# Fetch AMD/Xilinx 2024.2 boot+kernel sources and busybox into ~/gba_build/src
set -e
mkdir -p ~/gba_build/src && cd ~/gba_build/src
[ -d linux-xlnx ] || git clone --depth 1 -b xilinx-v2024.2 https://github.com/Xilinx/linux-xlnx.git
[ -d u-boot-xlnx ] || git clone --depth 1 -b xilinx-v2024.2 https://github.com/Xilinx/u-boot-xlnx.git
[ -d arm-trusted-firmware ] || git clone --depth 1 -b xilinx-v2024.2 https://github.com/Xilinx/arm-trusted-firmware.git
[ -d busybox ] || { curl -sL https://busybox.net/downloads/busybox-1.36.1.tar.bz2 | tar -xj && mv busybox-1.36.1 busybox; }
[ -d device-tree-xlnx ] || git clone --depth 1 -b xilinx_v2024.2 https://github.com/Xilinx/device-tree-xlnx.git
ls
