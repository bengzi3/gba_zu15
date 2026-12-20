# XSCT helpers for the gba_zu15 design (JTAG boot mode).
#   xsct tools/zu15.tcl <cmd> [args]
# cmds: init        - reset system, psu_init from XSA, program PL bitstream
#       status      - dump control/status registers
#       capture f   - capture a 240x160 decimated window of the HDMI loopback into PPM file f
#       i2c dev reg - read one register (8-bit address) over the FMC control I2C
set here [file dirname [file normalize [info script]]]
set root [file normalize [file join $here ..]]
set out  [file join $root build out]
set xsa  [file join $out top.xsa]
set bit  [file join $out top.bit]
set BASE 0xA0000000

proc rd {off} { global BASE; return [mrd -force -value [expr {$BASE + $off}]] }
proc wr {off v} { global BASE; mwr -force [expr {$BASE + $off}] $v }

proc board_connect {} {
  connect
  targets -set -nocase -filter {name =~ "PSU"}
}

proc ps_init {} {
  global xsa out
  set tmp [file join $out xsa_x]
  file mkdir $tmp
  # psu_init.tcl lives inside the XSA zip
  if {[catch {exec tar -xf $xsa -C $tmp psu_init.tcl} e]} { puts "tar: $e" }
  targets -set -nocase -filter {name =~ "PSU"}
  mwr 0xff5e0200 0x0100   ;# force JTAG boot mode for this reset, whatever the DIP switch says
  rst -system
  after 500
  # open the debug security gates so the A53/R5 targets appear
  mwr 0xFFCA0038 0x1FF
  # psu_init.tcl keeps its tables in globals: source and run it at global level
  uplevel #0 [list source [file join $tmp psu_init.tcl]]
  uplevel #0 psu_init
  after 500
  uplevel #0 psu_ps_pl_isolation_removal
  after 100
  uplevel #0 psu_ps_pl_reset_config
}

proc pl_program {} {
  global bit
  targets -set -nocase -filter {name =~ "PSU"}
  fpga -file $bit
  # pulse PL reset (EMIO-less pl_resetn0 is driven by CRL_APB/PMU GPIO; psu_ps_pl_reset_config already did this)
  after 200
}

proc hx {v} { return [format 0x%08X $v] }

proc status {} {
  set id [rd 0x000]
  puts "ID      [hx $id]  BUILD [hx [rd 0x004]]"
  set st [rd 0x00C]
  puts "STATUS  [hx $st]  seq_pc=[expr {($st>>4)&0xFF}] cpll=[format %X [expr {($st>>12)&0xF}]] pgood=[format %X [expr {($st>>16)&0xF}]] tx_done=[expr {($st>>23)&1}] rx_done=[expr {($st>>24)&1}] tx_act=[expr {($st>>25)&1}] rx_act=[expr {($st>>26)&1}] cdr=[expr {($st>>27)&1}] gt_rst=[expr {($st>>29)&1}] seq_busy=[expr {($st>>30)&1}] seq_err=[expr {($st>>31)&1}]"
  puts "GPIO    out=[hx [rd 0x014]] in=[hx [rd 0x018]] (in: b0 tx_hpd b1 lol b2 rx_pwr b3 scl b4 sda)"
  puts "SEQ     [hx [rd 0x01C]]"
  puts "FREQ    tx=[expr {[rd 0x0C0]*10}] rx=[expr {[rd 0x0C4]*10}] refdiv2=[expr {[rd 0x0C8]*10}] clk25=[expr {[rd 0x0CC]*10}] Hz"
  puts "TX      frames=[rd 0x040] B=[hx [rd 0x044]]/[hx [rd 0x048]] G=[hx [rd 0x04C]]/[hx [rd 0x050]] R=[hx [rd 0x054]]/[hx [rd 0x058]]"
  puts "RX      frames=[rd 0x060] B=[hx [rd 0x064]]/[hx [rd 0x068]] G=[hx [rd 0x06C]]/[hx [rd 0x070]] R=[hx [rd 0x074]]/[hx [rd 0x078]]"
  set a [rd 0x080]
  puts "ALIGN   [hx $a] aligned=[expr {($a>>31)&1}] hits=[rd 0x084],[rd 0x088],[rd 0x08C]"
  puts "RXGEOM  de=[rd 0x0A0],[rd 0x0A4],[rd 0x0A8] lines=[rd 0x0AC]"
}

proc i2c_read {dev reg} {
  wr 0x028 $reg
  # nwr=1 (one data byte = register address), rd=1
  wr 0x024 [expr {$dev | (1<<8) | (1<<10)}]
  after 5
  set s [rd 0x02C]
  return [list [expr {($s>>30)&1}] [expr {$s & 0xFF}]]
}

proc capture {file} {
  set before [expr {([rd 0x090]>>1)&1}]
  wr 0x090 1
  set t 0
  while {(([rd 0x090]>>1)&1) == $before} { after 20; incr t; if {$t > 200} { error "capture timeout" } }
  set tmpbin [file join [file dirname $file] cap_raw.bin]
  mrd -force -bin -file $tmpbin 0xA0040000 38400
  set f [open $tmpbin rb]; set data [read $f]; close $f
  set o [open $file wb]
  puts -nonewline $o "P6\n240 160\n255\n"
  for {set i 0} {$i < 38400} {incr i} {
    binary scan $data @[expr {$i*4}]cucucu b g r
    puts -nonewline $o [binary format ccc $r $g $b]
  }
  close $o
  puts "captured -> $file"
}

