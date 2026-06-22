# Полный мануал: Zynq Mini Rev.B — HDMI-консоль Linux

Пошаговая сборка **с нуля** проекта `hdmi_over_pl`: Vivado (bitstream) → Buildroot (kernel, U-Boot, rootfs) → `sdcard.img` → загрузка с SD.

Цель: системная консоль Linux на **HDMI** (PL pipeline: VDMA + VTC + rgb2dvi), UART для отладки, Ethernet, USB-клавиатура.

Плата: **Zynq Mini Rev.B**, `xc7z020clg400-2`, 512 MiB DDR3.

---

## 0. Что понадобится

### Аппаратура

| Компонент | Назначение |
|-----------|------------|
| Zynq Mini Rev.B | Целевая плата |
| SD-карта (≥ 512 MiB) | Загрузка Linux |
| USB-UART кабель (Type-C, UART) | Консоль `ttyPS0`, 115200 8N1 |
| HDMI-монитор | Консоль `tty0` / fbcon |
| USB-клавиатура (опционально) | Ввод на HDMI |
| Ethernet (опционально) | SSH, scp |

### ПО на хосте (Linux x86_64)

| Компонент | Версия / путь |
|-----------|---------------|
| **Vivado + Vitis** | 2025.2 в `/opt/xilinx/2025.2` (или задайте `XILINX_VIVADO`, `XILINX_ROOT`) |
| **Buildroot** | 2024.02.7 (скачивается в проект, см. шаг 3.1) |
| **Git, wget, unzip** | Для Digilent IP и tarball-ов |
| **Пакеты Buildroot** | см. ниже |

Установка зависимостей Buildroot (Ubuntu/Debian):

```bash
sudo apt update
sudo apt install -y \
  build-essential gcc g++ make patch gzip bzip2 unzip bc \
  cpio rsync file wget curl git \
  libncurses-dev libssl-dev \
  python3 python3-setuptools \
  rsync bc cpio
```

> **Важно:** весь firmware (bitstream, SPL, U-Boot, kernel, rootfs) собирается **из исходников** внутри проекта. Не нужны готовые `uImage`, `BOOT.BIN` и т.п. «снаружи» — только установленный Vivado и исходники проекта.

---

## 1. Структура проекта

```
hdmi_over_pl/
├── schematic/              # PDF схемы Rev.B
├── fpga/
│   ├── scripts/            # Vivado TCL, XSCT, fetch IP
│   ├── constraints/        # XDC (HDMI pins)
│   ├── src/                # Verilog top + I2C master
│   ├── ip/repo/            # Digilent IP (git clone)
│   ├── vivado/             # Vivado project (генерируется)
│   ├── xsa_extracted/      # ps7_init, system.bit (из XSA)
│   └── zynq_mini_hdmi.xsa  # Hardware platform
├── linux/
│   ├── buildroot-2024.02.7/  # Buildroot (tarball или symlink)
│   ├── external/           # BR2_EXTERNAL: DTS, defconfig, пакеты
│   ├── configs/            # defconfig
│   └── output/             # Артефакты сборки (images/)
├── scripts/
│   ├── build_linux.sh      # Сборка Buildroot
│   └── make_boot_bin.sh    # BOOT.BIN = SPL + bit + U-Boot
└── docs/
    └── BUILD_MANUAL.md     # этот файл
```

### Ключевые адреса PL (Device Tree / hdmi-init)

| Блок | AXI-адрес |
|------|-----------|
| AXI I2C (PL) | `0x43C00000` |
| AXI VDMA | `0x43C10000` |
| VTC | `0x43C20000` |
| Framebuffer (DDR) | `0x1E000000` (800×600 RGB888) |

### HDMI pins (из schematic)

| Сигнал | Pin |
|--------|-----|
| HDMI_CLK_P/N | H16 / H17 |
| HDMI_DATA0_P/N | D19 / D20 |
| HDMI_DATA1_P/N | C20 / B20 |
| HDMI_DATA2_P/N | B19 / A20 |
| HDMI_OUT_EN | H18 |

---

## 2. FPGA: Vivado → bitstream → XSA

### 2.1. Подготовка окружения Vivado

