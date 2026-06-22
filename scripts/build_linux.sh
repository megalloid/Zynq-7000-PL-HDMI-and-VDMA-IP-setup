#!/usr/bin/env bash
# Сборка Buildroot для ZYNQ MINI Rev.B (HDMI console)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BR_DIR="${ROOT}/linux/buildroot-2024.02.7"
EXT_DIR="${ROOT}/linux/external"
OUT_DIR="${ROOT}/linux/output"
DEFCONFIG="${ROOT}/linux/configs/zynq_mini_revb_hdmi_defconfig"
JOBS="${JOBS:-$(nproc)}"

if [[ ! -d "${BR_DIR}" ]]; then
    echo "Buildroot not found at ${BR_DIR}"
    echo "Symlink: ln -s ../zynq_mini_oled/linux/buildroot-2024.02.7 ${BR_DIR}"
    exit 1
fi

export BR2_EXTERNAL="${EXT_DIR}"
make -C "${BR_DIR}" O="${OUT_DIR}" BR2_EXTERNAL="${EXT_DIR}" "BR2_DEFCONFIG=${DEFCONFIG}" defconfig
make -C "${BR_DIR}" O="${OUT_DIR}" BR2_EXTERNAL="${EXT_DIR}" -j"${JOBS}"

echo ""
echo "Artifacts:"
echo "  ${OUT_DIR}/images/uImage"
echo "  ${OUT_DIR}/images/zynq-mini-revb.dtb"
echo "  ${OUT_DIR}/images/rootfs.ext4"
echo "  ${OUT_DIR}/images/spl/boot.bin  (merge with bitstream -> BOOT.BIN)"
