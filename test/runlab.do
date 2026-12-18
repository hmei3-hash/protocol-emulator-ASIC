# ModelSim script. Run from the test folder: do runlab.do
# Runs fifo_tb, top_tb, proto_tb, bus_tb, duo_tb, rec_tb, ext_tb and host_tb (chip pins) without waves, then engine_tb (with waves).
# Each prints PASS or FAILED in the transcript.

# -onfinish stop: stay in ModelSim when a testbench calls $finish.
# onbreak resume: then carry on with the next line of this script.
onbreak {resume}

vlib work

vlog -sv "../src/fifo.sv"
vlog -sv "../src/control.sv"
vlog -sv "../src/delay_counter.sv"
vlog -sv "../src/clock_gate.sv"
vlog -sv "../src/instructmem.sv"
vlog -sv "../src/protocol_alu.sv"
vlog -sv "../src/engine.sv"
vlog -sv "../src/recorder.sv"
vlog -sv "../src/trace_mem.sv"
vlog -sv +define+FUNCTIONAL "./sram_model/RM_IHPSG13_1P_core_behavioral_bm_bist.v"
vlog -sv +define+FUNCTIONAL "./sram_model/RM_IHPSG13_1P_256x16_c2_bm_bist.v"
vlog -sv "../src/host_loader.sv"
vlog -sv "../src/tt_um_hmei3_protocol_engine.sv"
vlog -sv "./fifo_tb.sv"
vlog -sv "./engine_tb.sv"
vlog -sv "./top_tb.sv"
vlog -sv "./proto_tb.sv"
vlog -sv "./bus_tb.sv"
vlog -sv "./duo_tb.sv"
vlog -sv "./recorder_tb.sv"
vlog -sv "./rec_tb.sv"
vlog -sv "./ext_tb.sv"
vlog -sv "./host_tb.sv"

vsim -onfinish stop -t 1ps -lib work fifo_tb
run -all
quit -sim

vsim -onfinish stop -t 1ps -lib work top_tb
run -all
quit -sim

vsim -onfinish stop -t 1ps -lib work proto_tb
run -all
quit -sim

vsim -onfinish stop -t 1ps -lib work bus_tb
run -all
quit -sim

vsim -onfinish stop -t 1ps -lib work duo_tb
run -all
quit -sim

vsim -onfinish stop -t 1ps -lib work recorder_tb
run -all
quit -sim

vsim -onfinish stop -t 1ps -lib work rec_tb
run -all
quit -sim

vsim -onfinish stop -t 1ps -lib work ext_tb
run -all
quit -sim

vsim -onfinish stop -t 1ps -lib work host_tb
run -all
quit -sim

vsim -onfinish stop -voptargs="+acc" -t 1ps -lib work engine_tb

add wave -noupdate /engine_tb/dut/clk
add wave -noupdate /engine_tb/dut/rst
add wave -noupdate /engine_tb/dut/run
add wave -noupdate -radix unsigned /engine_tb/dut/pc
add wave -noupdate -radix binary   /engine_tb/dut/instr
add wave -noupdate /engine_tb/dut/exec
add wave -noupdate -radix unsigned /engine_tb/dut/u_dly/dcnt
add wave -noupdate -radix unsigned /engine_tb/dut/x
add wave -noupdate -radix unsigned /engine_tb/dut/y
add wave -noupdate /engine_tb/dut/jump_taken
add wave -noupdate /engine_tb/dut/blocked
add wave -noupdate -radix unsigned /engine_tb/dut/tx_level
add wave -noupdate -radix binary   /engine_tb/dut/osr
add wave -noupdate -radix binary   /engine_tb/dut/pins_out
add wave -noupdate -radix binary   /engine_tb/dut/pins_in
add wave -noupdate -radix binary   /engine_tb/dut/isr
add wave -noupdate -radix hex      /engine_tb/dut/u_alu/crc
add wave -noupdate -radix unsigned /engine_tb/dut/u_alu/run_len
add wave -noupdate /engine_tb/dut/stuff

view wave
run -all