```bash
cd /path/to/hdmi_over_pl
. fpga/scripts/env.sh
# или: export XILINX_VIVADO=/opt/xilinx/2025.2/Vivado
```

### 2.2. Digilent IP (rgb2dvi, axi_dynclk)

```bash
cd fpga/scripts
./fetch_digilent_ip.sh
```

Клонирует `https://github.com/Digilent/vivado-library.git` в `fpga/ip/repo/vivado-library/`.

### 2.3. Полная сборка FPGA (рекомендуется)

```bash
cd fpga/scripts
./build_all.sh
```

Это выполняет по порядку:
1. `fetch_digilent_ip.sh`
2. `create_project.tcl` — Block Design (PS7 + VDMA + VTC + rgb2dvi + clk_wiz)
3. `build_bitstream.tcl` — synth + impl + `write_hw_platform`

**Результат:** `fpga/zynq_mini_hdmi.xsa`

Время: ~30–90 минут (зависит от CPU).

### 2.4. Пошаговая сборка (если нужен контроль)

```bash
cd fpga/scripts
./fetch_digilent_ip.sh
./run_vivado.sh -mode batch -source create_project.tcl
./run_vivado.sh -mode batch -source build_bitstream.tcl
```

### 2.5. Распаковка XSA (ps7_init для U-Boot SPL)

**Обязательно** перед сборкой Linux:

```bash
cd fpga/scripts/xsct
./extract_xsa.sh
```

Создаёт `fpga/xsa_extracted/`:
- `system.bit` — bitstream
- `ps7_init.tcl`, `ps7_init_gpl.c/h` — инициализация PS/DDR для SPL

> Без `ps7_init_gpl.*` U-Boot SPL использует fallback для ZC702 и **не поднимет DDR** на вашей плате.

### 2.6. Проверка FPGA

```bash
ls -lh fpga/zynq_mini_hdmi.xsa
ls -lh fpga/xsa_extracted/system.bit fpga/xsa_extracted/ps7_init_gpl.c
```

---

## 3. Linux: Buildroot → kernel + U-Boot + rootfs

### 3.1. Установка Buildroot (без внешних symlink)

Если `linux/buildroot-2024.02.7` ещё нет:

```bash
cd hdmi_over_pl/linux
wget https://buildroot.org/downloads/buildroot-2024.02.7.tar.gz
tar xf buildroot-2024.02.7.tar.gz
# каталог: linux/buildroot-2024.02.7/
```

> Альтернатива: symlink на другой проект (`zynq_mini_oled`) — **не рекомендуется** для автономной сборки.

### 3.2. Сборка

```bash
cd /path/to/hdmi_over_pl
./scripts/build_linux.sh
```

Скрипт:
1. Применяет defconfig `linux/configs/zynq_mini_revb_hdmi_defconfig`
2. Скачивает tarball-ы **Xilinx linux-xlnx** и **u-boot-xlnx** (при первой сборке)
3. Копирует `ps7_init_gpl.*` из `fpga/xsa_extracted/` в U-Boot (хук `external.mk`)
4. Собирает kernel, U-Boot SPL, rootfs
5. Формирует `sdcard.img` через genimage

Первая сборка: **1–3 часа** (скачивание + компиляция). Повторная — быстрее.

Параллелизм:

```bash
JOBS=16 ./scripts/build_linux.sh
```

### 3.3. Артефакты после сборки

```
linux/output/images/
├── uImage                  # Linux kernel
├── zynq-mini-revb.dtb      # Device Tree
├── system.dtb              # symlink → zynq-mini-revb.dtb
├── u-boot.img              # U-Boot proper
├── boot.bin                # SPL (без bitstream!)
├── rootfs.ext4             # корневая ФС
├── boot.vfat               # FAT-образ загрузочного раздела
├── sdcard.img              # полный образ SD-карты
├── extlinux.conf
└── uEnv.txt
```

### 3.4. Что входит в rootfs (автоматически)

| Компонент | Источник |
|-----------|----------|
| `hdmi-init` (C) | `linux/external/package/hdmi-init/` |
| `hdmi-init.sh` (fallback) | `rootfs_overlay/usr/bin/` |
| `S05hdmi-init` | init: VDMA+VTC → HDMI |
| `S04usb-gpio` | init: MIO7/MIO9 → USB VBUS |
| `getty tty1` | post-build.sh → `/etc/inittab` |
| `getty ttyPS0` | UART консоль |

