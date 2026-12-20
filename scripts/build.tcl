# Build script for gba_zu15.
#   vivado -mode batch -source scripts/build.tcl -tclargs [create|impl|all]
# create : (re)create project, IPs and block design
# impl   : synthesis + implementation + bitstream + XSA into build/out
# all    : both
set root   [file normalize [file join [file dirname [info script]] ..]]
set bdir   [file join $root build]
set pname  gba_zu15
set part   xczu15eg-ffvb1156-2-i
set ip_dir [file join $bdir ip]
set out    [file join $bdir out]
set mode   [expr {[llength $argv] ? [lindex $argv 0] : "all"}]

proc do_create {} {
  global root bdir pname part ip_dir
  file mkdir $bdir
  create_project -force $pname [file join $bdir $pname] -part $part
  set_property target_language Verilog [current_project]
  file mkdir $ip_dir

  # ---------------- IP
  source [file join $root scripts ip_gt.tcl]

  # ---------------- block design: PS + AXI to fabric
  create_bd_design sys
  set ps [create_bd_cell -type ip -vlnv xilinx.com:ip:zynq_ultra_ps_e zynq_ultra_ps_e_0]
  source [file join $root scripts ps_preset_rk15eg.tcl]   ;# PS preset exported for the RK-XCZU15EG board
  set_property -dict [apply_preset $ps] $ps
  set_property -dict [list \
    CONFIG.PSU__USE__M_AXI_GP0 {1} \
    CONFIG.PSU__MAXIGP0__DATA_WIDTH {32} \
    CONFIG.PSU__USE__M_AXI_GP1 {0} \
    CONFIG.PSU__USE__M_AXI_GP2 {0} \
    CONFIG.PSU__FPGA_PL0_ENABLE {1} \
    CONFIG.PSU__CRL_APB__PL0_REF_CTRL__FREQMHZ {100} \
    CONFIG.PSU__FPGA_PL1_ENABLE {1} \
    CONFIG.PSU__CRL_APB__PL1_REF_CTRL__FREQMHZ {25} \
    CONFIG.PSU__USE__IRQ0 {0} \
    CONFIG.PSU__CRL_APB__PL0_REF_CTRL__SRCSEL {IOPLL} \
    CONFIG.PSU__CRL_APB__PL1_REF_CTRL__SRCSEL {IOPLL} \
    CONFIG.PSU__USE__S_AXI_GP2 {1} \
    CONFIG.PSU__SAXIGP2__DATA_WIDTH {64} \
  ] $ps

  set ic [create_bd_cell -type ip -vlnv xilinx.com:ip:axi_interconnect axi_ic]
  set_property -dict [list CONFIG.NUM_SI {1} CONFIG.NUM_MI {1}] $ic
  set rst [create_bd_cell -type ip -vlnv xilinx.com:ip:proc_sys_reset rst100]

  set m [create_bd_intf_port -mode Master -vlnv xilinx.com:interface:aximm_rtl:1.0 M_AXI_CTRL]
  set_property -dict [list CONFIG.PROTOCOL {AXI4LITE} CONFIG.DATA_WIDTH {32} CONFIG.ADDR_WIDTH {40} \
                           CONFIG.HAS_PROT {1}] $m
  create_bd_port -dir O -type clk clk100
  create_bd_port -dir O -type clk clk25
  create_bd_port -dir O -type rst resetn
  set_property CONFIG.ASSOCIATED_BUSIF {M_AXI_CTRL} [get_bd_ports clk100]

  connect_bd_net [get_bd_pins $ps/pl_clk0] [get_bd_ports clk100] [get_bd_pins $ps/maxihpm0_fpd_aclk] \
    [get_bd_pins $ic/ACLK] [get_bd_pins $ic/S00_ACLK] [get_bd_pins $ic/M00_ACLK] [get_bd_pins $rst/slowest_sync_clk]
  connect_bd_net [get_bd_pins $ps/pl_clk1] [get_bd_ports clk25]
  connect_bd_net [get_bd_pins $ps/pl_resetn0] [get_bd_pins $rst/ext_reset_in]
  connect_bd_net [get_bd_pins $rst/interconnect_aresetn] [get_bd_pins $ic/ARESETN]
  connect_bd_net [get_bd_pins $rst/peripheral_aresetn] [get_bd_pins $ic/S00_ARESETN] [get_bd_pins $ic/M00_ARESETN] [get_bd_ports resetn]
  connect_bd_intf_net [get_bd_intf_pins $ps/M_AXI_HPM0_FPD] [get_bd_intf_pins $ic/S00_AXI]
  connect_bd_intf_net [get_bd_intf_pins $ic/M00_AXI] $m

  # GBA ROM reads: fabric master -> S_AXI_HP0_FPD (PS DDR), clocked by the GBA clock
  set sr [create_bd_intf_port -mode Slave -vlnv xilinx.com:interface:aximm_rtl:1.0 S_AXI_ROM]
  set_property -dict [list CONFIG.PROTOCOL {AXI4} CONFIG.DATA_WIDTH {64} CONFIG.ADDR_WIDTH {40} \
    CONFIG.READ_WRITE_MODE {READ_ONLY} CONFIG.ID_WIDTH {0} CONFIG.HAS_BURST {1} CONFIG.HAS_LOCK {1} \
    CONFIG.HAS_CACHE {1} CONFIG.HAS_PROT {1} CONFIG.HAS_QOS {1} CONFIG.HAS_REGION {0} \
    CONFIG.FREQ_HZ {100663296}] $sr
  create_bd_port -dir I -type clk -freq_hz 100663296 clk_gba
  set_property CONFIG.ASSOCIATED_BUSIF {S_AXI_ROM} [get_bd_ports clk_gba]
  connect_bd_net [get_bd_ports clk_gba] [get_bd_pins $ps/saxihp0_fpd_aclk]
  connect_bd_intf_net $sr [get_bd_intf_pins $ps/S_AXI_HP0_FPD]

  assign_bd_address
  set seg [get_bd_addr_segs -of_objects [get_bd_addr_spaces zynq_ultra_ps_e_0/Data] -filter {NAME =~ *M_AXI_CTRL*}]
  set_property offset 0xA0000000 $seg
  set_property range 1M $seg
  validate_bd_design
  save_bd_design
  generate_target all [get_files sys.bd]

  # ---------------- RTL + constraints
  set svs [glob [file join $root rtl *.sv]]
  add_files $svs
  add_files [file join $root rtl hdmi_init.mem]
  set_property file_type SystemVerilog [get_files $svs]
  # MiSTer GBA core (VHDL); generic RAM/FIFO helpers live in library "mem"
  set vhd [glob [file join $root core *.vhd]]
  add_files $vhd
  set_property file_type VHDL [get_files $vhd]
  foreach f {SyncFifo SyncRam SyncRamDual SyncRamDualNotPow2 SyncRamDualByteEnable} {
    set_property library mem [get_files [file join $root core $f.vhd]]
  }
  add_files -fileset constrs_1 [file join $root constraints gba_zu15.xdc]
  set_property top top [current_fileset]
  update_compile_order -fileset sources_1
  # reuse the previous run's results for unchanged logic (the GBA core is slow to synthesize)
  set_property AUTO_INCREMENTAL_CHECKPOINT 1 [get_runs synth_1]
  set_property AUTO_INCREMENTAL_CHECKPOINT 1 [get_runs impl_1]
  # Vivado 2024.2 crashed in the automatic post-route methodology report on this design
  set_property report_strategy {No Reports} [get_runs impl_1]
  set_property STEPS.SYNTH_DESIGN.ARGS.FLATTEN_HIERARCHY rebuilt [get_runs synth_1]
}

