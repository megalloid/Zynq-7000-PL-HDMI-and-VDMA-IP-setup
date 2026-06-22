# Часть 5. Linux: собираем систему в Buildroot

Железная ветка готова: bitstream синтезирован, `ps7_init` извлечён. Теперь — софтовая: загрузчик, ядро и корневая файловая система. К концу главы у нас будет почти готовый образ SD-карты, а по дороге мы построчно разберём все конфигурационные файлы проекта — от defconfig до исходника утилиты, оживляющей видеоконвейер.

Это вторая по объёму глава статьи. Маршрут: знакомство с Buildroot (5.1–5.2) → главный defconfig (5.3) → учим U-Boot нашей плате (5.4) → Device Tree (5.5) → конфиг ядра (5.6) → утилита hdmi-init (5.7) → init-скрипты (5.8) → сборка (5.9).

---

## 5.1. Знакомство с Buildroot

### Что это и почему он

Чтобы получить загружаемый Linux для платы, нужно собрать четыре вещи согласованным кросс-тулчейном: загрузчик, ядро, корневую ФС с утилитами и сам тулчейн. Делать это вручную — недели; для автоматизации существуют «сборщики дистрибутивов», и главных школ две:

- **Yocto/OpenEmbedded** (и его Xilinx-обёртка **PetaLinux**) — индустриальный стандарт: слои, рецепты, мощно и универсально. Обратная сторона — крутая кривая входа и ощущение «магии»: между вашим намерением и итоговым образом лежит много непрозрачных слоёв.
- **Buildroot** — набор Makefile'ов и Kconfig (тот же конфигуратор, что у ядра). Один конфиг, понятный граф сборки, каждый шаг можно проследить до конкретной команды. Меньше возможностей (нет пакетного менеджера, пересборки тотальны), но для одноплатного embedded-проекта это не недостатки.

Для статьи, девиз которой «понимать каждый байт», выбор очевиден — **Buildroot 2024.02** (LTS-релиз). PetaLinux остаётся за кадром ещё и из принципа: наш путь не зависит от проприетарных генераторов — из инструментов Xilinx мы используем только Vivado и bootgen.

### Минимум концепций

Весь Buildroot держится на пяти понятиях:

| Понятие | Что это | У нас |
|---------|---------|-------|
| **defconfig** | один файл с ответами на все вопросы конфигуратора | `zynq_mini_revb_hdmi_defconfig` (5.3) |
| **пакет** | рецепт сборки одной программы: `Config.in` + `*.mk` | `hdmi-init` (5.7) |
| **rootfs overlay** | дерево файлов, копируемое поверх готовой rootfs | init-скрипты (5.8) |
| **post-build script** | шелл-скрипт, правящий rootfs после сборки | правка inittab (5.8) |
| **post-image script** | скрипт после сборки образов | genimage → sdcard.img (5.9) |

### BR2_EXTERNAL: своё — отдельно

Наивный путь — класть свои файлы прямо в дерево Buildroot. Работает, но превращает обновление Buildroot в ад, а ваши наработки — в патчи. Правильный механизм — **BR2_EXTERNAL**: переменная окружения, указывающая на внешний каталог с вашими конфигами, пакетами и DTS. Buildroot подхватывает его содержимое, не требуя менять ни одного своего файла.

Наше внешнее дерево — `linux/external/`:

```
linux/external/
├── external.desc        # имя дерева: ZYNQ_MINI_HDMI
├── Config.in            # меню наших пакетов для menuconfig
├── external.mk          # make-логика: пакеты + хуки U-Boot (5.4!)
├── configs/ → ../configs/zynq_mini_revb_hdmi_defconfig
├── dts/
│   └── zynq-mini-revb.dts          # Device Tree (5.5)
├── board/zynq_mini_revb/
│   ├── linux.fragment              # конфиг ядра (5.6)
│   ├── uboot.fragment              # конфиг U-Boot (5.4)
│   ├── post-build.sh               # getty + раскладка файлов (5.8)
│   ├── uEnv.txt, extlinux.conf     # загрузочные конфиги (5.8)
│   └── rootfs_overlay/             # init-скрипты (5.8)
└── package/hdmi-init/              # наш пакет (5.7)
```

Файл `external.desc` задаёт **имя** дерева:

```
name: ZYNQ_MINI_HDMI
```

Из имени Buildroot сделает переменную `BR2_EXTERNAL_ZYNQ_MINI_HDMI_PATH` — абсолютный путь к дереву, которым мы будем пользоваться во всех конфигах вместо хрупких относительных путей. Запомните её: она прошита по всему defconfig.

---

## 5.2. Скелет: разворачиваем Buildroot

Скачиваем и распаковываем (никаких установок — Buildroot живёт в каталоге):

```bash
cd hdmi_over_pl/linux
wget https://buildroot.org/downloads/buildroot-2024.02.7.tar.gz
tar xf buildroot-2024.02.7.tar.gz
```

Проверим, что внешнее дерево подхватывается. Каноническое заклинание Buildroot с out-of-tree сборкой (артефакты — в `linux/output`, дерево Buildroot остаётся девственно чистым):

```bash
make -C buildroot-2024.02.7 O=$PWD/output \
     BR2_EXTERNAL=$PWD/external \
     BR2_DEFCONFIG=$PWD/configs/zynq_mini_revb_hdmi_defconfig \
     defconfig
```

