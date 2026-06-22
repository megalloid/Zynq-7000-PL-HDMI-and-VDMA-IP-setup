#!/bin/bash
# Создаёт BOOT.BIN для boot-from-SD (SPL + bitstream + u-boot.img).
# Запускается ПОСЛЕ:
#   scripts/build_linux.sh       (создаёт spl/boot.bin, u-boot.img)
#   fpga/scripts/build_bitstream (создаёт XSA с system.bit)
#
# Результат: linux/output/images/BOOT.BIN
#
# Дальше копируем BOOT.BIN в FAT-раздел SD, который уже содержит uImage,
# zynq-mini-revb.dtb, extlinux.conf, и плата сама грузится:
#   FSBL-в-SPL → bitstream в PL → U-Boot proper → kernel → Linux + fbcon на HDMI

set -e
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

SPL_CANDIDATES=(
    "${REPO_ROOT}/linux/output/build/uboot-custom/spl/u-boot-spl"
    "${REPO_ROOT}/linux/output/build/uboot-custom/spl/u-boot-spl.bin"
)
SPL_BIN=""
for c in "${SPL_CANDIDATES[@]}"; do
    if [ -f "$c" ]; then SPL_BIN="$c"; break; fi
done

UBOOT_IMG="${REPO_ROOT}/linux/output/images/u-boot.img"

BIT_CANDIDATES=(
    "${REPO_ROOT}/fpga/xsa_extracted/system.bit"
    "${REPO_ROOT}/fpga/xsa_extracted/zynq_mini_hdmi_top.bit"
    "${REPO_ROOT}/fpga/vivado/zynq_mini_hdmi.runs/impl_1/zynq_mini_hdmi_top.bit"
)
BIT_FILE=""
for c in "${BIT_CANDIDATES[@]}"; do
    if [ -f "$c" ]; then BIT_FILE="$c"; break; fi
done

OUT_DIR="${REPO_ROOT}/linux/output/images"
OUT_BIF="${OUT_DIR}/boot.bif"
OUT_BIN="${OUT_DIR}/BOOT.BIN"

VIVADO_DIR="${VIVADO_DIR:-/opt/xilinx/2025.2}"
BOOTGEN="${VIVADO_DIR}/Vivado/bin/bootgen"
if [ ! -x "${BOOTGEN}" ]; then
    BOOTGEN="$(command -v bootgen 2>/dev/null || true)"
fi
if [ -z "${BOOTGEN}" ] || [ ! -x "${BOOTGEN}" ]; then
    echo "ERROR: bootgen не найден. Установите Vivado/Vitis и source settings64.sh"
    exit 1
fi

if [ -z "${SPL_BIN}" ]; then
    echo "ERROR: SPL boot.bin не найден (искал в:"
    for c in "${SPL_CANDIDATES[@]}"; do echo "         $c"; done
    echo "       сначала: scripts/build_linux.sh"
    exit 1
fi
if [ -z "${BIT_FILE}" ]; then
    echo "ERROR: bitstream (.bit) не найден (искал в:"
    for c in "${BIT_CANDIDATES[@]}"; do echo "         $c"; done
    echo "       сначала: ./fpga/scripts/build_bitstream.tcl"
    exit 1
fi
if [ ! -f "${UBOOT_IMG}" ]; then
    echo "ERROR: отсутствует ${UBOOT_IMG}"
    echo "       сначала: scripts/build_linux.sh"
    exit 1
fi

echo "  SPL_BIN  = ${SPL_BIN}"
echo "  UBOOT    = ${UBOOT_IMG}"
echo "  BIT_FILE = ${BIT_FILE}"

cat > "${OUT_BIF}" <<EOF
the_ROM_image:
{
    [bootloader] ${SPL_BIN}
    ${BIT_FILE}
    ${UBOOT_IMG}
}
EOF

echo "→ bootgen -image ${OUT_BIF} -arch zynq -o ${OUT_BIN}"
rm -f "${OUT_BIN}"
"${BOOTGEN}" -image "${OUT_BIF}" -arch zynq -o "${OUT_BIN}" -w

echo ""
echo "OK: ${OUT_BIN}"
ls -lh "${OUT_BIN}"
echo ""
echo "Запись на SD карту:"
echo "  sudo dd if=${OUT_DIR}/sdcard.img of=/dev/sdX bs=4M conv=fsync status=progress; sync"
echo ""
echo "Или замена только BOOT.BIN в FAT-разделе:"
echo "  sudo mount /dev/sdX1 /mnt && sudo cp ${OUT_BIN} /mnt/ && sudo umount /mnt"
