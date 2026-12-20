# Reboot the board as if the boot switch were set to SD1 (boot mode 5), without touching the switch.
connect
targets -set -nocase -filter {name =~ "PSU"}
mwr 0xffca0010 0x0
mwr 0xff5e0200 0x5100
rst -system
after 2000
puts "BOOT_MODE_USER=[format 0x%08X [mrd -value 0xff5e0200]]"
