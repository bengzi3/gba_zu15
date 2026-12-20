#!/bin/bash
# Build linux-xlnx (xilinx-v2024.2) Image for the GBA console. Run inside WSL.
set -e
source "$(dirname "$0")/env.sh"
cd $GB/src/linux-xlnx
make xilinx_zynqmp_defconfig
scripts/kconfig/merge_config.sh -m .config $REPO/linux/kernel.config.fragment
make olddefconfig
make -j"$(nproc)" Image 2>&1 | tail -5
mkdir -p $GB/out
cp arch/arm64/boot/Image $GB/out/Image
ls -la $GB/out/Image
grep -E "CONFIG_JOYSTICK_XPAD=|CONFIG_HID_NINTENDO=|CONFIG_USB_DWC3=|CONFIG_BLK_DEV_INITRD=" .config
