# Source this file from any shell (bash/zsh) to enable Vivado:
#   . fpga/scripts/env.sh
# или экспортируйте XILINX_VIVADO заранее.

: "${XILINX_VIVADO:=/opt/xilinx/2025.2/Vivado}"
export XILINX_VIVADO

if [ ! -x "${XILINX_VIVADO}/bin/vivado" ]; then
    echo "ERROR: vivado not found at ${XILINX_VIVADO}/bin/vivado" >&2
    return 1 2>/dev/null || exit 1
fi

# settings64.sh использует $BASH_SOURCE и ломается под zsh, поэтому
# подключаем минимум вручную:
PATH="${XILINX_VIVADO}/bin:${PATH}"
export PATH

echo "Vivado: $(${XILINX_VIVADO}/bin/vivado -version 2>/dev/null | head -1)"
