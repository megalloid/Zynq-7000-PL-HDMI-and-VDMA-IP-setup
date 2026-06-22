# Часть 10. Заключение

## Что получилось

Мы начали с платы, у которой HDMI-разъём висел на голых пинах FPGA, и закончили компьютером, который грузит Linux и встречает пользователя приглашением `login:` на мониторе. По дороге был построен полный вертикальный срез embedded-стека:

- **прочитана схема** и из неё выведены все constraints и конфигурация процессорной системы;
- **собран видеоконвейер в FPGA** — DMA, генератор таймингов, TMDS-кодер, три клоковых домена;
- **наведён мост** между мирами Vivado и U-Boot — ps7_init;
- **собрана система в Buildroot** — загрузчик с SPL, ядро linux-xlnx, rootfs;
- **написана прослойка** между ядром и самодельным железом — Device Tree с simple-framebuffer и 260 строк userspace-инициализации;
- **упакован BOOT.BIN** и пройдена загрузка с разбором каждого этапа.

Отдельное удовольствие — посмотреть, *сколько* собственного кода потребовала задача. За вычетом генерируемого и скачиваемого: ~250 строк TCL на весь FPGA-дизайн, ~90 строк Verilog (top-модуль), ~200 строк DTS, ~150 строк конфигов Buildroot и фрагментов, ~260 строк C и ~100 строк shell. **Меньше тысячи строк** — всё остальное сделали правильно выбранные готовые блоки: IP-ядра, Buildroot, ядро Linux. Искусство встраиваемой разработки — в основном искусство правильной стыковки чужого кода, и эта статья по сути была учебником стыковки.

## Чему научились

Если выпарить главное из десяти глав:

1. **Слоистость — это инструмент.** Система спроектирована так, что каждый слой проверяется отдельно (часть 9.0) и заменяется отдельно (часть 8.4). Это не случайность, а результат явных границ: память как интерфейс, Device Tree как контракт, адреса как договорённость.
2. **Согласованность дороже кода.** Почти все настоящие баги проекта — не ошибки в логике, а расхождения одного числа в двух местах: адрес, stride, порядок строк compatible, напряжение банка. Отсюда же главный приём профилактики: одна таблица — много потребителей (тайминги из части 1.2 мы переиспользовали четырежды).
3. **Загрузка — это эстафета, и каждое звено можно потрогать.** BootROM, SPL, ps7_init, U-Boot, ядро, init — после этой статьи ни одно из этих слов не должно быть магией.
4. **«Невидимые» стыки — самые опасные.** Молчаливый fallback ps7_init, гашение «неиспользуемых» FCLK, незапущенный PRE_BUILD-хук — все главные грабли были там, где система *не сообщает* об ошибке.

## Куда развивать

Список из ретроспективы (часть 8.4) — в порядке возрастания амбиций:

| Уровень | Задача | Что потребуется |
|---------|--------|-----------------|
| ✦ | починить R↔B swap | поменять подключение компонент в BD, пересобрать bitstream |
| ✦ | убрать отладочные bootargs, ускорить загрузку | правка DTS/uEnv |
| ✦✦ | double buffering | 3 framestores в VDMA + обработка vsync-IRQ |
| ✦✦ | другие фиксированные разрешения (720p) | новая таблица таймингов + пересчёт MMCM (помним про потолок OSERDES из 1.1) |
| ✦✦✦ | динамические режимы: EDID + axi_dynclk | I²C к DDC (если разведён), таблицы DMT, перепрограммирование клока на лету |
| ✦✦✦ | честный DRM/KMS-драйвер | модуль ядра: CRTC поверх VDMA+VTC, encoder поверх rgb2dvi; X/Wayland в награду |
| ✦✦✦✦ | звук: от DVI к настоящему HDMI | data islands, TERC4, пакетизация — отдельная статья размером с эту |

И ортогональное направление: перенести всё на **другую плату** (Zybo, Arty Z7, PYNQ) — лучший способ проверить, что вы поняли метод, а не запомнили команды. По нашим прикидкам, изменения уложатся в XDC, конфигурацию PS7 и пару строк DTS.