Если после этого `make -C buildroot-2024.02.7 O=$PWD/output menuconfig` показывает в разделе **External options** меню «ZYNQ MINI Rev B (HDMI + PL)» с пакетом hdmi-init — связка работает. (В репозитории эти команды завёрнуты в `scripts/build_linux.sh` — он появится в 5.9.)

---

## 5.3. Главный defconfig: разбор построчно

Файл `linux/configs/zynq_mini_revb_hdmi_defconfig` — «оглавление» всей софтовой сборки, 65 строк, определяющих всё. Идём блоками.

### Архитектура и тулчейн

```makefile
BR2_arm=y
BR2_cortex_a9=y
BR2_ARM_ENABLE_NEON=y
BR2_ARM_ENABLE_VFP=y
BR2_TOOLCHAIN_BUILDROOT_GLIBC=y
BR2_PACKAGE_HOST_LINUX_HEADERS_CUSTOM_6_1=y
```

Cortex-A9 с NEON и VFP — это наш PS (часть 1.3). Из этих строк Buildroot соберёт **собственный кросс-тулчейн**: gcc с правильными `-mcpu=cortex-a9 -mfpu=neon`, glibc, заголовки ядра 6.1 (под версию ядра ниже). Важный практический момент: ABI тулчейна (hard-float) должен совпадать у всего, что попадёт в rootfs, — поэтому «принести бинарник из другого проекта» в мире Buildroot плохая идея, и след этого правила мы ещё увидим в init-скрипте (5.8).

### Куда подключается наше внешнее дерево

```makefile
BR2_ROOTFS_OVERLAY="$(BR2_EXTERNAL_ZYNQ_MINI_HDMI_PATH)/board/zynq_mini_revb/rootfs_overlay"
BR2_ROOTFS_POST_BUILD_SCRIPT="$(BR2_EXTERNAL_ZYNQ_MINI_HDMI_PATH)/board/zynq_mini_revb/post-build.sh"
BR2_ROOTFS_POST_IMAGE_SCRIPT="board/zynq/post-image.sh"
```

Первые две — наши (разбор в 5.8). Третья — интересный трюк: путь **без** переменной, то есть скрипт из стандартной поставки Buildroot. `board/zynq/post-image.sh` — готовая логика «собрать sdcard.img для Zynq» (genimage, см. 5.9): зачем писать свою, когда апстрим уже всё сделал.

### Ядро: linux-xlnx

```makefile
BR2_LINUX_KERNEL=y
BR2_LINUX_KERNEL_CUSTOM_TARBALL=y
BR2_LINUX_KERNEL_CUSTOM_TARBALL_LOCATION="$(call github,Xilinx,linux-xlnx,xlnx_rebase_v6.1_LTS_2023.2)/xlnx_rebase_v6.1_LTS_2023.2.tar.gz"
BR2_LINUX_KERNEL_DEFCONFIG="xilinx_zynq"
BR2_LINUX_KERNEL_CONFIG_FRAGMENT_FILES="$(BR2_EXTERNAL_ZYNQ_MINI_HDMI_PATH)/board/zynq_mini_revb/linux.fragment"
BR2_LINUX_KERNEL_DTS_SUPPORT=y
BR2_LINUX_KERNEL_CUSTOM_DTS_PATH="$(BR2_EXTERNAL_ZYNQ_MINI_HDMI_PATH)/dts/zynq-mini-revb.dts"
BR2_LINUX_KERNEL_INTREE_DTS_NAME="zynq-mini-revb"
BR2_LINUX_KERNEL_UIMAGE=y
BR2_LINUX_KERNEL_UIMAGE_LOADADDR="0x8000"
```

Решения, зашитые в этот блок:

- **Чьё ядро?** Не mainline, а **linux-xlnx** — форк Xilinx, ветка `xlnx_rebase_v6.1_LTS` (LTS 6.1 + все их драйверы). Честная оценка: для нашего набора периферии подошёл бы и mainline, но xlnx-форк гарантирует, что *вся* специфика Zynq (включая редкие углы вроде devcfg) на месте — на одну категорию неизвестных меньше. `$(call github,...)` — макрос Buildroot для скачивания тарбола с GitHub.
- **База + фрагмент.** За основу берём `xilinx_zynq_defconfig` из самого ядра, а наши добавки лежат в **fragment-файле** (5.6): Buildroot наложит его поверх. Это лучший паттерн конфигурирования ядра: ваши изменения — это короткий читаемый дифф, а не 5000-строчный полный конфиг.
- **DTS снаружи.** `CUSTOM_DTS_PATH` подкладывает наш `zynq-mini-revb.dts` в дерево ядра перед сборкой — получаем `zynq-mini-revb.dtb` без патчей к ядру.
- **uImage @ 0x8000** — формат с U-Boot-заголовком; адрес загрузки 0x8000 — стандарт для zImage ARM (32 КиБ от нуля памяти).

### U-Boot: тоже от Xilinx, с SPL

