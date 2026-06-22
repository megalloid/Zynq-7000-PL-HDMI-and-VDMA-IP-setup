# Zynq‑7000 — консоль Linux на HDMI через PL (VDMA + TMDS)

[English](README.md) · **Русский**

Полный воспроизводимый проект: вывод **системной консоли Linux на HDMI‑монитор** для платы **Zynq Mini Rev.B** (`xc7z020clg400-2`, 512 МиБ DDR3) — при том что у Zynq‑7000 **нет видеовыхода** в кремнии. HDMI‑разъём разведён прямо на пины PL, поэтому весь видеотракт (DMA, генератор таймингов, TMDS‑кодер) строится внутри FPGA, а затем «преподносится» ядру Linux.

Результат: плата грузится с microSD, на мониторе видны лог ядра и приглашение `login:`, а USB‑клавиатура работает как локальная консоль — UART‑терминал не нужен.

> Собирается целиком из исходников: bitstream (Vivado) + U‑Boot SPL + ядро Linux + rootfs (Buildroot). Из вендорских инструментов используются только **Vivado** и **bootgen**.

## Содержание

- [Как это работает](#как-это-работает)
- [Распиновка HDMI](#распиновка-hdmi)
- [Структура репозитория](#структура-репозитория)
- [Требования](#требования)
- [Сборка и запуск](#сборка-и-запуск)
- [Ключевые адреса PL](#ключевые-адреса-pl)
- [Включённая периферия](#включённая-периферия)
- [Устранение неполадок](#устранение-неполадок)
- [Полное пошаговое руководство](#полное-пошаговое-руководство)
- [Планы развития](#планы-развития)
- [Связанные проекты](#связанные-проекты)

## Как это работает

Видеоконвейер в PL непрерывно выгружает фреймбуфер из DDR на HDMI‑разъём:

```
Фреймбуфер в DDR @ 0x1E000000 (800×600 RGB888)
   │  чтение по AXI4 через S_AXI_HP0
   ▼
AXI VDMA (MM2S) ──► v_axi4s_vid_out ──► rgb2dvi ──► TMDS ──► монитор
                          ▲                (Digilent)
                          │ тайминги
                        VTC (Video Timing Controller)

клоки: clk_wiz (MMCM) из FCLK_CLK1 (100 МГц) → 40 МГц pixel + 200 МГц serial
```

- Ядро использует **`simple-framebuffer`** (`/dev/fb0`) + **fbcon** для отрисовки консоли в зарезервированную область DDR `0x1E000000`. DRM/видеодрайвер Xilinx не требуется.
- Блоки VDMA и VTC программируются один раз при старте небольшой userspace‑утилитой **`hdmi-init`** (запускается из `S05hdmi-init`): она через `/dev/mem` отображает их регистры и настраивает фиксированный режим 800×600@60.
- Режим фиксирован (без EDID): пиксельный клок 40 МГц, последовательный 200 МГц, оба сняты с одного MMCM (фазовая привязка обязательна для сериализаторов OSERDES в `rgb2dvi`).

## Распиновка HDMI

Из схемы Rev.B — TMDS‑пары идут напрямую с банка 35 PL на разъём:

| Сигнал | Пин (P / N) | IOSTANDARD |
|--------|-------------|------------|
| TMDS Clock | H16 / H17 | TMDS_33 |
| TMDS Data0 (B) | D19 / D20 | TMDS_33 |
| TMDS Data1 (G) | C20 / B20 | TMDS_33 |
| TMDS Data2 (R) | B19 / A20 | TMDS_33 |
| HDMI_OUT_EN (ключ +5 В) | H18 | LVCMOS33 |

## Структура репозитория

```
hdmi_over_pl/
├── docs/
│   ├── article/            # полное пошаговое руководство (части 0–10 + приложения)
│   ├── BUILD_MANUAL.md      # сжатый мануал по сборке
│   └── ARTICLE_OUTLINE.md
├── fpga/
│   ├── scripts/             # Vivado TCL (create_project, build_bitstream), env, fetch IP
│   │   └── xsct/            # extract_xsa.sh, JTAG boot/diag скрипты
│   ├── src/                 # Verilog top + AXI I2C master
│   └── constraints/         # XDC (пины HDMI, LED, кнопки)
├── linux/
│   ├── configs/             # Buildroot defconfig
│   └── external/            # дерево BR2_EXTERNAL: DTS, fragments, overlay, пакет hdmi-init
├── scripts/                 # build_linux.sh, make_boot_bin.sh
└── schematic/               # PDF платы (схема Rev.B + шелкография)
```

Генерируемые каталоги (`linux/output/`, `fpga/vivado/`, `fpga/ip/`, `fpga/xsa_extracted/`, …) и локальная копия Buildroot **намеренно не** отслеживаются — см. [`.gitignore`](.gitignore). Они пересобираются шагами ниже.

## Требования

| Инструмент | Версия | Примечания |
|------------|--------|------------|
| Vivado + Vitis | 2025.2 (подойдёт 2022.2+) | в `/opt/xilinx/2025.2` или задайте `XILINX_VIVADO` |
| Buildroot | 2024.02.7 | скачивается при сборке Linux |
| Пакеты хоста | — | `git`, `wget`, `unzip` + зависимости Buildroot |

Зависимости Buildroot для хоста (Ubuntu/Debian):

```bash
sudo apt install -y build-essential gcc g++ make patch gzip bzip2 unzip bc \
  cpio rsync file wget curl git libncurses-dev libssl-dev python3 python3-setuptools
```

Кросс‑тулчейн собирает сам Buildroot — отдельный ARM gcc не нужен.

## Сборка и запуск

```bash
# 1. FPGA: Digilent IP + Block Design + synth/impl + XSA   (~30–90 мин)
cd fpga/scripts
./build_all.sh

# 2. Извлечь ps7_init + bitstream из XSA                   (секунды)
#    ОБЯЗАТЕЛЬНО до сборки Linux — U-Boot SPL нужен ps7_init_gpl.*,
#    иначе он молча возьмёт настройки ZC702 и зависнет на инициализации DRAM.
./xsct/extract_xsa.sh

# 3. Linux: подложить Buildroot и собрать SPL + ядро + rootfs + sdcard.img
cd ../../linux
wget -nc https://buildroot.org/downloads/buildroot-2024.02.7.tar.gz
tar xf buildroot-2024.02.7.tar.gz
cd ..
./scripts/build_linux.sh                                  # ~1–3 ч в первый раз

# 4. BOOT.BIN = SPL + system.bit + u-boot.img              (секунды)
source /opt/xilinx/2025.2/Vivado/settings64.sh            # для bootgen
./scripts/make_boot_bin.sh

# 5. SD-карта  (дважды проверьте имя устройства!)
lsblk
sudo dd if=linux/output/images/sdcard.img of=/dev/sdX bs=4M conv=fsync status=progress
sudo mount /dev/sdX1 /mnt && sudo cp linux/output/images/BOOT.BIN /mnt/ && sudo umount /mnt
sync
```

Затем выставьте boot mode в **SD**, вставьте карту в слот **TF1**, подключите UART (115200 8N1) + HDMI + USB‑клавиатуру и подайте питание:

```bash
picocom -b 115200 /dev/ttyUSB0     # → zynq-mini-revb login:  (и на мониторе тоже)
```

> Bitstream несёт `BOOT.BIN`; лежащий на FAT‑разделе `boot.bin` из Buildroot — это **только SPL**, его нужно заменить (шаг 5).

## Ключевые адреса PL

Эти смещения зафиксированы в Address Editor Vivado и должны совпадать с Device Tree и `hdmi-init`:

| Блок | Адрес |
|------|-------|
| AXI I2C (опционально, задел под EDID) | `0x43C0_0000` |
| AXI VDMA (регистры MM2S) | `0x43C1_0000` |
| VTC (генератор таймингов) | `0x43C2_0000` |
| Фреймбуфер (резерв в DDR) | `0x1E00_0000` (800×600 RGB888, stride 2400) |

## Включённая периферия

| Устройство | Интерфейс | Примечания |
|------------|-----------|------------|
| DDR3 512 МиБ | PS DDRC | MT41J256M16, шина 16 бит |
| UART1 | MIO 48–49 | отладочная консоль, `ttyPS0` |
| SD0 | MIO 40–45 | слот TF1, `broken-cd` (нет CD/WP) |
| GEM0 + RTL8211E | RGMII, MDIO 52–53 | `rgmii-id`, `xlnx,zynq-gem` первым в `compatible` |
| USB0 + USB3320C | ULPI host | VBUS/сброс PHY через MIO 7/9 (gpio‑hog) |
| QSPI W25Q128 | PS QSPI | флеш 16 МиБ |
| HDMI framebuffer | PL VDMA + simple‑framebuffer | `0x1E000000`, программируется `hdmi-init` |

## Устранение неполадок

Частые проблемы (полный список — в [`docs/article/part-9-troubleshooting.md`](docs/article/part-9-troubleshooting.md)):

- **SPL печатает «Please RESET the board» / виснет** — `ps7_init_gpl.*` не извлечён до сборки U‑Boot. Выполните `extract_xsa.sh`, затем пересоберите U‑Boot (`rm -rf linux/output/build/uboot-custom`).
- **HDMI «No signal»** — проверьте триаду регистров PL на плате:
  `busybox devmem 0x43c20000 32` (VTC CTL → `0x7`), `0x43c10000` (VDMA CR → RUN), `0x43c10004` (VDMA SR, без битов ошибок).
- **Картинка появляется и пропадает** — нет `fclk-enable = <0xf>` в DTS: Linux гасит «неиспользуемый» FCLK_CLK1, питающий видео‑MMCM.
- **Работает через раз** — в Block Design отсутствует обратная связь `vtg_ce → gen_clken`.
- **Ethernet «Could not attach PHY (-22)»** — в `compatible` (DTS) первым должен идти `xlnx,zynq-gem`.

## Полное пошаговое руководство

Полное изложение — от теории (TMDS, тайминги VESA, PS/PL, цепочка загрузки) до каждого шага сборки — находится в [`docs/article/`](docs/article/):

| Часть | Тема |
|-------|------|
| 0 | Введение, цели, карта маршрута |
| 1 | Теория: TMDS/DVI, видеотайминги, Zynq PS+PL, конвейер, framebuffer/fbcon, загрузка |
| 2 | Чтение схемы платы |
| 3 | Vivado: создание дизайна (GUI) |
| 4 | Извлечение `ps7_init` из XSA |
| 5 | Buildroot: U‑Boot, ядро, Device Tree, `hdmi-init`, rootfs |
| 6 | `BOOT.BIN` через bootgen |
| 7 | SD‑карта и первый запуск |
| 8 | Сквозной разбор: путь одного символа |
| 9 | Устранение неполадок |
| 10 | Заключение + приложения |

Сжатая версия — в [`docs/BUILD_MANUAL.md`](docs/BUILD_MANUAL.md).

## Планы развития

Осознанные компромиссы и пути их «взросления» (см. часть 8.4 / часть 10):

- Починить перестановку R↔B (поменять порядок компонент перед `rgb2dvi`, пересобрать bitstream).
- Перевести фреймбуфер на 32 bpp — для лучшей совместимости с X11 и тулкитами.
- Double buffering (3 framestore в VDMA + прерывание vsync — линия IRQ уже разведена).
- Динамические разрешения: EDID по DDC + `axi_dynclk` вместо фиксированного MMCM.
- Полноценный DRM/KMS‑драйвер (CRTC поверх VDMA+VTC, encoder поверх rgb2dvi) → X/Wayland.

## Связанные проекты

- [megalloid/zynq_mini_lessons](https://github.com/megalloid/zynq_mini_lessons) — baremetal‑эксперименты с HDMI на той же плате.
