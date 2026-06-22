# Zynq‑7000 — Linux console on HDMI via PL (VDMA + TMDS)

**English** · [Русский](README-RU.md)

A complete, reproducible project that brings up a **Linux system console on an HDMI monitor** for the **Zynq Mini Rev.B** board (`xc7z020clg400-2`, 512 MiB DDR3) — even though the Zynq‑7000 has **no video output** in silicon. The HDMI connector is wired straight to PL pins, so the whole video path (DMA, timing generator, TMDS encoder) is built inside the FPGA and then made usable by Linux.

The result: the board boots from a microSD card, the kernel log and a `login:` prompt appear on the monitor, and a USB keyboard works as a local console — no UART terminal required.

> Built entirely from source: bitstream (Vivado) + U‑Boot SPL + Linux kernel + rootfs (Buildroot). The only vendor tools used are **Vivado** and **bootgen**.

## Table of contents

- [How it works](#how-it-works)
- [HDMI pinout](#hdmi-pinout)
- [Repository layout](#repository-layout)
- [Prerequisites](#prerequisites)
- [Build & run](#build--run)
- [Key PL addresses](#key-pl-addresses)
- [Enabled peripherals](#enabled-peripherals)
- [Troubleshooting](#troubleshooting)
- [Full step‑by‑step guide](#full-step-by-step-guide)
- [Roadmap](#roadmap)
- [Related projects](#related-projects)

## How it works

The PL video pipeline streams a framebuffer out of DDR to the HDMI connector:

```
DDR framebuffer @ 0x1E000000 (800×600 RGB888)
   │  AXI4 read via S_AXI_HP0
   ▼
AXI VDMA (MM2S) ──► v_axi4s_vid_out ──► rgb2dvi ──► TMDS ──► monitor
                          ▲                (Digilent)
                          │ timing
                        VTC (Video Timing Controller)

clocks: clk_wiz (MMCM) from FCLK_CLK1 (100 MHz) → 40 MHz pixel + 200 MHz serial
```

- The kernel uses **`simple-framebuffer`** (`/dev/fb0`) + **fbcon** to draw the console into reserved DDR at `0x1E000000`. No DRM/Xilinx video driver is required.
- The VDMA and VTC blocks are programmed once at boot by a small userspace utility, **`hdmi-init`** (run from `S05hdmi-init`), which `mmap`s their registers via `/dev/mem` and sets up the fixed 800×600@60 mode.
- The mode is fixed (no EDID): pixel clock 40 MHz, serial clock 200 MHz, both derived from a single MMCM so they stay phase‑aligned (required by the OSERDES serializers in `rgb2dvi`).

## HDMI pinout

From the Rev.B schematic — TMDS pairs go directly from PL bank 35 to the connector:

| Signal | Pin (P / N) | IOSTANDARD |
|--------|-------------|------------|
| TMDS Clock | H16 / H17 | TMDS_33 |
| TMDS Data0 (B) | D19 / D20 | TMDS_33 |
| TMDS Data1 (G) | C20 / B20 | TMDS_33 |
| TMDS Data2 (R) | B19 / A20 | TMDS_33 |
| HDMI_OUT_EN (+5 V key) | H18 | LVCMOS33 |

## Repository layout

```
hdmi_over_pl/
├── docs/
│   ├── article/            # full step-by-step write-up (parts 0–10 + appendices)
│   ├── BUILD_MANUAL.md      # condensed build manual
│   └── ARTICLE_OUTLINE.md
├── fpga/
│   ├── scripts/             # Vivado TCL (create_project, build_bitstream), env, fetch IP
│   │   └── xsct/            # extract_xsa.sh, JTAG boot/diag scripts
│   ├── src/                 # Verilog top + AXI I2C master
│   └── constraints/         # XDC (HDMI pins, LEDs, keys)
├── linux/
│   ├── configs/             # Buildroot defconfig
│   └── external/            # BR2_EXTERNAL tree: DTS, fragments, overlay, hdmi-init pkg
├── scripts/                 # build_linux.sh, make_boot_bin.sh
└── schematic/               # board PDFs (Rev.B schematic + silkscreen)
```

Generated trees (`linux/output/`, `fpga/vivado/`, `fpga/ip/`, `fpga/xsa_extracted/`, …) and the local Buildroot checkout are intentionally **not** tracked — see [`.gitignore`](.gitignore). Rebuild them with the steps below.

## Prerequisites

| Tool | Version | Notes |
|------|---------|-------|
| Vivado + Vitis | 2025.2 (2022.2+ works) | in `/opt/xilinx/2025.2`, or set `XILINX_VIVADO` |
| Buildroot | 2024.02.7 | downloaded during the Linux build |
| Host packages | — | `git`, `wget`, `unzip`, plus Buildroot deps |

Buildroot host dependencies (Ubuntu/Debian):

```bash
sudo apt install -y build-essential gcc g++ make patch gzip bzip2 unzip bc \
  cpio rsync file wget curl git libncurses-dev libssl-dev python3 python3-setuptools
```

The cross toolchain is built by Buildroot — no separate ARM gcc needed.

## Build & run

```bash
# 1. FPGA: Digilent IP + Block Design + synth/impl + XSA   (~30–90 min)
cd fpga/scripts
./build_all.sh

# 2. Extract ps7_init + bitstream from the XSA             (seconds)
#    REQUIRED before the Linux build — U-Boot SPL needs ps7_init_gpl.*
#    or it silently falls back to ZC702 settings and hangs on DRAM init.
./xsct/extract_xsa.sh

# 3. Linux: provide Buildroot, then build SPL + kernel + rootfs + sdcard.img
cd ../../linux
wget -nc https://buildroot.org/downloads/buildroot-2024.02.7.tar.gz
tar xf buildroot-2024.02.7.tar.gz
cd ..
./scripts/build_linux.sh                                  # ~1–3 h first time

# 4. BOOT.BIN = SPL + system.bit + u-boot.img              (seconds)
source /opt/xilinx/2025.2/Vivado/settings64.sh            # for bootgen
./scripts/make_boot_bin.sh

# 5. SD card  (check the device name twice!)
lsblk
sudo dd if=linux/output/images/sdcard.img of=/dev/sdX bs=4M conv=fsync status=progress
sudo mount /dev/sdX1 /mnt && sudo cp linux/output/images/BOOT.BIN /mnt/ && sudo umount /mnt
sync
```

Then set boot mode to **SD**, insert the card into **TF1**, connect UART (115200 8N1) + HDMI + USB keyboard, and power on:

```bash
picocom -b 115200 /dev/ttyUSB0     # → zynq-mini-revb login:  (also on the monitor)
```

> `BOOT.BIN` carries the bitstream; the Buildroot `boot.bin` on the FAT partition is **SPL only** and must be replaced (step 5).

## Key PL addresses

These offsets are fixed in the Vivado Address Editor and must match the Device Tree and `hdmi-init`:

| Block | Address |
|-------|---------|
| AXI I2C (optional, EDID groundwork) | `0x43C0_0000` |
| AXI VDMA (MM2S registers) | `0x43C1_0000` |
| VTC (timing generator) | `0x43C2_0000` |
| Framebuffer (reserved DDR) | `0x1E00_0000` (800×600 RGB888, stride 2400) |

## Enabled peripherals

| Device | Interface | Notes |
|--------|-----------|-------|
| DDR3 512 MiB | PS DDRC | MT41J256M16, 16‑bit bus |
| UART1 | MIO 48–49 | debug console, `ttyPS0` |
| SD0 | MIO 40–45 | TF1 slot, `broken-cd` (no CD/WP) |
| GEM0 + RTL8211E | RGMII, MDIO 52–53 | `rgmii-id`, `xlnx,zynq-gem` first in `compatible` |
| USB0 + USB3320C | ULPI host | VBUS/PHY‑reset via MIO 7/9 (gpio‑hog) |
| QSPI W25Q128 | PS QSPI | 16 MiB flash |
| HDMI framebuffer | PL VDMA + simple‑framebuffer | `0x1E000000`, programmed by `hdmi-init` |

## Troubleshooting

Common failure modes (full list in [`docs/article/part-9-troubleshooting.md`](docs/article/part-9-troubleshooting.md)):

- **SPL prints "Please RESET the board" / hangs** — `ps7_init_gpl.*` not extracted before the U‑Boot build. Run `extract_xsa.sh`, then rebuild U‑Boot (`rm -rf linux/output/build/uboot-custom`).
- **HDMI "No signal"** — check the PL register triad on the board:
  `busybox devmem 0x43c20000 32` (VTC CTL → `0x7`), `0x43c10000` (VDMA CR → RUN), `0x43c10004` (VDMA SR, no error bits).
- **Picture appears then disappears** — missing `fclk-enable = <0xf>` in DTS: Linux gates the "unused" FCLK_CLK1 that feeds the video MMCM.
- **Works intermittently** — the `vtg_ce → gen_clken` feedback is missing in the Block Design.
- **Ethernet "Could not attach PHY (-22)"** — `compatible` in DTS must list `xlnx,zynq-gem` first.

## Full step‑by‑step guide

The complete narrative — from theory (TMDS, VESA timings, PS/PL, boot chain) to every build step — lives in [`docs/article/`](docs/article/):

| Part | Topic |
|------|-------|
| 0 | Introduction, goals, route map |
| 1 | Theory: TMDS/DVI, video timings, Zynq PS+PL, the pipeline, framebuffer/fbcon, boot chain |
| 2 | Reading the board schematic |
| 3 | Vivado: building the design (GUI) |
| 4 | Extracting `ps7_init` from the XSA |
| 5 | Buildroot: U‑Boot, kernel, Device Tree, `hdmi-init`, rootfs |
| 6 | `BOOT.BIN` with bootgen |
| 7 | SD card & first boot |
| 8 | End‑to‑end: the path of one character |
| 9 | Troubleshooting |
| 10 | Conclusion + appendices |

A condensed version is in [`docs/BUILD_MANUAL.md`](docs/BUILD_MANUAL.md).

## Roadmap

Conscious trade‑offs and how to level them up (see part 8.4 / part 10):

- Fix the R↔B swap (reorder components before `rgb2dvi`, rebuild bitstream).
- Switch the framebuffer to 32 bpp for better X11 / toolkit compatibility.
- Double buffering (3 VDMA framestores + vsync IRQ — the IRQ line is already wired).
- Dynamic resolutions: EDID over DDC + `axi_dynclk` instead of the fixed MMCM.
- A proper DRM/KMS driver (CRTC over VDMA+VTC, encoder over rgb2dvi) → X/Wayland.

## Related projects

- [megalloid/zynq_mini_lessons](https://github.com/megalloid/zynq_mini_lessons) — baremetal HDMI experiments on the same board.
