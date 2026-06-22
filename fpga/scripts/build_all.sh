#!/usr/bin/env bash
# Полный цикл: Digilent IP -> create project -> synth/impl -> XSA
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"

"${DIR}/fetch_digilent_ip.sh"
"${DIR}/run_vivado.sh" -mode batch -source "${DIR}/create_project.tcl"
"${DIR}/run_vivado.sh" -mode batch -source "${DIR}/build_bitstream.tcl"
