# xsct tools/upload.tcl <file> : write a file into PS DDR at 0x60000000 (Linux keeps running)
connect
targets -set -nocase -filter {name =~ "PSU"}
catch {jtag targets 1; jtag frequency 30000000}
targets -set -nocase -filter {name =~ "PSU"}
set f [lindex $argv 0]
dow -data $f 0x60000000
puts "UPLOADED [file size $f]"