```makefile
BR2_TARGET_UBOOT=y
BR2_TARGET_UBOOT_CUSTOM_TARBALL_LOCATION="$(call github,Xilinx,u-boot-xlnx,xlnx_rebase_v2023.01_2023.2)/..."
BR2_TARGET_UBOOT_BOARD_DEFCONFIG="xilinx_zynq_virt"
BR2_TARGET_UBOOT_CONFIG_FRAGMENT_FILES="$(...)/board/zynq_mini_revb/uboot.fragment"
BR2_TARGET_UBOOT_CUSTOM_DTS_PATH="$(...)/dts/zynq-mini-revb.dts"
BR2_TARGET_UBOOT_CUSTOM_MAKEOPTS="DEVICE_TREE=zynq-mini-revb"
BR2_TARGET_UBOOT_FORMAT_IMG=y
BR2_TARGET_UBOOT_SPL=y
BR2_TARGET_UBOOT_SPL_NAME="spl/boot.bin"
```

Та же схема: форк u-boot-xlnx, базовый defconfig `xilinx_zynq_virt` («virt» = универсальная Zynq-плата, конфигурируемая через Device Tree) плюс наш фрагмент. Две строки заслуживают подчёркивания:

- `CUSTOM_DTS_PATH` + `DEVICE_TREE=zynq-mini-revb` — **U-Boot использует тот же DTS, что и ядро**. Одно описание железа на всех — никакого дрейфа между загрузчиком и ядром.
- `BR2_TARGET_UBOOT_SPL=y` — собираем и **SPL**, тот самый первичный загрузчик из части 1.6. Артефакт `spl/boot.bin` — SPL в формате, понятном BootROM (но без bitstream — это починит часть 6).

### Rootfs и пакеты

```makefile
BR2_TARGET_ROOTFS_EXT2=y / EXT2_4=y / EXT2_SIZE="256M"   # rootfs.ext4 на второй раздел
BR2_PACKAGE_HOST_GENIMAGE=y / HOST_DOSFSTOOLS=y / HOST_MTOOLS=y  # инструменты сборки sdcard.img
BR2_PACKAGE_DROPBEAR=y          # SSH-сервер (лёгкий)
BR2_PACKAGE_IPERF3=y / ETHTOOL=y
BR2_PACKAGE_I2C_TOOLS=y
BR2_PACKAGE_FBTEST=y / FBSET=y  # утилиты проверки framebuffer — пригодятся в части 7
BR2_PACKAGE_HDMI_INIT=y         # ★ наш пакет (5.7)
```

База rootfs — BusyBox (включён в Buildroot по умолчанию): один бинарник, прикидывающийся сотней утилит, плюс простой init из `/etc/inittab` и скриптов `/etc/init.d/S*` — на этой механике построен раздел 5.8.

---

## 5.4. U-Boot SPL: учим загрузчик нашей плате

Базовый `xilinx_zynq_virt` знает про Zynq всё — кроме нашей платы. «Знакомство» состоит из трёх частей: два хука в `external.mk` и фрагмент конфигурации.

### Хук №1: регистрация нашего DTB

Buildroot подложил `zynq-mini-revb.dts` в `arch/arm/dts/` U-Boot, но система сборки U-Boot собирает только те DTB, что перечислены в её `Makefile`. Вписываем себя — в `external.mk`:

```makefile
define ZYNQ_MINI_HDMI_UBOOT_REGISTER_DTS
	if ! grep -q 'zynq-mini-revb.dtb' $(@D)/arch/arm/dts/Makefile; then \
		sed -i '1a dtb-$$(CONFIG_ARCH_ZYNQ) += zynq-mini-revb.dtb' \
			$(@D)/arch/arm/dts/Makefile; \
	fi
endef
UBOOT_PRE_BUILD_HOOKS += ZYNQ_MINI_HDMI_UBOOT_REGISTER_DTS
```

`UBOOT_PRE_BUILD_HOOKS` — официальный механизм Buildroot: «выполни это перед сборкой U-Boot». Внутри — идемпотентный sed (повторная сборка не добавит строку дважды). Немного скотча? Да. Но альтернатива — поддерживать форк U-Boot ради одной строки.

### Хук №2: тот самый ps7_init

Развязка сюжета части 4 — код, закрывающий «грабли №1»:

```makefile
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

Механика на стороне U-Boot: его Makefile ищет `board/xilinx/zynq/$(DEVICE_TREE)/ps7_init_gpl.c` — каталог **по имени Device Tree**. Мы задали `DEVICE_TREE=zynq-mini-revb` в defconfig — значит, кладём файлы в `zynq-mini-revb/`, и SPL слинкуется с *нашей* инициализацией DDR. Заметьте: при отсутствии файлов хук печатает WARN — но сборка продолжается (поведение U-Boot, не наше). Прочитать это предупреждение в многоэкранном логе — отдельный навык; вы предупреждены.

### uboot.fragment: построчно

```makefile
CONFIG_OF_EMBED=y
```

DTB **встраивается в бинарник** U-Boot, а не прикладывается рядом. Альтернатива (`OF_BOARD`) ожидает, что адрес DTB передаст предыдущий загрузчик, — это ломается при загрузке U-Boot напрямую через JTAG. Встроенный DTB надёжнее для отладки ценой пары десятков килобайт.

```makefile
CONFIG_USE_BOOTCOMMAND=y
CONFIG_BOOTDELAY=1
CONFIG_BOOTCOMMAND="if iminfo 0x03000000; then bootm 0x03000000 - 0x02A00000; fi; \
  mmc rescan; mmc dev 0; \
  if fatload mmc 0 0x100000 uEnv.txt 10000; then env import -t 0x100000 10000; \
    if test -n \"$uenvcmd\"; then run uenvcmd; fi; fi; \
  fatload mmc 0 0x3000000 uImage; fatload mmc 0 0x2A00000 zynq-mini-revb.dtb; \
  bootm 0x3000000 - 0x2A00000"
