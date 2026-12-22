# Same numbers as src/constraints.sdc of the chip: 62.5 MHz, 0.25 ns setup and 0.05 ns hold uncertainty. Without its 5 % derate.
create_clock -name clk -period 16 [get_ports clk]
set_clock_uncertainty -setup 0.25 [get_clocks clk]
set_clock_uncertainty -hold  0.05 [get_clocks clk]
set_input_delay  3.2 -clock clk [all_inputs -no_clocks]
set_output_delay 3.2 -clock clk [all_outputs]
set_load 0.006 [all_outputs]
