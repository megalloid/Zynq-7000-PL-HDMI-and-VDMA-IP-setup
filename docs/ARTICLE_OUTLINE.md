# Оглавление статьи: «Консоль Linux на HDMI через PL Zynq-7000 — от идеи до результата»

> Формат: одна большая статья (longread, Habr).
> Аудитория: новички в Zynq — объясняем основы (TMDS, VDMA, boot flow, device tree).
> Vivado: создание дизайна через GUI со скриншотами + готовые TCL-скрипты как воспроизводимый итог.
> Плата: Zynq Mini Rev.B (`xc7z020clg400-2`, 512 MiB DDR3).

---

## Часть 0. Введение

### 0.1. Идея и постановка задачи
- Что хотим получить: системная консоль Linux (login prompt, вывод ядра) на HDMI-мониторе,
  при этом HDMI-разъём платы разведён напрямую на пины PL — никакого «готового» видеовыхода у Zynq нет.
- Почему это интересно: на Zynq-7000 видео — это не «включить опцию», а полноценный
  конвейер в FPGA + поддержка со стороны Linux. Задача проходит через все слои:
  схема → RTL/Block Design → загрузчик → ядро → userspace.
- Демонстрация результата (фото/видео: монитор с boot-логом и login prompt).

### 0.2. Что понадобится
- Аппаратура: плата, SD-карта, USB-UART, HDMI-монитор, (опционально) USB-клавиатура, Ethernet.
- ПО: Vivado + Vitis (версия, путь установки), Buildroot 2024.02.7, пакеты хоста (Ubuntu/Debian).
- Уровень читателя: что нужно знать заранее (базовый Linux, общее представление об FPGA),
  а что объясним по ходу.

### 0.3. Общая карта маршрута
- Диаграмма всего пути: Vivado (bitstream + XSA) → extract ps7_init → Buildroot
  (U-Boot SPL + kernel + rootfs) → BOOT.BIN → SD → загрузка.
- Граф зависимостей шагов (кто от кого зависит, что пересобирать при изменениях).

---

## Часть 1. Теория: как вообще картинка попадает на HDMI

### 1.1. HDMI глазами электронщика: DVI и TMDS
- Физика интерфейса: 4 дифференциальные пары (3 data + clock), уровни TMDS.
- Почему мы делаем DVI-совместимый сигнал, а не «полный» HDMI (без audio/InfoFrames),
  и почему мониторам этого достаточно.
- TMDS-кодирование 8b/10b: зачем нужно (DC-баланс, переходы), как символы control/video
  разделяются, что такое serial clock = 10× (5× DDR) pixel clock.
- Возможности Series-7 для сериализации: OSERDES2, выходные буферы TMDS_33 — почему
  обычная 7-серия вообще способна «вытолкнуть» TMDS без внешнего трансмиттера.

### 1.2. Видеотайминги VESA: что такое 800×600@60
- Активная область, фронт/задний porch, sync-импульсы, полный кадр 1056×628.
- Расчёт пиксельного клока: 1056 × 628 × 60 ≈ 40 МГц.
- Почему для статьи выбран именно 800×600@60 (круглые 40 МГц без дробных делителей MMCM,
  скромная полоса памяти, совместимость с любым монитором).
- Таблица таймингов, которая дальше будет «прошита» в VTC и в hdmi-init.

### 1.3. Архитектура Zynq-7000: PS + PL
- Что такое Processing System (двухъядерный Cortex-A9, DDR-контроллер, MIO-периферия)
  и Programmable Logic (классическая FPGA-ткань Artix-7).
- Интерфейсы между мирами: AXI GP (PS-master — управление регистрами IP в PL),
  AXI HP (PL-master — быстрый доступ в DDR), FCLK (клоки из PS в PL), IRQ_F2P.
- Карта адресов: почему PL-периферия живёт в окне 0x4000_0000–0x7FFF_FFFF
  и как выбраны наши адреса (I2C 0x43C0_0000, VDMA 0x43C1_0000, VTC 0x43C2_0000).

### 1.4. Видеоконвейер в PL: из DDR в TMDS
- Сквозная схема: DDR (framebuffer) → AXI VDMA (MM2S) → AXI4-Stream →
  `v_axi4s_vid_out` → параллельный RGB + sync → `rgb2dvi` (Digilent) → TMDS-пины.
