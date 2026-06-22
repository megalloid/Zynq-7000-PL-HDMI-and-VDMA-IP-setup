#!/usr/bin/env bash
# Запускает vivado из /opt/xilinx/2025.2/Vivado, без необходимости source settings64.sh.
# Пример:
#   ./run_vivado.sh -mode batch -source create_project.tcl
#   ./run_vivado.sh -mode batch -source build_bitstream.tcl
set -euo pipefail

: "${XILINX_VIVADO:=/opt/xilinx/2025.2/Vivado}"
VIVADO="${XILINX_VIVADO}/bin/vivado"

if [[ ! -x "${VIVADO}" ]]; then
    echo "ERROR: vivado not found at ${VIVADO}" >&2
    echo "  Set XILINX_VIVADO=/path/to/Vivado/<ver>/Vivado or install Vivado." >&2
    exit 1
fi

export PATH="${XILINX_VIVADO}/bin:${PATH}"
exec "${VIVADO}" "$@"
