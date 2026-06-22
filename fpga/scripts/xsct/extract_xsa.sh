#!/usr/bin/env bash
# Распаковывает XSA в plain-директорию: ps7_init.tcl, ps7_init.h, *.bit
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ_ROOT="$(cd "${HERE}/../.." && pwd)"
XSA="${PROJ_ROOT}/zynq_mini_hdmi.xsa"
OUT="${PROJ_ROOT}/xsa_extracted"

if [[ ! -f "${XSA}" ]]; then
    echo "ERROR: ${XSA} не найден. Сначала: fpga/scripts/build_all.sh" >&2
    exit 1
fi

rm -rf "${OUT}"
mkdir -p "${OUT}"
( cd "${OUT}" && unzip -q "${XSA}" )

# Канонические пути
BIT=$(find "${OUT}" -maxdepth 2 -name "*.bit" | head -n1)
PS7=$(find "${OUT}" -maxdepth 2 -name "ps7_init.tcl" | head -n1)

if [[ -z "${BIT}" || -z "${PS7}" ]]; then
    echo "ERROR: в XSA нет .bit или ps7_init.tcl" >&2
    exit 1
fi

# Создаём канонические имена system.bit / ps7_init.tcl,
# если они вдруг не в корне распакованного дерева.
if [[ "$(realpath "${BIT}")" != "$(realpath "${OUT}/system.bit" 2>/dev/null || echo /nonexistent)" ]]; then
    ln -sf "${BIT}" "${OUT}/system.bit"
fi
if [[ "$(realpath "${PS7}")" != "$(realpath "${OUT}/ps7_init.tcl" 2>/dev/null || echo /nonexistent)" ]]; then
    ln -sf "${PS7}" "${OUT}/ps7_init.tcl"
fi

echo "OK:"
echo "  bitstream     : ${OUT}/system.bit"
echo "  ps7_init.tcl  : ${OUT}/ps7_init.tcl"