---

## 4. BOOT.BIN (SPL + bitstream + U-Boot)

`genimage` кладёт на FAT **только SPL** (`boot.bin`). Для Zynq нужен **BOOT.BIN** с прошитым bitstream.

```bash
cd /path/to/hdmi_over_pl
source /opt/xilinx/2025.2/Vivado/settings64.sh   # bootgen
./scripts/make_boot_bin.sh
```

**Результат:** `linux/output/images/BOOT.BIN` (~5 MiB)

Состав (BIF):
```
[bootloader] u-boot-spl (ELF)
             system.bit
             u-boot.img
```

---

## 5. Запись SD-карты

### 5.1. Определить устройство

```bash
lsblk
# SD-карта обычно /dev/sdb или /dev/mmcblk0
# ВНИМАНИЕ: проверьте дважды — dd уничтожит данные на диске!
```

### 5.2. Записать полный образ

```bash
sudo umount /dev/sdX* 2>/dev/null
sudo dd if=linux/output/images/sdcard.img \
        of=/dev/sdX bs=4M conv=fsync status=progress
sync
```

### 5.3. Заменить boot.bin на BOOT.BIN

```bash
sudo mount /dev/sdX1 /mnt
sudo cp linux/output/images/BOOT.BIN /mnt/
# boot.bin (SPL-only) можно удалить или оставить — загрузчик ищет BOOT.BIN
sudo umount /mnt
sync
```

### 5.4. Содержимое FAT-раздела (p1)

| Файл | Назначение |
|------|------------|
| `BOOT.BIN` | SPL + bitstream + U-Boot |
| `uImage` | Ядро Linux |
| `zynq-mini-revb.dtb` или `system.dtb` | Device Tree |
| `extlinux.conf` | Конфиг extlinux (опционально) |
| `uEnv.txt` | Переменные U-Boot |

---

## 6. Загрузка платы

### 6.1. Boot mode (переключатель SW1)

| Режим | MIO4/MIO5 | Назначение |
|-------|-----------|------------|
| SD (TF1) | `11` | **Загрузка с SD** (основной режим) |
| QSPI | `10` | Загрузка с QSPI Flash |
| JTAG | — | Отладка через XSCT |

Вставьте SD в разъём **TF1** (master), выставьте boot mode **SD**.

### 6.2. Подключение

1. **USB-UART** (Type-C UART) → хост, `115200 8N1`
2. **HDMI** → монитор
3. **USB host** → клавиатура (в host-порт платы)
4. **Ethernet** → сеть (DHCP)
5. Питание

### 6.3. Ожидаемая последовательность загрузки

```
U-Boot SPL ...
U-Boot 2023.01 ...
ZYNQ MINI Rev B ...
Starting kernel ...
[    0.000000] Booting Linux ...
Starting HDMI pipeline: OK
Starting usb-gpio-init: OK
...
zynq-mini-revb login:
```

- **UART** (`ttyPS0`): весь лог + login
- **HDMI** (`tty0`/`tty1`): fbcon + login после `hdmi-init`

---

## 7. Проверка после загрузки

На плате (UART или SSH):

```sh
# Framebuffer
cat /proc/fb
# → 0 simple

# HDMI pipeline
busybox devmem 0x43c20000 32   # VTC CTL → 0x7
busybox devmem 0x43c10000 32   # VDMA CR → 0x10001

# USB клавиатура
ls /dev/input/
dmesg | grep -i usb

# Ethernet
ifconfig eth0

# Тест вывода на HDMI
echo "Hello HDMI" > /dev/tty1
```

---

## 8. Отладка через JTAG (без SD)

Для разработки можно грузить образы через XSCT:

```bash
cd fpga/scripts
./run_xsct.sh xsct/boot_uboot.tcl
```

Скрипт:
1. `ps7_init` + прошивка bitstream
2. Загрузка `uImage` @ `0x03000000`, DTB @ `0x02A00000`
3. Запуск U-Boot → autoboot → Linux

UART: `picocom -b 115200 /dev/ttyUSB0`