proc do_impl {} {
  global bdir pname out
  global root
  if {[current_project -quiet] eq ""} { open_project [file join $bdir $pname $pname.xpr] }
  # keep the project's RTL list in step with rtl/*.sv (files added / renamed away)
  foreach f [get_files -quiet -of_objects [get_filesets sources_1] *.sv] {
    if {![file exists $f]} { remove_files $f }
  }
  foreach f [glob [file join $root rtl *.sv]] {
    if {[llength [get_files -quiet $f]] == 0} { add_files $f; set_property file_type SystemVerilog [get_files $f] }
  }
  update_compile_order -fileset sources_1
  reset_run synth_1
  reset_run impl_1
  set_property report_strategy {No Reports} [get_runs impl_1]
  set st [file join $root scripts single_thread.tcl]
  set_property STEPS.ROUTE_DESIGN.TCL.PRE $st [get_runs impl_1]
  set_property STEPS.WRITE_BITSTREAM.TCL.PRE $st [get_runs impl_1]
  launch_runs synth_1 -jobs 16
  wait_on_run synth_1
  if {[get_property PROGRESS [get_runs synth_1]] ne "100%"} { error "synthesis failed" }
  launch_runs impl_1 -to_step write_bitstream -jobs 16
  wait_on_run impl_1
  if {[get_property PROGRESS [get_runs impl_1]] ne "100%"} { error "implementation failed" }
  file mkdir $out
  file copy -force [file join $bdir $pname $pname.runs impl_1 top.bit] [file join $out top.bit]
  open_run impl_1
  write_hw_platform -fixed -include_bit -force [file join $out top.xsa]
  report_utilization -file [file join $out util.rpt]
  report_timing_summary -no_detailed_paths -file [file join $out timing.rpt]
  set f [open [file join $out timing.rpt] r]; set t [read $f]; close $f
  set ok [regexp {All user specified timing constraints are met} $t]
  puts "BUILD_DONE TIMING_MET=$ok"
}

if {$mode eq "create" || $mode eq "all"} { do_create }
if {$mode eq "impl"   || $mode eq "all"} { do_impl }