- Роль каждого блока:
  - **AXI VDMA** — DMA-движок, циклически вычитывающий кадр из DDR и отдающий поток пикселей;
  - **VTC (Video Timing Controller)** — генератор HSYNC/VSYNC/active video по таблице таймингов;
  - **v_axi4s_vid_out** — «стыковщик» потока данных и таймингов (буфер + синхронизация);
  - **rgb2dvi** — TMDS-кодер + OSERDES-сериализаторы.
- Протокол AXI4-Stream Video: tuser (start of frame), tlast (end of line), tdata (пиксель) —
  как поток «знает» о границах кадра.
- Клоковые домены: AXI 50 МГц / pixel 40 МГц / serial 200 МГц; зачем нужен MMCM (clk_wiz)
  и почему pixel и serial клоки обязаны быть фазово-связаны (один MMCM).

### 1.5. Как Linux рисует консоль: framebuffer и fbcon
- Что такое framebuffer: кусок памяти, где лежат пиксели; формат RGB888, stride.
- `simple-framebuffer`: «глупый» драйвер для случая, когда железо уже настроено
  кем-то другим — наш случай.
- fbcon: как ядро превращает /dev/fb0 в текстовую консоль tty, рендеринг шрифта.
- Разделение ответственности в нашем проекте: ядро пишет пиксели в зарезервированную
  память, а конвейер VDMA+VTC включает отдельная userspace-утилита `hdmi-init` —
  почему выбран такой путь (нет mainline-драйверов на Digilent IP) и какие есть альтернативы
  (патчи Digilent, DRM-драйвер, модуль ядра).

### 1.6. Как грузится Zynq: цепочка загрузки
- BootROM → SPL/FSBL → U-Boot → kernel → init: кто что делает.
- Роль `ps7_init`: инициализация клоков, DDR, MIO — генерируется Vivado,
  «зашивается» в первый загрузчик. Без него — нет памяти.
- Почему мы используем U-Boot SPL вместо классического FSBL (единая сборка в Buildroot,
  открытый код), и как bitstream попадает в FPGA на этапе загрузки (BOOT.BIN).
- Что такое Device Tree и зачем он U-Boot и ядру.

---

## Часть 2. Аппаратная часть: изучаем плату

### 2.1. Zynq Mini Rev.B: обзор
- Кристалл xc7z020clg400-2, DDR3 512 MiB, что разведено на плате
  (HDMI, SD, USB, Ethernet, QSPI, UART через Type-C).
- Где взять схему, как с ней работать.

### 2.2. Чтение схемы: HDMI-узел
- По схеме: TMDS-пары идут напрямую с банков PL на разъём, согласующие элементы,
  сигнал HDMI_OUT_EN (включение буфера/level shifter).
- Итоговая таблица распиновки:
  CLK H16/H17, D0 D19/D20, D1 C20/B20, D2 B19/A20, OUT_EN H18.
- Какие банки, какой VCCO, почему IOSTANDARD = TMDS_33.

### 2.3. Остальная периферия, которая нам нужна для загрузки
- SD-карта (boot + rootfs): MIO-линии, особенности слота TF1 (нет CD/WP).
- UART1 на MIO — отладочная консоль.
- Кратко: USB host (клавиатура для HDMI-консоли), Ethernet, QSPI — присутствуют
  в конфигурации PS, но подробный bring-up за рамками статьи.

---

## Часть 3. FPGA: создаём дизайн в Vivado (GUI, по шагам)

### 3.1. Создание проекта
- New Project, выбор part `xc7z020clg400-2`, структура каталогов проекта.
- Скриншоты каждого диалога.

### 3.2. Подключение Digilent IP (rgb2dvi)
- Откуда берём: клонирование `Digilent/vivado-library`.
- Settings → IP → Repository: добавляем путь, проверяем что rgb2dvi появился в каталоге.

### 3.3. Block Design: Processing System 7
- Создание BD, добавление ZYNQ7 Processing System, Run Block Automation
  (FIXED_IO, DDR наружу).