```

Автозагрузочная команда — маленький сценарий с тремя ветками по убыванию приоритета:

1. **RAM-boot**: если по адресу `0x03000000` уже лежит валидный uImage (его туда положил JTAG-скрипт при отладке) — грузимся из памяти, SD не нужна;
2. **uEnv.txt**: если на FAT-разделе есть `uEnv.txt` — импортировать его переменные и выполнить `uenvcmd` (пользовательский крючок: поменять параметры загрузки без пересборки U-Boot — см. 5.8);
3. **прямой путь**: загрузить `uImage` на `0x3000000`, DTB на `0x2A00000`, передать управление (`bootm <kernel> - <dtb>`; прочерк — «без initrd»).

Адреса 0x3000000/0x2A00000 согласованы с резервированием памяти в DTS (см. 5.5) — ядро и DTB не наступают друг другу и framebuffer'у на пятки.

```makefile
CONFIG_DEBUG_UART=y / CONFIG_DEBUG_UART_ZYNQ=y
CONFIG_DEBUG_UART_BASE=0xE0001000
CONFIG_DEBUG_UART_SKIP_INIT=y
CONFIG_SPL_DEBUG_UART=y
```

Аварийный канал связи: «сырая» печать в UART прямо из ассемблерного старта, **до** инициализации каких-либо драйверов. `0xE0001000` — физический адрес UART1 (карта адресов из 1.3 в действии), `SKIP_INIT` — не перенастраивать UART (его уже настроил ps7_init). Когда SPL виснет молча — эти четыре строки единственное, что отличает «отладку» от «гадания».

---

## 5.5. Device Tree: сердце конфигурации

`linux/external/dts/zynq-mini-revb.dts` — файл, где сходятся **все** нити проекта: адреса из Vivado, выводы со схемы, договорённости с hdmi-init. Идём сверху вниз.

### Каркас и chosen

```dts
/dts-v1/;
#include "zynq-7000.dtsi"

