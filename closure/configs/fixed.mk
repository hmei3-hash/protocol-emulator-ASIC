# Repair after global routing with 20 % margin, plus one buffer placed by hand.
include /closure/configs/base.inc
export SKIP_INCREMENTAL_REPAIR = 0
export SLEW_MARGIN = 20
export CAP_MARGIN = 20
export PRE_GLOBAL_ROUTE_TCL = /closure/eco.tcl