- Конфигурация PS7 под плату (Re-customize IP):
  - DDR: параметры памяти платы;
  - MIO: UART1, SD0, USB0 (+ reset на MIO7), GEM0 RGMII + MDIO (MIO52–53), QSPI;
  - Clock Configuration: FCLK_CLK0 = 50 МГц (AXI), FCLK_CLK1 = 100 МГц (опорный для MMCM);
  - PS-PL: включаем M_AXI_GP0, S_AXI_HP0, IRQ_F2P.
- Скриншоты каждой вкладки + пояснение, откуда взялось каждое значение (схема платы).

### 3.4. Клоки и сбросы
- clk_wiz (MMCM): вход 100 МГц → clk_out1 = 40 МГц (pixel), clk_out2 = 200 МГц (serial);
  параметры MMCM (mult 10, делители 25 и 5), locked, reset active-low.
- Два proc_sys_reset: домен AXI (50 МГц) и домен pixel (40 МГц), подключение
  FCLK_RESET0_N и locked.
- Врезка-теория: зачем отдельный reset на каждый клоковый домен.

### 3.5. Видеоконвейер: VDMA → vid_out → VTC → rgb2dvi
- **AXI VDMA**: только MM2S-канал, 1 framestore, tdata 24 бита — каждый параметр с объяснением.
- **Video Timing Controller**: generation only, ввод таймингов 800×600
  (HACTIVE/HTOTAL/HSYNC и т.д. — отсылка к таблице из части 1.2).
- **AXI4-Stream to Video Out**: режим, подключение vtiming_in, связка `vtg_ce ↔ gen_clken`
  (зачем vid_out «тормозит» VTC — синхронизация потока и генератора).
- **rgb2dvi**: kGenerateSerialClk = false (клок берём из общего MMCM — фазовое выравнивание),
  kClkRange, active-low reset.
- Константы (xlconstant) для clken/aclken/fid.
- Полная схема соединений по доменам: что на 50 МГц, что на 40/200 МГц.
- Скриншот итогового Block Design.

### 3.6. AXI-инфраструктура и адресация
- SmartConnect GP0 → {VDMA lite, VTC ctrl, (I2C)}; отдельный SmartConnect VDMA → HP0
  (заодно AXI4→AXI3 конверсия).
- Address Editor: назначаем детерминированные адреса 0x43C0_0000 / 0x43C1_0000 / 0x43C2_0000 —
  почему важно зафиксировать (они захардкожены в DTS и hdmi-init).
- IRQ: xlconcat → IRQ_F2P (на будущее, для драйверов).

### 3.7. Внешние порты, wrapper и constraints
- Создание портов hdmi_clk_p/n, hdmi_data_p/n[2:0]; Validate Design.
- HDL Wrapper поверх BD; верхний модуль `zynq_mini_hdmi_top` (что в нём: обвязка
  HDMI_OUT_EN, I2C-пады).
- XDC-файл: PACKAGE_PIN + IOSTANDARD TMDS_33 для всех пар, OUT_EN; построчный разбор.

### 3.8. Синтез, имплементация, bitstream
- Generate Bitstream; на что смотреть в логах: timing summary (serial 200 МГц домен!),
  critical warnings, utilization.
- Типичные ошибки на этом этапе и их причины.

### 3.9. Экспорт аппаратной платформы (XSA)
- File → Export → Export Hardware (include bitstream) → `zynq_mini_hdmi.xsa`.
- Что внутри XSA: bitstream, hwh, ps7_init — и зачем это всё дальше.

### 3.10. Врезка: то же самое одним скриптом
- Краткий обзор TCL-автоматизации проекта (`create_project.tcl`, `build_bitstream.tcl`,
  `build_all.sh`): GUI — для понимания, TCL — для воспроизводимости и CI.
- Ссылка на репозиторий с готовыми скриптами.

---

## Часть 4. Мост между мирами: достаём ps7_init из XSA

### 4.1. Зачем это нужно
- Напоминание из части 1.6: SPL должен поднять DDR/клоки/MIO, параметры — у Vivado.
- Что будет без этого шага: SPL соберётся с fallback ps7_init от ZC702 и повиснет
  на инициализации DRAM (реальный симптом: «Please RESET the board»).

### 4.2. Извлечение через XSCT
- Скрипт `extract_xsa.sh`: что делает (openhw / распаковка), что получаем:
  `system.bit`, `ps7_init.tcl`, `ps7_init_gpl.c/h`.
- Куда эти файлы поедут дальше (U-Boot board dir — часть 5).

