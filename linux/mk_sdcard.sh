#!/bin/bash
# Build the SD-card payload: <card>/BOOT.BIN (made on Windows with bootgen) + <card>/gba/{Image.gz,initramfs.cpio.gz,boot.scr}
set -e
source "$(dirname "$0")/env.sh"
bash $REPO/linux/mkrootfs.sh > /dev/null
D=$REPO/build/sd_card/gba
mkdir -p $D
cp $GB/out/initramfs.cpio.gz $GB/out/Image.gz $D/
mkimage -A arm64 -O linux -T script -C none -d $REPO/linux/sd_boot.cmd $D/boot.scr > /dev/null
ls -la $D
