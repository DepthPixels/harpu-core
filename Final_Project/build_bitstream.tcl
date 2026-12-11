open_project "F:/ECE_385_Final_Project/Final_Project/Final_Project.xpr"

if {[llength [get_files -quiet *phys_regfile.sv]] == 0} {
    add_files -norecurse "F:/ECE_385_Final_Project/Final_Project/Final_Project.srcs/sources_1/new/phys_regfile.sv"
}

set_property incremental_checkpoint {} [get_runs synth_1]
set_property auto_incremental_checkpoint 0 [get_runs synth_1]

reset_run synth_1
launch_runs synth_1 -jobs 4
wait_on_run synth_1
if {[get_property PROGRESS [get_runs synth_1]] != "100%"} {
    puts "ERROR: Synthesis failed!"
    exit 1
}

reset_run impl_1
launch_runs impl_1 -to_step write_bitstream -jobs 4
wait_on_run impl_1
if {[get_property PROGRESS [get_runs impl_1]] != "100%"} {
    puts "ERROR: Implementation / Bitstream failed!"
    exit 1
}

open_run impl_1
report_timing_summary -delay_type max -report_unconstrained -check_timing_verbose -max_paths 10 -input_pins -routable_nets -file "F:/ECE_385_Final_Project/Final_Project/timing_summary_headless.rpt"
report_timing -delay_type max -max_paths 100 -nworst 1 -slack_lesser_than 0.0 -file "F:/ECE_385_Final_Project/Final_Project/failing_paths_100.rpt"
report_utilization -file "F:/ECE_385_Final_Project/Final_Project/utilization_headless.rpt"
write_hw_platform -fixed -include_bit -force -file "F:/ECE_385_Final_Project/Final_Project/harpu_top.xsa"

puts "=== HEADLESS BUILD COMPLETE ==="
puts "WNS: [get_property STATS.WNS [get_runs impl_1]] ns"
puts "TNS: [get_property STATS.TNS [get_runs impl_1]] ns"
close_project
exit 0