## Ссылки

**Проект:**
- Репозиторий статьи: `hdmi_over_pl` — все скрипты, конфиги и исходники глав *(ссылка при публикации)*
- [megalloid/zynq_mini_lessons](https://github.com/megalloid/zynq_mini_lessons) — baremetal-эксперименты с HDMI на той же плате, предтеча проекта

**Документация Xilinx/AMD (вся — бесплатно на docs.amd.com):**
- **UG585** — Zynq-7000 TRM: библия PS; главы Boot and Configuration, DDR Memory Controller, переписка с которой составила часть 1.6
- **PG020** — AXI VDMA: регистры из частей 5.7 и приложения B
- **PG016** — Video Timing Controller
- **PG044** — AXI4-Stream to Video Out (там же — спецификация AXI4-Stream Video)
- **UG933** — 7 Series SelectIO: TMDS_33, OSERDESE2

**Прочее:**
- [Digilent vivado-library](https://github.com/Digilent/vivado-library) — rgb2dvi и axi_dynclk, исходники открыты и читабельны: лучший способ доучить TMDS — прочитать `rgb2dvi.vhd`
- [Buildroot manual](https://buildroot.org/downloads/manual/manual.html) — особенно главы про BR2_EXTERNAL и generic-package
- VESA DMT — таблицы таймингов всех стандартных режимов

Спасибо, что дочитали. Если по мотивам статьи у вас на столе загорелся монитор — день прожит не зря.

---
---

# Приложения

## Приложение A. Распиновка HDMI и полный XDC

| Сигнал | Пин (P/N) | Банк | IOSTANDARD |
|--------|-----------|------|------------|
| TMDS Clock | H16 / H17 | 35 | TMDS_33 |
| TMDS Data0 (B) | D19 / D20 | 35 | TMDS_33 |
| TMDS Data1 (G) | C20 / B20 | 35 | TMDS_33 |
| TMDS Data2 (R) | B19 / A20 | 35 | TMDS_33 |
| HDMI_OUT_EN (+5V key) | H18 | 35 | LVCMOS33 |

Полный constraints-файл (`fpga/constraints/zynq_mini_revb_hdmi.xdc`), включая необязательную обвязку платы:

```tcl
# --- HDMI TMDS (bank 35) ---
set_property -dict {PACKAGE_PIN H16 IOSTANDARD TMDS_33} [get_ports hdmi_clk_p]
set_property -dict {PACKAGE_PIN H17 IOSTANDARD TMDS_33} [get_ports hdmi_clk_n]
set_property -dict {PACKAGE_PIN D19 IOSTANDARD TMDS_33} [get_ports {hdmi_data_p[0]}]
set_property -dict {PACKAGE_PIN D20 IOSTANDARD TMDS_33} [get_ports {hdmi_data_n[0]}]
set_property -dict {PACKAGE_PIN C20 IOSTANDARD TMDS_33} [get_ports {hdmi_data_p[1]}]
set_property -dict {PACKAGE_PIN B20 IOSTANDARD TMDS_33} [get_ports {hdmi_data_n[1]}]
set_property -dict {PACKAGE_PIN B19 IOSTANDARD TMDS_33} [get_ports {hdmi_data_p[2]}]
set_property -dict {PACKAGE_PIN A20 IOSTANDARD TMDS_33} [get_ports {hdmi_data_n[2]}]

# Ключ +5 В на HDMI-разъёме (активный высокий)
set_property -dict {PACKAGE_PIN H18 IOSTANDARD LVCMOS33} [get_ports hdmi_out_en_o]

# --- PL LED (bank 34) ---
set_property PACKAGE_PIN T12 [get_ports {led_o[0]}]
set_property PACKAGE_PIN U12 [get_ports {led_o[1]}]
set_property PACKAGE_PIN V12 [get_ports {led_o[2]}]
set_property PACKAGE_PIN W13 [get_ports {led_o[3]}]
set_property IOSTANDARD LVCMOS33 [get_ports {led_o[*]}]

# --- PL keys (bank 35), active low ---
set_property PACKAGE_PIN M20 [get_ports key1_n_i]
set_property PACKAGE_PIN M19 [get_ports key2_n_i]
set_property IOSTANDARD LVCMOS33 [get_ports {key1_n_i key2_n_i}]
set_property PULLUP TRUE [get_ports {key1_n_i key2_n_i}]
```

## Приложение B. Регистры VDMA и VTC, используемые hdmi-init

Базовые адреса: VDMA `0x43C1_0000`, VTC `0x43C2_0000` (Address Editor, часть 3.6).

### AXI VDMA, канал MM2S (PG020)

| Offset | Регистр | Наша запись | Смысл |
|--------|---------|-------------|-------|
| 0x00 | MM2S_VDMACR | `0x4` затем `0x1` | бит 2 — reset, бит 0 — RUN |
| 0x04 | MM2S_VDMASR | (чтение) | бит 0 — halted; биты 4–11 — ошибки |
| 0x28 | PARK_PTR_REG | `0x0` | парковка на кадре 0 |
| 0x50 | MM2S_VSIZE | `600` | строк в кадре; **запись запускает DMA** |
| 0x54 | MM2S_HSIZE | `2400` | байт в строке |
| 0x58 | MM2S_FRMDLY_STRIDE | `2400` | шаг между строками |
| 0x5C | MM2S_START_ADDRESS1 | `0x1E000000` | адрес framebuffer |

Порядок программирования: reset → дождаться снятия → PARK → FRMBUF → STRIDE → HSIZE → RUN → **VSIZE последним**.

### Video Timing Controller, генератор (PG016)

| Offset | Регистр | Наша запись | Смысл |
|--------|---------|-------------|-------|
| 0x000 | CTL | `0x80000000` → `0x7` | reset; затем SW(0)+RU(1)+GE(2) |
| 0x060 | GASIZE | `600<<16 \| 800` | активная область V/H |
| 0x064 | GTSTAT | (чтение) | статус генератора |
| 0x06C | GPOL | `0x7C` | полярности — все active high |
| 0x070 | GHSIZE | `1056` | полная строка |
| 0x074 | GVSIZE | `628` | полный кадр |
| 0x078 | GHSYNC | `968<<16 \| 840` | HSYNC end/start |
| 0x080 | G0VSYNC | `605<<16 \| 601` | VSYNC end/start |

Тайминги — VESA DMT 800×600@60, pixel clock 40 МГц (вывод — часть 1.2).

## Приложение C. Ключевые файлы проекта

Короткие — целиком, длинные — справочно (полные тексты в репозитории).

### Карта файлов

| Файл | Строк | Разбор в части |
|------|------:|----------------|
| `fpga/scripts/create_project.tcl` | ~245 | 3.10 |
| `fpga/scripts/ps7_config.tcl` | ~230 | 3.3 |
| `fpga/src/zynq_mini_hdmi_top.v` | ~90 | 3.7 |
| `fpga/constraints/zynq_mini_revb_hdmi.xdc` | ~40 | 3.7 / прил. A |
| `linux/configs/zynq_mini_revb_hdmi_defconfig` | 65 | 5.3 |
| `linux/external/external.mk` | 28 | 5.4 |
| `linux/external/dts/zynq-mini-revb.dts` | ~195 | 5.5 |
| `linux/external/board/.../linux.fragment` | ~90 | 5.6 |
| `linux/external/board/.../uboot.fragment` | ~40 | 5.4 |
| `linux/external/package/hdmi-init/src/hdmi-init.c` | ~265 | 5.7 |
| `linux/external/board/.../rootfs_overlay/...` | ~100 | 5.8 |
| `scripts/build_linux.sh` | ~30 | 5.9 |
| `scripts/make_boot_bin.sh` | ~95 | 6.2 |

### external.mk — целиком (тот самый мост)

```makefile
include $(sort $(wildcard $(BR2_EXTERNAL_ZYNQ_MINI_HDMI_PATH)/package/*/*.mk))

# Хук 1: регистрируем нашу DTS в arch/arm/dts/Makefile U-Boot
define ZYNQ_MINI_HDMI_UBOOT_REGISTER_DTS
	if ! grep -q 'zynq-mini-revb.dtb' $(@D)/arch/arm/dts/Makefile; then \
		sed -i '1a dtb-$$(CONFIG_ARCH_ZYNQ) += zynq-mini-revb.dtb' $(@D)/arch/arm/dts/Makefile; \
	fi
endef
UBOOT_PRE_BUILD_HOOKS += ZYNQ_MINI_HDMI_UBOOT_REGISTER_DTS

# Хук 2: ps7_init_gpl из Vivado XSA → board/xilinx/zynq/zynq-mini-revb/
ZYNQ_MINI_PS7_DIR := $(BR2_EXTERNAL_ZYNQ_MINI_HDMI_PATH)/../../fpga/xsa_extracted
define ZYNQ_MINI_HDMI_UBOOT_INSTALL_PS7_INIT
	if [ -f $(ZYNQ_MINI_PS7_DIR)/ps7_init_gpl.c ] && [ -f $(ZYNQ_MINI_PS7_DIR)/ps7_init_gpl.h ]; then \
		mkdir -p $(@D)/board/xilinx/zynq/zynq-mini-revb; \
		cp -f $(ZYNQ_MINI_PS7_DIR)/ps7_init_gpl.c $(@D)/board/xilinx/zynq/zynq-mini-revb/; \
		cp -f $(ZYNQ_MINI_PS7_DIR)/ps7_init_gpl.h $(@D)/board/xilinx/zynq/zynq-mini-revb/; \
	else \
		echo "WARN: ps7_init_gpl.* не найдены — SPL будет использовать ZC702 ps7_init"; \
	fi
endef
UBOOT_PRE_BUILD_HOOKS += ZYNQ_MINI_HDMI_UBOOT_INSTALL_PS7_INIT
```

### boot.bif — целиком

```
the_ROM_image:
{
    [bootloader] linux/output/build/uboot-custom/spl/u-boot-spl
    fpga/xsa_extracted/system.bit
    linux/output/images/u-boot.img
}
```

## Приложение D. Полный цикл сборки одним экраном

От пустого каталога до карты в слоте — конденсат частей 3–7:

```bash
## 0. Окружение (один раз)
sudo apt install -y build-essential gcc g++ make patch gzip bzip2 unzip bc \
  cpio rsync file wget curl git libncurses-dev libssl-dev python3 python3-setuptools
export XILINX_VIVADO=/opt/xilinx/2025.2/Vivado

## 1. FPGA: bitstream + XSA                                  [части 3, ~30–90 мин]
cd hdmi_over_pl/fpga/scripts
./build_all.sh            # = fetch_digilent_ip + create_project + build_bitstream

## 2. Извлечь ps7_init + bitstream из XSA                    [часть 4, секунды]
./xsct/extract_xsa.sh

## 3. Buildroot: U-Boot SPL + ядро + rootfs + sdcard.img     [часть 5, ~1–3 ч]
cd ../../linux
wget -nc https://buildroot.org/downloads/buildroot-2024.02.7.tar.gz
tar xf buildroot-2024.02.7.tar.gz
cd ..
./scripts/build_linux.sh

## 4. BOOT.BIN = SPL + bitstream + U-Boot                    [часть 6, секунды]
source ${XILINX_VIVADO}/settings64.sh
./scripts/make_boot_bin.sh

## 5. SD-карта                                                [часть 7]
lsblk                                           # найти /dev/sdX — ПРОВЕРИТЬ ДВАЖДЫ
sudo dd if=linux/output/images/sdcard.img of=/dev/sdX bs=4M conv=fsync status=progress
sudo mount /dev/sdX1 /mnt && sudo cp linux/output/images/BOOT.BIN /mnt/ && sudo umount /mnt
sync

## 6. Плата: boot mode = SD, карта в TF1, UART 115200, HDMI, питание.
picocom -b 115200 /dev/ttyUSB0
# → zynq-mini-revb login:  — и на мониторе тоже.
```
