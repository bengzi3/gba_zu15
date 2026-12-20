# U-Boot script for SD-card boot (FAT partition 1): kernel + initramfs from the card
setenv bootargs "earlycon console=ttyPS0,115200 clk_ignore_unused rdinit=/init"
setenv kernel_comp_addr_r 0x30000000
setenv kernel_comp_size 0x2000000
fatload mmc 0:1 0x10000000 gba/Image.gz
fatload mmc 0:1 0x04000000 gba/initramfs.cpio.gz
booti 0x10000000 0x04000000:${filesize} 0x00100000
