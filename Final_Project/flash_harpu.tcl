connect
targets -set -filter {name =~ "*xc7s50*"}
fpga -file F:/ECE_385_Final_Project/Final_Project/Final_Project.runs/impl_1/harpu_top.bit
after 500
targets -set -filter {name =~ "*MicroBlaze*#0*"}
rst -processor
dow F:/ECE_385_Final_Project/Vitis_Workspace/harpu/Debug/harpu.elf
con
puts "=== FPGA PROGRAMMED & MICROBLAZE RUNNING ==="
exit
