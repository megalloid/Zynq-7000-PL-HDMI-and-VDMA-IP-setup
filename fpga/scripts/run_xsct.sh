#!/usr/bin/env bash
# Обёртка для XSCT (Vitis 2025.2). Запускает указанный TCL.
# Также автоматически поднимает hw_server, если он не запущен.
set -euo pipefail

XILINX_ROOT=${XILINX_ROOT:-/opt/xilinx/2025.2}
XSCT="${XILINX_ROOT}/Vitis/bin/xsct"
HWSERVER="${XILINX_ROOT}/Vitis/bin/hw_server"

if [[ ! -x "${XSCT}" ]]; then
    echo "ERROR: xsct не найден в ${XSCT}" >&2
    echo "       Установите Vitis 2025.2 или скорректируйте XILINX_ROOT" >&2
    exit 1
fi

# Стартуем hw_server в фоне, если порт 3121 не занят
if ! ss -ltn 2>/dev/null | grep -q ":3121"; then
    if [[ -x "${HWSERVER}" ]]; then
        echo "→ Запуск hw_server в фоне"
        "${HWSERVER}" -d -L- -l info >/tmp/hw_server.log 2>&1 &
        sleep 1
    fi
fi

if [[ $# -lt 1 ]]; then
    echo "Usage: $0 <tcl-script> [args...]" >&2
    echo "Например:  $0 xsct/pl_only.tcl" >&2
    exit 1
fi

SCRIPT="$1"; shift
exec "${XSCT}" "${SCRIPT}" "$@"
