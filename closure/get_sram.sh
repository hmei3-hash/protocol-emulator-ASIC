#!/usr/bin/env bash
# The SRAM macro of the chip, from IHP's open PDK (about 1 MB).
set -euo pipefail; cd "$(dirname "$0")"; mkdir -p sram; cd sram
U=https://raw.githubusercontent.com/IHP-GmbH/IHP-Open-PDK/main/ihp-sg13g2/libs.ref/sg13g2_sram
M=RM_IHPSG13_1P_256x16_c2_bm_bist
for f in lef/$M.lef gds/$M.gds lib/${M}_slow_1p08V_125C.lib lib/${M}_typ_1p20V_25C.lib lib/${M}_fast_1p32V_m55C.lib; do
  [ -s "$(basename $f)" ] || curl -fsSL -o "$(basename $f)" $U/$f; done; ls -la