---

## Часть 5. Linux: собираем систему в Buildroot

### 5.1. Знакомство с Buildroot
- Что это и почему он, а не Yocto/PetaLinux (простота, прозрачность, скорость для новичка).
- Концепции: defconfig, пакеты, rootfs overlay, post-build скрипты.
- Механизм BR2_EXTERNAL: держим всё своё (DTS, конфиги, пакеты) вне дерева Buildroot —
  структура `linux/external/` нашего проекта (external.desc, Config.in, external.mk).

### 5.2. Скелет: скачиваем Buildroot, создаём external tree
- Пошагово: tarball 2024.02.7, каталоги board/configs/dts/package.
- Запуск `make BR2_EXTERNAL=... defconfig` — проверяем, что external подхватился.

### 5.3. Главный defconfig: разбор построчно
- Архитектура: Cortex-A9, NEON/VFP, glibc.
- Kernel: tarball linux-xlnx (xlnx_rebase_v6.1), базовый `xilinx_zynq` defconfig +
  наш fragment, uImage с LOADADDR.
- U-Boot: tarball u-boot-xlnx, `xilinx_zynq_virt` + fragment, SPL (`spl/boot.bin`),
  кастомный DTS.
- rootfs ext4, host-инструменты (genimage, mtools, dosfstools), полезные пакеты
  (dropbear, fbset, i2c-tools).

### 5.4. U-Boot SPL: учим загрузчик нашей плате
- Хук в external.mk №1: регистрация `zynq-mini-revb.dtb` в `arch/arm/dts/Makefile` U-Boot.
- Хук №2: копирование `ps7_init_gpl.c/h` из `fpga/xsa_extracted/` в
  `board/xilinx/zynq/zynq-mini-revb/` — как U-Boot сам находит ps7_init по DEVICE_TREE.
- uboot.fragment: что включаем/выключаем и зачем.
- Теория-врезка: путь SPL → u-boot.img, переменные окружения, distro boot / uEnv.txt.

### 5.5. Device Tree: сердце конфигурации
Построчный разбор `zynq-mini-revb.dts`:
- `chosen/bootargs`: два console= (tty0 — HDMI fbcon, ttyPS0 — UART), root=, отладочные опции.
- `memory@0` и `reserved-memory`: выделяем 2 MiB под framebuffer @ 0x1E000000,
  `no-map` — почему именно конец DDR и как выбирался адрес (не пересекаться с kernel/u-boot/DTB).
- `bootph-all` метки для SPL (uart1, clkc, slcr, sdhci0) — зачем SPL'у узлы DT.
- Периферия PS: sdhci0 (особенности слота — broken-cd), gem0 (нюанс с compatible
  и RGMII — реальные грабли), usb0 + gpio-hog для VBUS/PHY-reset, qspi.
- `amba_pl`: узел `simple-framebuffer` (адрес, 800×600, stride 2400, формат r8g8b8) —
  связь каждого поля с тем, что мы сделали в FPGA; нюанс порядка байт RGB/BGR
  и почему для консоли это неважно.

### 5.6. Kernel fragment: конфиг ядра
- Что включаем: CONFIG_FB_SIMPLE, CONFIG_FRAMEBUFFER_CONSOLE, шрифты, HID/USB-клавиатура.
- Как Buildroot накладывает fragment на базовый defconfig.

### 5.7. Пакет hdmi-init: оживляем конвейер из userspace
- Постановка: ядро дало /dev/fb0 (simple-framebuffer), но VDMA и VTC в PL стоят —
  на экране ничего. Кто-то должен записать регистры.
- Разбор `hdmi-init.c`:
  - доступ к PL через `/dev/mem` + mmap — как это работает и какие риски;
  - программирование VTC: reset, тайминги (те же 1056×628), полярности, enable;
  - программирование VDMA MM2S: reset, park pointer, адрес framebuffer, stride/HSIZE,
    RUN, запись VSIZE как триггер старта;
  - проверка статусов (halted, error bits), очистка framebuffer.
- Оформление как Buildroot-пакет: Config.in, hdmi-init.mk — анатомия минимального пакета.
- Честное обсуждение: userspace-инициализация vs «правильный» драйвер ядра/DRM —
  компромиссы и куда развивать.

