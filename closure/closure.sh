#!/usr/bin/env bash
# Experiment: reproduce and repair the load and slew faults at the SRAM pins of the 8x4 chip.
# OpenROAD-flow-scripts with IHP SG13G2, up to global routing. The chip itself is built by the gds workflow.
#   ./closure.sh broken         layout up to global routing, without the repair (about 4 minutes)
#   ./closure.sh try NAME       configs/NAME.mk, starting from the clock tree of "broken" (about 2 minutes)
#   ./closure.sh full NAME      configs/NAME.mk from the start: needed if you change placement or the macro
#   ./closure.sh check NAME [NET ..]   list the violations, and details of nets such as 'u_rec.rdata[1]'
#   ./closure.sh gui NAME
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")"; source orfs.sh
ASIC=$(readlink -f ..); cmd=${1:-help}; name=${2:-}; [ "$cmd" = broken ] && name=broken
m() { orfs -v "$PWD:/closure" -v "$ASIC:/asic:ro" -e "NETS=${NETS:-}" -- "make --no-print-directory WORK_HOME=/closure/runs/$name DESIGN_CONFIG=/closure/configs/$name.mk $1"; }
need() { [ -f "configs/$name.mk" ] || { echo "no configs/$name.mk"; exit 1; }; [ -s sram/RM_IHPSG13_1P_256x16_c2_bm_bist.lef ] || ./get_sram.sh >/dev/null; mkdir -p runs; }
grt() { echo "log: runs/$name.log"; m grt >"runs/$name.log" 2>&1 </dev/null || { grep -a ERROR "runs/$name.log" | head; tail -8 "runs/$name.log"; exit 1; }; NETS= check; }
check() { m "run RUN_SCRIPT=/closure/check.tcl" </dev/null 2>&1 | sed -n '/=== slow/,$p' | grep -v '^Elapsed'; }
case $cmd in
  broken|full) need; rm -rf "runs/$name"; grt ;;
  try) need; [ "$name" != broken ] && [ -f runs/broken/results/ihp-sg13g2/chip/base/4_cts.odb ] || { echo "first: ./closure.sh broken"; exit 1; }
       rm -rf "runs/$name"; cp -a runs/broken "runs/$name"; rm -f runs/$name/{results,logs,reports,objects}/ihp-sg13g2/chip/base/5_*; grt ;;
  check) need; shift 2; NETS="$*" check ;;
  gui) need; m gui_grt ;;
  *) sed -n '2,9p' "$0" ;;
esac
