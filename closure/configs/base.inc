export PLATFORM        = ihp-sg13g2
export DESIGN_NAME     = tt_um_hmei3_protocol_engine
export DESIGN_NICKNAME = chip
export VERILOG_FILES   = $(sort $(wildcard /asic/src/*.sv)) /asic/src/sram_bb.v
export SDC_FILE        = /closure/chip.sdc
M = /closure/sram/RM_IHPSG13_1P_256x16_c2_bm_bist
export ADDITIONAL_LEFS      = $(M).lef
export ADDITIONAL_GDS       = $(M).gds
export ADDITIONAL_SLOW_LIBS = $(M)_slow_1p08V_125C.lib
export ADDITIONAL_TYP_LIBS  = $(M)_typ_1p20V_25C.lib
export ADDITIONAL_FAST_LIBS = $(M)_fast_1p32V_m55C.lib
export CORNERS         = slow fast
export DIE_AREA        = 0 0 1724.16 710.64
export CORE_AREA       = 17.28 18.9 1706.88 691.74
export MACRO_PLACEMENT_TCL = /closure/macro.tcl
export MAX_ROUTING_LAYER = Metal5
# Spread the logic over the large die. At 0.50 the placer keeps it beside the SRAM and the fault does not appear.
export PLACE_DENSITY   = 0.18