# Start the GBA core directly from XSCT: ROM file -> PS DDR 0x60000000, core on.
proc gba_start {rom {bios ""}} {
  targets -set -nocase -filter {name =~ "PSU"}
  wr 0x100 0x01000000            ;# core off, test pattern
  set n [file size $rom]
  puts "loading [file tail $rom] ($n bytes) to 0x60000000 ..."
  set t0 [clock milliseconds]
  dow -data $rom 0x60000000
  puts "  [expr {[clock milliseconds]-$t0}] ms"
  if {$bios ne ""} {
    set f [open $bios rb]; set b [read $f]; close $f
    wr 0x114 0
    for {set i 0} {$i < 4096} {incr i} {
      binary scan $b @[expr {$i*4}]iu v
      wr 0x118 $v
    }
    puts "BIOS written, addr now [rd 0x114]"
  }
  wr 0x10C 0x60000000
  wr 0x104 [expr {(($n + 3) / 4) - 1}]
  # save memory erased (0xFF)
  wr 0x100 0x00000000            ;# GBA video, core still off
  after 50
  wr 0x100 0x00000001            ;# core on
  after 3000
  puts "frames=[rd 0x140] pc=[hx [rd 0x134]] romreads=[rd 0x138] missing=[rd 0x13C] stat=[hx [rd 0x130]]"
}

# Full Linux boot over JTAG: PMUFW, psu_init, bitstream, ATF, U-Boot, kernel, DTB, initramfs.
proc linux_boot {dir {bitfile ""}} {
  global bit
  if {$bitfile eq ""} { set bitfile $bit }
  targets -set -nocase -filter {name =~ "PSU"}
  mwr 0xff5e0200 0x0100   ;# force JTAG boot mode for this reset, whatever the DIP switch says
  rst -system
  after 500
  mwr 0xFFCA0038 0x1FF
  after 200
  catch {jtag targets 1; jtag frequency 30000000}
  targets -set -nocase -filter {name =~ "MicroBlaze PMU"}
  catch {stop}
  dow [file join $dir pmufw.elf]
  con
  after 500
  # A53 #0 out of reset, parked on a branch-to-self in OCM
  targets -set -nocase -filter {name =~ "*APU*"}
  mwr 0xffff0000 0x14000000
  mask_write 0xFD1A0104 0x501 0x0
  after 100
  # FSBL: psu_init + PM configuration object for the PMU firmware
  targets -set -nocase -filter {name =~ "*A53*#0"}
  catch {stop}
  rst -processor -clear-registers
  dow [file join $dir fsbl.elf]
  con
  after 5000
  catch {stop}
  targets -set -nocase -filter {name =~ "PSU"}
  fpga -file $bitfile
  after 300
  pl_release
  targets -set -nocase -filter {name =~ "*A53*#0"}
  foreach {f a} [list system.dtb 0x00100000 Image.gz 0x10000000 initramfs.cpio.gz 0x04000000 boot.scr 0x20000000] {
    set t0 [clock milliseconds]
    dow -data [file join $dir $f] $a
    puts "$f -> $a ([expr {[clock milliseconds]-$t0}] ms)"
  }
  dow [file join $dir u-boot.elf]
  dow [file join $dir bl31.elf]
  con
  puts "Linux boot started"
}

# After FSBL (no bitstream of its own): remove PS-PL isolation and pulse pl_resetn
proc pl_release {} {
  global xsa out
  set tmp [file join $out xsa_x]
  file mkdir $tmp
  catch {exec tar -xf $xsa -C $tmp psu_init.tcl}
  targets -set -nocase -filter {name =~ "PSU"}
  uplevel #0 [list source [file join $tmp psu_init.tcl]]
  uplevel #0 psu_ps_pl_isolation_removal
  after 100
  uplevel #0 psu_ps_pl_reset_config
  after 100
  puts "PL id [hx [rd 0x000]]"
}

proc ps_init_only {} {
  global xsa out
  set tmp [file join $out xsa_x]
  file mkdir $tmp
  catch {exec tar -xf $xsa -C $tmp psu_init.tcl}
  targets -set -nocase -filter {name =~ "PSU"}
  uplevel #0 [list source [file join $tmp psu_init.tcl]]
  uplevel #0 psu_init
  after 500
  uplevel #0 psu_ps_pl_isolation_removal
  after 100
  uplevel #0 psu_ps_pl_reset_config
}

# Full-frame capture at half resolution (640x360, or 640x400 in 1280x800 mode) as 3x3 tiles
# of 240x160, step 2.
proc capture_full {dir} {
  set hgt [expr {([rd 0x188] & 1) ? 800 : 720}]
  wr 0x09C 1
  foreach ty {0 1 2} {
    foreach tx {0 1 2} {
      set x0 [expr {min($tx * 480, 1280 - 480)}]
      set y0 [expr {min($ty * 320, $hgt - 320)}]
      wr 0x094 $x0
      wr 0x098 $y0
      set before [expr {([rd 0x090]>>1)&1}]
      wr 0x090 1
      set t 0
      while {(([rd 0x090]>>1)&1) == $before} { after 20; incr t; if {$t > 200} { error "capture timeout" } }
      mrd -force -bin -file [file join $dir tile_${x0}_${y0}.bin] 0xA0040000 38400
    }
  }
  wr 0x094 160; wr 0x098 40; wr 0x09C 2
  puts "tiles -> $dir"
}

set cmd [lindex $argv 0]
board_connect
switch -- $cmd {
  init    { ps_init; pl_program; after 2000; status }
  program { pl_program; after 2000; status }
  status  { status }
  capture { capture [lindex $argv 1] }
  capfull { capture_full [lindex $argv 1] }
  i2c     { puts [i2c_read [lindex $argv 1] [lindex $argv 2]] }
  gba     { gba_start [lindex $argv 1] [lindex $argv 2] }
  linux   { linux_boot [lindex $argv 1] [lindex $argv 2] }
  default { puts "unknown command $cmd" }
}
