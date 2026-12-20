#!/bin/bash
# Build bl31.elf, u-boot.elf, system.dtb and the busybox initramfs (run inside WSL).
set -e
source "$(dirname "$0")/env.sh"
OUT=$GB/out
mkdir -p $OUT

# ---------------- ATF
cd $GB/src/arm-trusted-firmware
if [ ! -f $OUT/bl31.elf ]; then
  make -j"$(nproc)" PLAT=zynqmp RESET_TO_BL31=1 ZYNQMP_CONSOLE=cadence0 bl31 > $OUT/atf.log 2>&1
  cp build/zynqmp/release/bl31/bl31.elf $OUT/
fi

# ---------------- device tree (kernel tree)
cd $GB/src/linux-xlnx
cp $REPO/linux/zynqmp-rk15eg-gba.dts arch/arm64/boot/dts/xilinx/
grep -q zynqmp-rk15eg-gba arch/arm64/boot/dts/xilinx/Makefile || \
  echo 'dtb-$(CONFIG_ARCH_ZYNQMP) += zynqmp-rk15eg-gba.dtb' >> arch/arm64/boot/dts/xilinx/Makefile
make xilinx/zynqmp-rk15eg-gba.dtb > /dev/null
cp arch/arm64/boot/dts/xilinx/zynqmp-rk15eg-gba.dtb $OUT/system.dtb

# ---------------- U-Boot
cd $GB/src/u-boot-xlnx
if [ ! -f $OUT/u-boot.elf ]; then
  make xilinx_zynqmp_virt_defconfig > /dev/null
  ./scripts/config --set-str BOOTCOMMAND 'if test "${modeboot}" != jtagboot; then fatload mmc 0:1 0x20000000 gba/boot.scr; fi; source 0x20000000'
  ./scripts/config --set-val BOOTDELAY 1
  ./scripts/config -d USE_PREBOOT --set-str PREBOOT ""   # no "usb start"/scsi in U-Boot: Linux does USB
  ./scripts/config -d TOOLS_MKEFICAPSULE -d EFI_CAPSULE_ON_DISK -d EFI_CAPSULE_FIRMWARE_FIT -d EFI_CAPSULE_FIRMWARE_RAW
  make olddefconfig > /dev/null
  make -j"$(nproc)" > $OUT/uboot.log 2>&1
  cp u-boot.elf $OUT/
fi

# ---------------- busybox (static)
cd $GB/src/busybox
if [ ! -f $OUT/busybox ]; then
  make defconfig > /dev/null
  sed -i 's/# CONFIG_STATIC is not set/CONFIG_STATIC=y/; s/CONFIG_TC=y/# CONFIG_TC is not set/' .config
  make -j"$(nproc)" > $OUT/busybox.log 2>&1
  cp busybox $OUT/
fi

ls -la $OUT
