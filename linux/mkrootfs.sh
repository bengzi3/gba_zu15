#!/bin/bash
# Assemble the busybox initramfs (+ gbactl and optional ROMs) and the U-Boot JTAG boot script.
# usage: mkrootfs.sh [rom_or_dir ...]   (ROMs/BIOS/saves copied to /roms in the initramfs)
set -e
source "$(dirname "$0")/env.sh"
OUT=$GB/out
R=$GB/rootfs
rm -rf $R && mkdir -p $R/{bin,sbin,usr/bin,usr/sbin,etc,proc,sys,dev,tmp,mnt,roms,root}
cp $OUT/busybox $R/bin/busybox
# applet links from the list busybox generated at build time
while read -r a; do
  [ -z "$a" ] && continue
  d=$R/$(dirname $a); mkdir -p $d
  ln -sf /bin/busybox $R/$a
done < $GB/src/busybox/busybox.links
cp $REPO/linux/rootfs/init $R/init && chmod +x $R/init
echo "root::0:0:root:/root:/bin/sh" > $R/etc/passwd
printf 'export PS1="gba# "\nexport PATH=/bin:/sbin:/usr/bin:/usr/sbin\n' > $R/etc/profile
[ -f $OUT/gbactl ] && cp $OUT/gbactl $R/usr/bin/gbactl && chmod +x $R/usr/bin/gbactl
mkdir -p $R/usr/share && [ -f $OUT/unifont.bin ] && cp $OUT/unifont.bin $R/usr/share/
for f in "$@"; do
  if [ -d "$f" ]; then cp -r "$f"/. $R/roms/; else cp "$f" $R/roms/; fi
done
(cd $R && find . | cpio -o -H newc --quiet | gzip -1 > $OUT/initramfs.cpio.gz)
SIZE=$(stat -c %s $OUT/initramfs.cpio.gz)
gzip -9 -c $OUT/Image > $OUT/Image.gz
printf 'setenv bootargs "earlycon console=ttyPS0,115200 clk_ignore_unused rdinit=/init"\nsetenv kernel_comp_addr_r 0x30000000\nsetenv kernel_comp_size 0x2000000\nbooti 0x10000000 0x04000000:0x%x 0x00100000\n' $SIZE > $OUT/boot.cmd
mkimage -A arm64 -O linux -T script -C none -d $OUT/boot.cmd $OUT/boot.scr > /dev/null
ls -la $OUT/initramfs.cpio.gz $OUT/boot.scr $OUT/Image.gz