### 5.8. Rootfs overlay и init-скрипты
- `S05hdmi-init`: запуск hdmi-init на старте системы (порядок относительно getty).
- `S04usb-gpio`: VBUS для клавиатуры.
- post-build.sh: добавляем `getty tty1` в inittab — собственно login prompt на HDMI.
- uEnv.txt / extlinux.conf: как U-Boot находит ядро и DTB.

### 5.9. Сборка
- `./scripts/build_linux.sh`: что делает по шагам, сколько ждать, JOBS.
- Обзор артефактов: uImage, dtb, u-boot.img, boot.bin (SPL-only!), rootfs.ext4,
  boot.vfat, sdcard.img.
- Как genimage собирает sdcard.img (genimage.cfg: FAT + ext4 разделы).

---

## Часть 6. BOOT.BIN: финальная сборка загрузчика

### 6.1. Почему boot.bin из Buildroot недостаточно
- В нём только SPL — bitstream никто не загрузит.
- Формат BOOT.BIN и роль bootgen.

### 6.2. Собираем BOOT.BIN
- BIF-файл: `[bootloader] u-boot-spl.elf` + `system.bit` + `u-boot.img` —
  порядок и смысл каждой строки.
- Скрипт `make_boot_bin.sh`, запуск bootgen из Vivado.
- В какой момент загрузки FPGA получает bitstream.

---

## Часть 7. SD-карта и первый запуск

### 7.1. Запись образа
- lsblk, предостережение про dd, запись sdcard.img.
- Подмена boot.bin → BOOT.BIN на FAT-разделе.
- Итоговое содержимое разделов (таблица).

### 7.2. Подключение и boot mode
- Переключатель SW1 (MIO4/MIO5): SD-режим; слот TF1.
- Подключаем UART (115200 8N1), HDMI, клавиатуру, питание.

### 7.3. Первая загрузка: читаем лог
- Аннотированный boot-лог: U-Boot SPL → U-Boot → Starting kernel →
  systemd-free init → `Starting HDMI pipeline: OK` → login.
- Что в этот момент происходит на HDMI: момент появления fbcon.
- Фото монитора с консолью — кульминация статьи.

### 7.4. Проверяем результат
- `cat /proc/fb`, devmem-проверка регистров VTC (0x7) и VDMA (0x10001).
- `echo "Hello HDMI" > /dev/tty1`, логин с USB-клавиатуры.
- Тест графики: заливка /dev/fb0, fbset.

---

## Часть 8. Сквозной разбор: путь одного символа

- Финальная «собирающая» глава: проследить путь от `printk`/нажатия клавиши до
  свечения пикселя: tty → fbcon → запись в RAM @ 0x1E000000 → VDMA burst по HP0 →
  AXI4-Stream → vid_out → RGB+sync → TMDS → монитор.
- Одна большая диаграмма всей системы (HW + SW слои).
- Ретроспектива: какие решения были компромиссами и как сделать «по-взрослому»
  (DRM-драйвер, динамический pixel clock, EDID, другие разрешения).

---

## Часть 9. Если что-то пошло не так (краткий troubleshooting)

- HDMI «No signal»: чеклист — bitstream? hdmi-init отработал? регистры VTC/VDMA?
- SPL «Please RESET the board» — забытый extract_xsa.
- Чёрный экран при живом UART — fbcon/getty/inittab.
- Ethernet «Could not attach PHY» — нюанс compatible в DTS (отсылка к 5.5).
- Шпаргалка пересборки: что перезапускать при изменении FPGA / DTS / rootfs.

---

## Часть 10. Заключение

- Что получилось, чему научились (полный вертикальный срез embedded-стека).
- Идеи развития: DRM-драйвер, X/Wayland, динамические разрешения через EDID + dynclk,
  второй framebuffer и double buffering.
- Ссылки: репозиторий проекта, Digilent vivado-library, документация Xilinx
  (PG020 VDMA, PG016 VTC, PG044 vid_out, UG585 TRM), статьи-вдохновители.

---

## Приложения

- **A.** Полная таблица распиновки HDMI и XDC-файл.
- **B.** Таблица регистров VDMA/VTC, используемых hdmi-init.
- **C.** Полные листинги ключевых файлов (defconfig, DTS, external.mk, BIF).
- **D.** Команды полного цикла сборки «одним экраном».