/ {
    model = "ZYNQ MINI Rev B (HDMI console over PL)";
    compatible = "user,zynq-mini-revb", "xlnx,zynq-7000";
```

`zynq-7000.dtsi` — базовое описание чипа из дерева ядра: все контроллеры PS уже описаны там (со `status = "disabled"`), наша работа — включать нужное и описывать специфику платы. Это типовая структура любого DTS: «чип.dtsi + плата.dts».

```dts
    chosen {
        bootargs = "console=tty0 console=ttyPS0,115200 earlycon fbcon=font:VGA8x16,12x22 root=/dev/mmcblk0p2 rootwait rw";
        stdout-path = "serial0:115200n8";
    };
```

Командная строка ядра — каждое слово на вес золота:

| Параметр | Зачем |
|----------|-------|
| `console=tty0` | лог ядра → виртуальный терминал → **fbcon → HDMI** (часть 1.5) |
| `console=ttyPS0,115200` | и одновременно в UART; последний в списке становится `/dev/console` — UART остаётся «главным», это правильно, пока HDMI не доказал надёжность |
| `earlycon` | печать самых ранних стадий ядра (до инициализации полноценного драйвера UART) |
| `fbcon=font:VGA8x16,12x22` | шрифт консоли; 8×16 даёт 100×37 символов (расчёт из 1.2) |
| `root=/dev/mmcblk0p2 rootwait rw` | rootfs — второй раздел SD; `rootwait` — дождаться инициализации контроллера (без него — паника «VFS: unable to mount root»: ядро обгоняет асинхронный probe MMC) |

В реальном файле проекта в bootargs добавлены ещё отладочные ключи (`initcall_debug`, `loglevel=7`, `printk.time=1`…) — для статьи это «строительные леса», в финальной системе их стоит убрать: подробный лог заметно замедляет загрузку.

### Память и резерв под framebuffer

```dts
    memory@0 {
        device_type = "memory";
        reg = <0x0 0x20000000>;        /* 512 МиБ */
    };

    reserved-memory {
        framebuffer_mem: framebuffer@1e000000 {
            reg = <0x1e000000 0x00200000>;   /* 2 МиБ */
            no-map;
        };
    };
```

Вот он, контракт из части 1.5, сторона первая. `no-map` — самый строгий режим резервирования: ядро даже не создаёт линейного отображения этих страниц, никакой аллокатор их не увидит. Размер 2 МиБ — наш кадр 1 440 000 байт, выровненный вверх.

Почему именно `0x1E000000` (480-й МиБ) — выбор с тремя ограничениями: (1) внутри 512 МиБ DDR, (2) выше всех «рабочих» адресов загрузки — ядро на 0x3000000, DTB на 0x2A00000, U-Boot relocates в верх памяти, но ниже нашего резерва, (3) круглое число, читаемое в логах. Конец памяти — традиционное место для таких резервов.

### Метки для SPL

```dts
&uart1  { status = "okay"; bootph-all; };
&clkc   { bootph-all; };
&slcr   { bootph-all; };
&sdhci0 { bootph-all; };
```

Помните из 1.6: U-Boot (и SPL!) использует тот же DTS. Но SPL крошечный — он включает в свой урезанный DTB только узлы с меткой **`bootph-all`** («нужен на всех фазах загрузки»). Состав списка — буквально «что нужно SPL, чтобы загрузить U-Boot с SD и печатать в консоль»: UART, клоки, системные регистры, SD-контроллер. Забудете пометить `sdhci0` — SPL соберётся, но не найдёт ни одного MMC-устройства.

### Периферия PS: включаем по списку из части 2.3

```dts
&sdhci0 {
    status = "okay";
    bus-width = <4>;
    broken-cd;
    disable-wp;
};
```

Та самая пометка из чтения схемы: у слота TF1 нет линий Card Detect и Write Protect. `broken-cd` говорит драйверу «определяй карту поллингом», `disable-wp` — «не верь флагу защиты записи». Без них: вечное «ожидание карты» и read-only сюрпризы.

```dts
&gem0 {
    compatible = "xlnx,zynq-gem", "cdns,zynq-gem", "cdns,gem";
    status = "okay";
    phy-mode = "rgmii-id";
    phy-handle = <&ethernet_phy>;
    ethernet_phy: ethernet-phy@1 { reg = <1>; };
};
```

Ethernet, и здесь зарыты **реальные грабли этого проекта**. Казалось бы, `compatible` уже задан в `zynq-7000.dtsi` — зачем переопределять? Затем, что в ядре xlnx_rebase_v6.1 драйвер `macb`, сматчившись по generic-строке `cdns,gem`, не выставляет флаг гигабитного режима — и phylink отказывает RGMII-интерфейсу с криптичной ошибкой **«Could not attach PHY (-22)»**. Лекарство — поставить `xlnx,zynq-gem` первым в списке. Мораль для читателя: порядок строк в `compatible` — значим; ядро берёт первый известный ему вариант.

`phy-mode = "rgmii-id"` — режим из части 2.3: задержки RX/TX-клоков создаёт сам PHY (RTL8211E умеет). `ethernet-phy@1` — адрес 1 на шине MDIO, заданный подтяжками на плате.

```dts
&usb0 {
    status = "okay";
    dr_mode = "host";
    usb-phy = <&usb_phy0>;
};
&gpio0 {
    usb0_phy_reset { gpio-hog; gpios = <7 GPIO_ACTIVE_HIGH>; output-high; };
    usb0_vbus_en   { gpio-hog; gpios = <9 GPIO_ACTIVE_HIGH>; output-high; };
};
```

USB-хост и два управляющих GPIO со схемы (MIO 7 — сброс PHY, MIO 9 — ключ VBUS). **`gpio-hog`** — изящный механизм: «при инициализации GPIO-контроллера сразу захвати линию и выставь уровень». Никакого кода — клавиатура получает питание самим фактом загрузки DTB. (В 5.8 мы всё же подстелим shell-fallback — следствие реальной отладки, когда hog по таинственным причинам не отрабатывал на части ядер.)

```dts
&clkc {
    ps-clk-frequency = <33333333>;
    fclk-enable = <0xf>;
};
```

Две строки, вторая из которых спасла проекту немало часов. `ps-clk-frequency` — кварц платы (часть 2.1). А `fclk-enable = <0xf>` — битовая маска «держать включёнными все четыре FCLK». Дело в том, что драйвер клоков Zynq **гасит FCLK, на которые никто не сослался** в DTS, — энергосбережение. А на FCLK_CLK1 у нас висит MMCM видеоконвейера, о котором Linux ничего не знает! Без этой маски картинка живёт до момента инициализации clkc и гаснет вместе с «неиспользуемым» клоком. Классическая засада конвейеров «мимо ядра» — запомните её.

### amba_pl: наша логика глазами Linux

```dts
    amba_pl: amba_pl@0 {
        compatible = "simple-bus";

        fb_hdmi: framebuffer@1e000000 {
            compatible = "simple-framebuffer";
            reg = <0x1e000000 0x001c2000>;
            width = <800>; height = <600>;
            stride = <2400>;
            format = "r8g8b8";
        };
    };
```

Контракт из 1.5, сторона вторая: тот же адрес, что в reserved-memory, геометрия из части 1.2, stride из расчёта VDMA (1.4). `format = "r8g8b8"` — 24 бита; в памяти порядок байт [B, G, R] — и здесь живёт обещанный нюанс: vid_out трактует байты слегка иначе, так что у «цветного» использования R и B окажутся переставлены. Для консоли — невидимо; способ вылечить по-честному — поменять местами подключение компонент перед rgb2dvi.

Рядом в реальном файле — узел нашего опционального AXI I2C (`status = "disabled"`: драйвера в mainline нет, узел — документация и задел). Обратите внимание, чего в `amba_pl` **нет**: узлов VDMA и VTC. Сознательное решение из 1.5: ядро о них не знает, ими владеет userspace. Описывать их в DT «для порядка» было бы даже вредно — какой-нибудь xilinx-драйвер из xlnx-ядра мог бы их подхватить и начать конфликтовать с hdmi-init.

---

## 5.6. Kernel fragment: конфиг ядра

`linux.fragment` накладывается поверх `xilinx_zynq_defconfig`. Смысловые блоки:

```makefile
# Консоль на HDMI — ядро главы 1.5 в трёх строках:
CONFIG_FB=y
CONFIG_FB_SIMPLE=y                  # драйвер simple-framebuffer
CONFIG_FRAMEBUFFER_CONSOLE=y        # fbcon
CONFIG_FRAMEBUFFER_CONSOLE_DETECT_PRIMARY=y
CONFIG_FONT_8x16=y                  # шрифты, на которые ссылается fbcon=font:
CONFIG_FONT_12x22=y
CONFIG_OF_RESERVED_MEM=y            # поддержка reserved-memory из DTS
```

```makefile
# USB-клавиатура: контроллер → шина → класс → ввод
CONFIG_USB_CHIPIDEA=y / CHIPIDEA_HOST=y   # USB-контроллер Zynq — это ChipIdea
CONFIG_USB_ULPI=y / ULPI_BUS=y            # интерфейс к внешнему PHY (часть 2.3)
CONFIG_USB_EHCI_HCD=y                     # host controller
CONFIG_HID=y / HID_GENERIC=y / USB_HID=y  # клавиатуры/мыши
CONFIG_INPUT_EVDEV=y
```

```makefile
CONFIG_REALTEK_PHY=y      # драйвер RTL8211E
CONFIG_MMC_SDHCI_ZYNQ=y   # SD-контроллер (база и так в xilinx_zynq, но фиксируем)
CONFIG_EXT4_FS=y          # rootfs
CONFIG_MTD_SPI_NOR=y / SPI_ZYNQ_QSPI=y   # QSPI-флеш
```

Каждая строка фрагмента прослеживается к строке таблицы из части 2.3 — приятное свойство дисциплины «сначала прочитай схему». Заметьте и чего здесь *нет*: ни DRM, ни Xilinx-видеодрайверов — весь видеостек ядра для нас исчерпывается `FB_SIMPLE` (решение из 1.5).

Проверить, что фрагмент применился, можно после первой сборки: `grep FB_SIMPLE linux/output/build/linux-*/.config`.

---

## 5.7. Пакет hdmi-init: оживляем конвейер из userspace

Кульминация софтовой части. Ядро смонтировало rootfs, `/dev/fb0` существует, fbcon прилежно рисует консоль в память по `0x1E000000`… которую никто не читает: VDMA и VTC после загрузки bitstream стоят в сбросе. Монитор чёрен. Выходим на сцену.

### Анатомия Buildroot-пакета

Пакет в Buildroot — это каталог с двумя файлами. Декларация для меню (`Config.in`):

```makefile
config BR2_PACKAGE_HDMI_INIT
	bool "hdmi-init (Zynq Mini HDMI VDMA/VTC bring-up)"
	help
	  Userspace утилита инициализации HDMI pipeline...
```

и рецепт (`hdmi-init.mk`):

```makefile
HDMI_INIT_VERSION = 1.0
HDMI_INIT_SITE = $(BR2_EXTERNAL_ZYNQ_MINI_HDMI_PATH)/package/hdmi-init/src
HDMI_INIT_SITE_METHOD = local          # исходники рядом, не скачивать

define HDMI_INIT_BUILD_CMDS
	$(TARGET_CC) $(TARGET_CFLAGS) -Wall -Wextra -O2 \
		$(@D)/hdmi-init.c -o $(@D)/hdmi-init
endef

define HDMI_INIT_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0755 $(@D)/hdmi-init $(TARGET_DIR)/usr/bin/hdmi-init
endef

$(eval $(generic-package))
```

`generic-package` — самый простой класс пакетов: вы пишете команды сборки и установки, Buildroot даёт кросс-окружение (`$(TARGET_CC)` — наш arm-gcc) и встраивает пакет в граф зависимостей. Для одного C-файла — идеальный размер церемонии. Подключение к меню — одна строка `source` в `external/Config.in`.

### hdmi-init.c: построчный разбор

Исходник — ~260 строк; пройдём по логике (полный листинг — в приложении C).

**Доступ к железу.** Карта адресов из части 1.3 материализуется в `#define`:

```c
#define PL_BASE   0x43C00000UL   /* окно PL */
#define PL_SIZE   0x00040000UL   /* 256К: накрывает VDMA и VTC разом */
#define VDMA_OFFS 0x00010000UL   /* 0x43C10000 — из Address Editor, часть 3.6 */
#define VTC_OFFS  0x00020000UL   /* 0x43C20000 */

#define FB_ADDR   0x1E000000UL   /* из reserved-memory, часть 5.5 */
#define FB_STRIDE (800 * 3)      /* 2400 — из части 1.4 */
```

Окно в физическую память открывает пара `open("/dev/mem") + mmap()`:

```c
int fd = open("/dev/mem", O_RDWR | O_SYNC);
pl_base = mmap(NULL, PL_SIZE, PROT_READ | PROT_WRITE, MAP_SHARED, fd, PL_BASE);
```

`/dev/mem` — устройство «вся физическая память»; `O_SYNC` отключает кеширование — для регистров устройств обязательно (запись должна уйти в железо немедленно и в порядке программы). После mmap запись в регистр — это просто запись в массив: `pl_base[offs >> 2] = val`. Да, любая ошибка адреса — и вы пишете в случайное место физической памяти; root-права и аккуратность прилагаются. Это цена выбора «без драйвера» из части 1.5.

**Шаг 1: VTC.** Функция `vtc_init()` — таблица из части 1.2, записанная в регистры:

```c
reg_w(base + VTC_CTL, VTC_CTL_RESET);              /* программный сброс */
reg_w(base + VTC_GASIZE,  (600 << 16) | 800);      /* активная область */
reg_w(base + VTC_GPOL,    0x7C);                   /* полярности — все active high */
reg_w(base + VTC_GHSIZE,  1056);                   /* полная строка */
reg_w(base + VTC_GVSIZE,  628);                    /* полный кадр */
reg_w(base + VTC_GHSYNC,  (968 << 16) | 840);      /* HSYNC: start|end */
reg_w(base + VTC_GVSYNC,  (605 << 16) | 601);      /* VSYNC */
reg_w(base + VTC_CTL, VTC_CTL_SW | VTC_CTL_RU | VTC_CTL_GE);  /* пуск */
```

Три бита запуска: `GE` — включить генератор, `SW` — использовать программные значения (а не «зашитые» при синтезе), `RU` — «применить»: регистры VTC двухступенчатые, записи копятся в теневом банке и вступают в силу атомарно по Register Update — чтобы развёртка не увидела «полусмененных» таймингов. После запуска — контрольное чтение CTL: убедиться, что биты встали.

**Шаг 2: VDMA.** Функция `vdma_mm2s_start()` — регистры из части 1.4, **в строгом порядке**:

```c
reg_w(base + VDMA_MM2S_CR, VDMA_CR_RESET_MASK);    /* 1. сброс... */
while (reg_r(base + VDMA_MM2S_CR) & VDMA_CR_RESET_MASK) ...  /* ...и дождаться */
reg_w(base + VDMA_PARKPTR,     0);                 /* 2. парковка на кадре 0 */
reg_w(base + VDMA_MM2S_FRMBUF, fb_addr);           /* 3. адрес кадра */
reg_w(base + VDMA_MM2S_STRIDE, FB_STRIDE);         /* 4. геометрия... */
reg_w(base + VDMA_MM2S_HSIZE,  FB_STRIDE);
reg_w(base + VDMA_MM2S_CR,  VDMA_CR_RUN_MASK);     /* 5. RUN */
reg_w(base + VDMA_MM2S_VSIZE, FB_HEIGHT);          /* 6. VSIZE — ТРИГГЕР */
```

Порядок — не прихоть: запись **VSIZE** запускает передачу (документированное поведение VDMA), поэтому она обязана быть последней — всё остальное к этому моменту должно быть сконфигурировано. После запуска — чтение статусного регистра: бит `HALTED` должен сняться, биты ошибок (`0x0FF0` — DMA decode/slave errors) — молчать. Если `HALTED` остался — VDMA не получила clock или reset (проблема в части 3), если ошибки — скорее всего, адрес кадра вне окна HP (проблема адресации).

**Шаг 3: косметика.** `fb_clear()` — отображает сам framebuffer и заливает чёрным: между стартом VDMA и первой перерисовкой fbcon на экране был бы «мусор» прошлой жизни DDR.

Заметьте, чего в программе **нет**: ни ожиданий прерываний, ни циклов обновления — настроил, проверил, вышел. Конвейер дальше живёт сам (режим park из 1.4), а пиксели обновляет ядро. Вся «магия» HDMI-консоли — 30 регистровых записей.

### Запасной парашют: hdmi-init.sh

В overlay рядом лежит `hdmi-init.sh` — **те же записи регистров, но шеллом** через `busybox devmem`:

```sh
DM="busybox devmem"
$DM 0x43c20060 w 0x02580320   # VTC GASIZE: 600<<16 | 800
# ... вся таблица ...
$DM 0x43c10050 w 0x00000258   # VDMA VSIZE = 600 → пуск
```

Родился он как страховка от ABI-несовпадений (C-бинарник со старой rootfs на карте — exit 127), но оказался ценнее как **инструмент отладки**: каждую строчку можно выполнить руками с UART-консоли и посмотреть на реакцию железа. Прямой потомок этих строк — диагностические команды `devmem` в частях 7 и 9.

---

## 5.8. Rootfs overlay и init-скрипты: собираем загрузку воедино

### Как BusyBox запускает систему

После монтирования rootfs ядро запускает `/sbin/init` (BusyBox), тот читает `/etc/inittab`: сначала `sysinit` (скрипт `/etc/init.d/rcS`, который прогоняет все `/etc/init.d/S??*` по алфавиту), затем строки `respawn` — getty на консолях. Наши вмешательства — два S-скрипта через overlay и правка inittab через post-build.

### S04usb-gpio и S05hdmi-init

Номера в именах — порядок исполнения, и он продуман: **S04** (питание USB — пусть клавиатура enumeration начнёт пораньше) → **S05** (HDMI — как можно раньше, чтобы пользователь увидел остаток загрузки на мониторе) → стандартные S20/S40 (syslog, сеть...) → getty.

`S05hdmi-init` — обвязка вокруг утилиты, с двухступенчатым запуском:

```sh
do_start() {
    if [ -x /usr/bin/hdmi-init ] && /usr/bin/hdmi-init -v 2>/dev/null; then
        echo "  C-binary OK"
    elif [ -x /usr/bin/hdmi-init.sh ]; then
        /usr/bin/hdmi-init.sh          # fallback: shell + devmem
    fi
    # добиваем fbcon: разбудить fb0 и привязать консоль
    echo 0 > /sys/class/graphics/fb0/blank
    for v in /sys/class/vtconsole/vtcon*; do
        grep -q "frame buffer device" "${v}/name" && echo 1 > "${v}/bind"
    done
}
```

Последний цикл — урок, выстраданный отладкой: если fbcon по какой-то причине не привязался к fb0 при загрузке (гонка инициализаций), его можно «прибиндить» через sysfs. Дёшево и устраняет целый класс «framebuffer есть, консоли нет».

`S04usb-gpio` вызывает `usb-gpio-init.sh`, который через sysfs выставляет MIO 7/9 в единицу — дубль gpio-hog'ов из DTS (5.5). Скрипт сам находит номер GPIO-чипа по label `zynq_gpio` — маленький образец того, как писать переносимые GPIO-скрипты без захардкоженных номеров.

### post-build.sh: getty на HDMI

Overlay кладёт файлы, но **изменять** существующие (сгенерированный Buildroot'ом `/etc/inittab`) — работа post-build скрипта:

```sh
echo 'tty1::respawn:/sbin/getty -L tty1 0 vt100 # HDMI fbcon' >> "${TARGET_DIR}/etc/inittab"
```

Это та самая строка, ради которой всё затевалось: getty на **tty1** — приглашение `login:` на мониторе. (Почему tty1, а не tty0: tty0 — это «текущая виртуальная консоль», алиас; getty вешают на конкретную — первую.) Getty на UART (`ttyPS0`) Buildroot добавляет сам из `BR2_TARGET_GENERIC_GETTY`.

Второй половиной post-build раскладывает по местам `uEnv.txt` и `extlinux.conf` — загрузочные конфиги, которые genimage положит на FAT-раздел:

- **uEnv.txt** — крючок из BOOTCOMMAND (5.4): текстовый файл с переменными U-Boot. Меняете bootargs (например, убрать отладочные ключи или сменить root=) — правкой файла на карте, без единой пересборки;
- **extlinux.conf** — альтернативный механизм (distro boot), лежит «на всякий случай» для совместимости со стандартным sysboot.

### Сводная картина: кто кладёт файлы в rootfs

| Файл в rootfs | Откуда | Механизм |
|----------------|--------|----------|
| `/usr/bin/hdmi-init` | пакет hdmi-init | generic-package (5.7) |
| `/usr/bin/hdmi-init.sh`, `usb-gpio-init.sh` | rootfs_overlay | копия поверх (5.8) |
| `/etc/init.d/S04usb-gpio`, `S05hdmi-init` | rootfs_overlay | копия поверх |
| строка getty tty1 в `/etc/inittab` | post-build.sh | правка после сборки |
| `/boot/uEnv.txt` | post-build.sh | установка |

---

## 5.9. Сборка

### Запускаем

Вся механика из 5.2 завёрнута в `scripts/build_linux.sh`:

```bash
export BR2_EXTERNAL="${ROOT}/linux/external"
make -C buildroot-2024.02.7 O=output BR2_DEFCONFIG=... defconfig
make -C buildroot-2024.02.7 O=output -j"${JOBS}"
```

```bash
cd hdmi_over_pl
./scripts/build_linux.sh          # JOBS=16 ./scripts/build_linux.sh — задать параллелизм
```

Первая сборка — **1–3 часа**: скачаются тарболы (тулчейн-компоненты, linux-xlnx ~280 МиБ, u-boot-xlnx, пакеты), соберётся кросс-gcc, потом всё остальное. Повторные — минуты: пересобирается только изменённое. Идеальное время перечитать часть 1.

> Если сборка упала — не паникуйте и не перезапускайте вслепую: Buildroot печатает имя пакета-виновника, его лог — в выводе выше. 90% падений первой сборки — нехватка host-зависимостей (список — в части 0.2).

### Артефакты

```
linux/output/images/
├── uImage              # ядро с U-Boot-заголовком
├── zynq-mini-revb.dtb  # наш Device Tree, скомпилированный
├── u-boot.img          # U-Boot proper
├── boot.bin            # SPL — ВНИМАНИЕ: без bitstream! (см. ниже)
├── rootfs.ext4         # корневая ФС, 256 МиБ
├── boot.vfat           # готовый FAT-раздел
├── sdcard.img          # ★ полный образ SD-карты
├── uEnv.txt, extlinux.conf
```

`sdcard.img` собрал тот самый стандартный `board/zynq/post-image.sh` из 5.3 утилитой **genimage**: декларативный конфиг описывает «раздел 1 — FAT с такими-то файлами, раздел 2 — rootfs.ext4», genimage строит образ с таблицей разделов. Записал на карту — получил готовую разметку, никакого ручного fdisk.

### Ложка дёгтя, переходящая в часть 6

Посмотрите ещё раз на `boot.bin` в листинге. Это **SPL и только SPL** — U-Boot-овский `spl/boot.bin` из 5.3. BootROM его загрузит, SPL поднимет DDR (с нашим ps7_init — спасибо части 4)… а **bitstream в PL заливать неоткуда**: в этом файле его нет, и на FAT-разделе его нет. Конвейер останется пустой логикой, HDMI — чёрным.

Собрать правильный `BOOT.BIN` — с SPL, bitstream'ом и U-Boot в одном контейнере — работа утилиты bootgen и тема следующей, короткой части 6.
