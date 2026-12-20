# Reset the board and let it boot from whatever the DIP switch selects (SD), then detach.
connect
targets -set -nocase -filter {name =~ "PSU"}
mwr 0xff5e0200 0x0
rst -system
after 3000
targets -set -nocase -filter {name =~ "*A53*#0"}
catch {con}
puts "released"
