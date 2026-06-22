#!/bin/sh
# Аналог /usr/bin/hdmi-init на чистом shell + busybox devmem.
# Используется как fallback если C-бинарник не запускается
# (например, libc mismatch при старом rootfs на SD).
#
# Программирует AXI VDMA (MM2S) + VTC под 800x600@60 RGB888
# для simple-framebuffer @ 0x1e000000.

set -e
DM="busybox devmem"

VDMA=0x43c10000
VTC=0x43c20000
FB=0x1e000000

# --- VTC: reset + timings + enable -----------------------------------------
$DM $(printf 0x%x $((VTC + 0x000))) w 0x80000000   # SW reset
$DM $(printf 0x%x $((VTC + 0x000))) w 0x00000000
# 800x600@60 timings (DMT) — те же что в Vivado IP config и в XSCT тесте
$DM $(printf 0x%x $((VTC + 0x060))) w 0x02580320   # GASIZE (VAct=600<<16 | HAct=800)
$DM $(printf 0x%x $((VTC + 0x06C))) w 0x0000007C   # GPOL: ActiveVid+HSync+VSync pol high
$DM $(printf 0x%x $((VTC + 0x070))) w 0x00000420   # GHSIZE 1056
$DM $(printf 0x%x $((VTC + 0x074))) w 0x00000274   # GVSIZE 628
$DM $(printf 0x%x $((VTC + 0x078))) w 0x03C80348   # GHSYNC HEnd=968<<16 | HStart=840
$DM $(printf 0x%x $((VTC + 0x07C))) w 0x00000000   # GVBHOFF
$DM $(printf 0x%x $((VTC + 0x080))) w 0x025D0259   # GVSYNC VEnd=605<<16 | VStart=601
$DM $(printf 0x%x $((VTC + 0x084))) w 0x00000000   # GVSHOFF
$DM $(printf 0x%x $((VTC + 0x000))) w 0x00000007   # CTL: SW + RU + GE

echo "  VTC CTL    = $($DM $(printf 0x%x $((VTC + 0x000))) 32)"
echo "  VTC GTSTAT = $($DM $(printf 0x%x $((VTC + 0x064))) 32)"

# --- VDMA MM2S: reset + program + start -----------------------------------
$DM $(printf 0x%x $((VDMA + 0x00))) w 0x00000004   # Reset
# busybox sleep не понимает 0.1; ms-задержки нам не нужны — следующая
# запись прокатит после нескольких CPU тактов.
$DM $(printf 0x%x $((VDMA + 0x28))) w 0x00000000   # PARKPTR = 0
$DM $(printf 0x%x $((VDMA + 0x5C))) w $FB          # FRMBUF = 0x1e000000
$DM $(printf 0x%x $((VDMA + 0x58))) w 0x00000960   # STRIDE = 2400
$DM $(printf 0x%x $((VDMA + 0x54))) w 0x00000960   # HSIZE  = 2400
$DM $(printf 0x%x $((VDMA + 0x00))) w 0x00000001   # CR: RUN
$DM $(printf 0x%x $((VDMA + 0x50))) w 0x00000258   # VSIZE = 600 → запуск transfer

echo "  VDMA CR = $($DM $(printf 0x%x $((VDMA + 0x00))) 32)"
echo "  VDMA SR = $($DM $(printf 0x%x $((VDMA + 0x04))) 32)"
echo "hdmi-init.sh: OK"