---

## 9. Полный цикл пересборки (шпаргалка)

После изменения **FPGA**:

```bash
cd fpga/scripts
./build_all.sh
./xsct/extract_xsa.sh
cd ../..
./scripts/build_linux.sh
source /opt/xilinx/2025.2/Vivado/settings64.sh
./scripts/make_boot_bin.sh
# перепрошить SD (шаг 5)
```

После изменения **только Linux/DTS/rootfs**:

```bash
./scripts/build_linux.sh
# если менялся только rootfs — достаточно dd sdcard.img
# если kernel/dtb — обновить FAT или перезаписать sdcard.img
```

После изменения **только bitstream** (без PS config):

```bash
cd fpga/scripts && ./run_vivado.sh -mode batch -source build_bitstream.tcl
./xsct/extract_xsa.sh
cd ../.. && ./scripts/make_boot_bin.sh
# скопировать BOOT.BIN на FAT
```

---

## 10. Устранение неполадок

### HDMI: «No signal»

1. Проверить `S05hdmi-init`: `sh -x /etc/init.d/S05hdmi-init start`
2. VTC CTL = `0x00000007`, VDMA CR = `0x00010001`
3. Вручную: `/usr/bin/hdmi-init.sh`
4. fbcon: `echo 1 > /sys/class/vtconsole/vtcon1/bind`

### USB-клавиатура не работает

1. `dmesg | grep usb` — должно быть `usb 1-1: new ... device`
2. GPIO VBUS: MIO7 (PHY reset), MIO9 (VBUS EN) — `S04usb-gpio`
3. `/usr/bin/usb-gpio-init.sh`

### U-Boot SPL: «Please RESET the board»

- Не выполнен `extract_xsa.sh` до сборки U-Boot
- Пересобрать: `./scripts/build_linux.sh` после extract

### `hdmi-init: not found` (exit 127)

- Старый rootfs на SD (hardfloat/softfloat mismatch)
- Перепрошить `sdcard.img` целиком

### Ethernet: «Could not attach PHY»

- Bitstream/PS7 должен включать MDIO (MIO 52–53)
- Пересобрать FPGA + `extract_xsa` + Linux

---

## 11. Зависимости между шагами (граф)

```
fetch_digilent_ip ──► create_project ──► build_bitstream ──► zynq_mini_hdmi.xsa
                                                                    │
                                                                    ▼
                                                          extract_xsa.sh
                                                                    │
                    ┌───────────────────────────────────────────────┘
                    ▼
            build_linux.sh ──► uImage, dtb, u-boot.img, rootfs.ext4, sdcard.img
                    │
                    ▼
            make_boot_bin.sh ──► BOOT.BIN
                    │
                    ▼
            dd sdcard.img + cp BOOT.BIN ──► SD card ──► Boot
```

---

## 12. Конфигурационные файлы (справочник)

| Файл | Назначение |
|------|------------|
| `linux/configs/zynq_mini_revb_hdmi_defconfig` | Buildroot defconfig |
| `linux/external/dts/zynq-mini-revb.dts` | Device Tree |
| `linux/external/board/zynq_mini_revb/linux.fragment` | Kernel config |
| `linux/external/board/zynq_mini_revb/uboot.fragment` | U-Boot config |
| `fpga/scripts/ps7_config.tcl` | PS7 (Ethernet MDIO, USB, SD, UART) |
| `fpga/constraints/zynq_mini_revb_hdmi.xdc` | Pin constraints |

---

## 13. Минимальный чеклист «с нуля до SD»

- [ ] Vivado 2025.2 установлен
- [ ] Buildroot 2024.02.7 распакован в `linux/`
- [ ] `fpga/scripts/build_all.sh` — OK, есть `.xsa`
- [ ] `fpga/scripts/xsct/extract_xsa.sh` — OK, есть `ps7_init_gpl.c`
- [ ] `./scripts/build_linux.sh` — OK, есть `sdcard.img`
- [ ] `./scripts/make_boot_bin.sh` — OK, есть `BOOT.BIN`
- [ ] `dd sdcard.img` + `cp BOOT.BIN` на FAT
- [ ] Boot mode = SD, питание, HDMI + UART
