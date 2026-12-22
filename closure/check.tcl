# Load and slew limits in both corners after global routing, and what hangs on the SRAM outputs.
source $::env(SCRIPTS_DIR)/load.tcl
load_design 5_1_grt.odb
estimate_parasitics -global_routing
foreach s {slow fast} {
  puts "=== $s corner: violated load (max capacitance) and edge (max slew) limits"
  report_check_types -scenes $s -max_capacitance -max_slew -violators
}
puts "=== timing"; report_worst_slack -max; report_worst_slack -min
foreach n $::env(NETS) { report_net -scene fast $n }
report_net [get_full_name [get_nets -of_objects [get_pins u_rec.u_mem.sram/A_DIN\[2\]]]]
