#!/bin/sh
# 1) Настройка getty на framebuffer-консоли tty1
# 2) Раскладка extlinux.conf и uEnv.txt в BINARIES_DIR для genimage
set -eu

BOARD_DIR="$(dirname "$0")"
TARGET_DIR="$1"

# Getty на виртуальной консоли (framebuffer /dev/tty0 -> tty1 в userspace)
if grep -q '^tty1::' "${TARGET_DIR}/etc/inittab" 2>/dev/null; then
    sed -i 's|^tty1::.*|tty1::respawn:/sbin/getty -L tty1 0 vt100 # HDMI fbcon|' "${TARGET_DIR}/etc/inittab"
else
    echo 'tty1::respawn:/sbin/getty -L tty1 0 vt100 # HDMI fbcon' >> "${TARGET_DIR}/etc/inittab"
fi

install -d -m 0755 "${TARGET_DIR}/boot"
install -m 0644 "${BOARD_DIR}/uEnv.txt" "${TARGET_DIR}/boot/uEnv.txt"

# Buildroot's board/zynq/post-image.sh использует genimage.cfg, который
# ожидает extlinux.conf и uEnv.txt в ${BINARIES_DIR}.
if [ -n "${BINARIES_DIR:-}" ]; then
    install -m 0644 "${BOARD_DIR}/extlinux.conf" "${BINARIES_DIR}/extlinux.conf"
    install -m 0644 "${BOARD_DIR}/uEnv.txt"      "${BINARIES_DIR}/uEnv.txt"
fi
