# Часть 3. FPGA: создаём дизайн в Vivado

Пришло время строить. В этой главе мы соберём в Vivado весь видеоконвейер из части 1.4 — от блока PS7 до TMDS-портов, — прогоним синтез и имплементацию и получим два артефакта, ради которых всё затевалось:

- **bitstream** — прошивка PL;
- **`zynq_mini_hdmi.xsa`** — архив «аппаратной платформы», из которого софтовая ветка (части 4–5) возьмёт и bitstream, и параметры инициализации PS.

Глава написана в GUI-стиле: каждый шаг — руками через интерфейс Vivado, со скриншотами. Это осознанно: один раз пройдя путь мышкой, вы будете понимать, *что именно* делает каждая строчка TCL-скриптов, которые мы покажем в финале главы (3.10) и которыми будете пользоваться при пересборках.

> Версия Vivado в статье — 2025.2; всё описанное работает и в 2022.2+, отличаются только мелочи в диалогах. Установка Vivado за рамками статьи — считаем, что `vivado` запускается.

---

## 3.1. Создание проекта

Запускаем Vivado, на стартовом экране — **Create Project**.

*[Скриншот: стартовое окно Vivado, кнопка Create Project]*

Мастер по шагам:

1. **Project Name.** Имя `zynq_mini_hdmi`, расположение — каталог `fpga/vivado` внутри проекта. Галочку «Create project subdirectory» — снять, если указали путь с именем проекта, либо оставить — главное, чтобы итоговый `.xpr` оказался в `fpga/vivado/`.
2. **Project Type.** «RTL Project», галочку «Do not specify sources at this time» — **поставить**: исходники добавим позже осмысленно.
3. **Default Part.** Самый ответственный экран. Вкладка **Parts**, в фильтр вбиваем `xc7z020clg400-2` и выбираем ровно его — ту самую маркировку, которую мы расшифровали в части 2.1. Ошибка в speed grade или корпусе обнаружится в лучшем случае на этапе constraints, в худшем — платой, которая не стартует.

*[Скриншот: выбор part xc7z020clg400-2]*

**Finish** — перед нами пустой проект.

### Структура каталогов, о которой стоит договориться сразу

Vivado-проект — это куча генерируемых файлов, которые не стоит хранить в git. Удобная дисциплина (её придерживается и репозиторий статьи):

```
fpga/
├── constraints/   # XDC — рукописный, в git
├── src/           # Verilog top — рукописный, в git
├── ip/repo/       # клон Digilent vivado-library
├── scripts/       # TCL для воспроизводимой пересборки (3.10)
└── vivado/        # сам проект Vivado — генерируется, в .gitignore
```

Рукописного в FPGA-части у нас будет удивительно мало: один top-модуль, один XDC и блок-дизайн.

---

## 3.2. Подключаем Digilent IP (rgb2dvi)

TMDS-кодер `rgb2dvi` (раздел 1.4) не входит в поставку Vivado — это открытый IP от Digilent. Забираем всю их библиотеку:

```bash
cd fpga
mkdir -p ip/repo
git clone --depth 1 https://github.com/Digilent/vivado-library.git ip/repo/vivado-library
```

Теперь говорим Vivado, где искать дополнительные IP: **Tools → Settings → Project Settings → IP → Repository**, кнопка **+**, указываем `fpga/ip/repo/vivado-library`. Vivado просканирует каталог и отчитается, сколько IP нашёл.

*[Скриншот: Settings → IP → Repository с добавленным путём и списком найденных IP]*

Проверка: открываем IP Catalog (**Window → IP Catalog**), в поиске — `rgb2dvi`. Должен найтись `RGB to DVI Video Encoder (Source)` в группе Digilent. Если нет — путь указан не до того уровня (нужен корень репозитория или его подкаталог `ip/`).

> В библиотеке Digilent рядом лежит и `axi_dynclk` — программируемый генератор пиксельного клока. Он нужен для динамической смены разрешений; в нашем дизайне с одним фиксированным режимом обойдёмся обычным `clk_wiz` (решение из части 1.2). Запомните, что `axi_dynclk` существует, — это первый кандидат на «уровень 2» проекта.

---

## 3.3. Block Design: Processing System 7

### Создаём диаграмму и добавляем PS

**IP Integrator → Create Block Design**, имя — `system` (имя попадёт в названия генерируемых файлов, менять его потом муторно).

На пустой диаграмме — кнопка **+** (Add IP), ищем «ZYNQ7 Processing System», добавляем. Сверху появится зелёная полоска подсказки **Run Block Automation** — соглашаемся с настройками по умолчанию: автоматика выведет наружу интерфейсы `DDR` и `FIXED_IO` (физические ножки памяти и MIO). Галочку «Apply Board Preset» — **снять**, если предлагается: пресета нашей платы у Vivado нет, всю конфигурацию вводим сами.

*[Скриншот: PS7 на диаграмме после block automation]*

### Конфигурация PS7: переносим таблицу из части 2

Двойной клик по блоку — открывается **Re-customize IP**, гигантский конфигуратор PS. Идём по разделам; источник каждого значения — сводная таблица из части 2.3.

**PS-PL Configuration:**

- `HP Slave AXI Interface → S AXI HP0 interface` — **включить**. Это 64-битная дверь в DDR для VDMA.
- `GP Master AXI Interface → M AXI GP0 interface` — включена по умолчанию, проверяем. Это «пульт управления» регистрами.

**Peripheral I/O Pins (или MIO Configuration → I/O Peripherals)** — включаем периферию и сверяем ножки:

| Что включаем | Параметр | Значение |
|--------------|----------|----------|
| Quad SPI | QSPI, Single SS, Feedback Clk | MIO 1–6, FBCLK MIO 8 |
| Ethernet 0 | + MDIO | MIO 16–27, MDIO MIO 52–53 |
| USB 0 | + Reset | MIO 28–39, **Reset = MIO 7** |
| SD 0 | без CD/WP/Power | MIO 40–45 |
| SD 1 | без CD/WP/Power | MIO 10–15 |
| UART 1 | | MIO 48–49 |
| GPIO | GPIO MIO | (для MIO 9 — VBUS, часть 5) |

*[Скриншот: таблица MIO с включённой периферией]*

Здесь же, в табличке MIO внизу, выставляем **напряжения банков**: Bank 0 (MIO 0–15) — LVCMOS 3.3V, Bank 1 (MIO 16–53) — LVCMOS 1.8V. Помните предупреждение из 2.3: перепутанное напряжение банка — неработающая периферия, и узнаете вы об этом только на плате.

**DDR Configuration:**

- Memory Type: DDR3
- **Memory Part: MT41J256M16 RE-125**
- **DDR Bus Width: 16 Bit**
- Effective DRAM Bus Width: остаётся 16 бит, ECC — Disabled.

Vivado подставит тайминги чипа из своей базы. Если бы наша плата требовала ручных параметров (длины дорожек, board delays) — вводили бы их здесь же, на вкладке Board Delay; для Zynq Mini работают значения по умолчанию.

*[Скриншот: DDR Configuration с выбранным чипом]*

**Clock Configuration:**

- Input Frequency: **33.333333 МГц** (кварц платы, часть 2.1);
- CPU Clock Ratio: 6:2:1 (по умолчанию);
- PL Fabric Clocks:
  - **FCLK_CLK0 = 50 МГц** — тактирование всей AXI-логики;
  - **FCLK_CLK1 = 100 МГц** — включить, это опора для нашего видео-MMCM (часть 1.4).

*[Скриншот: Clock Configuration, два FCLK]*

**Interrupts:** включаем `Fabric Interrupts → PL-PS → IRQ_F2P[15:0]` — линии прерываний из PL (пригодятся для будущих драйверов, раздел 1.3).

**OK** — Vivado пересчитает блок. На диаграмме у PS7 появятся порты `S_AXI_HP0`, `FCLK_CLK0/1`, `IRQ_F2P`.

> **Самое важное в этом разделе** — невидимое: всё, что вы сейчас ввели (DDR-тайминги, MIO, PLL), Vivado превратит в `ps7_init_gpl.c` при экспорте платформы (3.9). Эти файлы потом оживят память в U-Boot SPL (части 1.6 и 4). Конфигурация PS — это не «настройка для симуляции», это будущий код вашего загрузчика.

---

## 3.4. Клоки и сбросы

### clk_wiz: фабрика пиксельного и последовательного клоков

Add IP → **Clocking Wizard** (`clk_wiz`), имя экземпляра `clk_wiz_pixel`. Двойной клик, настраиваем:

Вкладка **Clocking Options**:
- Primitive: **MMCM**;
- Primary Input Clock: 100.000 МГц, Source: Global buffer (клок придёт проводом с FCLK_CLK1, а не с ножки).

Вкладка **Output Clocks**:
- `clk_out1` — **40.000 МГц** (пиксельный);
- `clk_out2` — включить, **200.000 МГц** (последовательный, 5× для OSERDES DDR — раздел 1.1);
- внизу: `Reset Type` — **Active Low** (порт станет называться `resetn`), `locked` — включён.

*[Скриншот: Output Clocks со значениями 40 и 200]*

Загляните на вкладку с результатами расчёта: MMCM возьмёт VCO = 100 × 10 = 1000 МГц и поделит на 25 и на 5. Целые коэффициенты, оба выхода с одного VCO — та самая фазовая привязка, ради которой мы отказались от внутреннего MMCM в rgb2dvi (часть 1.4).

### Два proc_sys_reset: по сбросу на домен

Add IP → **Processor System Reset**, дважды:

- `rst_axi_50M` — сброс домена AXI;
- `rst_pixel_40M` — сброс пиксельного домена.

Конфигурировать в них нечего — вся суть в подключении (поможет таблица доменов из 1.4):

| Подключение | Куда |
|-------------|------|
| `FCLK_CLK0` → | `rst_axi_50M/slowest_sync_clk` |
| `FCLK_RESET0_N` → | `rst_axi_50M/ext_reset_in` |
| `clk_wiz_pixel/clk_out1` → | `rst_pixel_40M/slowest_sync_clk` |
| `FCLK_RESET0_N` → | `rst_pixel_40M/ext_reset_in` |
| `clk_wiz_pixel/locked` → | `rst_pixel_40M/dcm_locked` |

Подключение `locked → dcm_locked` — маленькая, но содержательная деталь: пиксельный домен будет удерживаться в сбросе, **пока MMCM не захватил частоту**. Без этого vid_out и rgb2dvi могли бы «проснуться» на ещё плавающем клоке.

Сам clk_wiz тоже надо запитать и сбросить:

- `FCLK_CLK1` → `clk_wiz_pixel/clk_in1`;
- `rst_axi_50M/peripheral_aresetn` → `clk_wiz_pixel/resetn`.

Провода на диаграмме тянутся просто: навести курсор на ножку (появится карандаш), нажать и вести до цели. Подсказка для длинных цепей: правый клик по ножке → **Make Connection** — выбор цели из списка.

---

## 3.5. Видеоконвейер: VDMA → vid_out → VTC → rgb2dvi

Добавляем четыре блока конвейера. Для каждого — конфигурация с объяснением, почему именно так (вся логика — из части 1.4).

### AXI VDMA

Add IP → **AXI Video Direct Memory Access**. Двойной клик:

| Параметр | Значение | Почему |
|----------|----------|--------|
| Enable Read Channel (MM2S) | ✔ | вывод из памяти — наш случай |
| Enable Write Channel (S2MM) | ✘ | захват видео не нужен; экономим ~половину блока |
| Frame Buffers | **1** | один буфер, режим park: консоли double buffering не нужен |
| Memory Map Data Width | 64 | по ширине HP-порта |
| **Stream Data Width (MM2S)** | **24** | RGB888 — пиксель целиком за такт |
| Read Burst Size | 16 | длина burst-чтений из DDR |
| GenLock | отключён (Master/None) | синхронизировать VDMA не с чем — темп задаёт vid_out обратным давлением tready |

*[Скриншот: конфигурация VDMA]*

### Video Timing Controller (VTC)

Add IP → **Video Timing Controller**:

- вкладка Detection/Generation: **Enable Generation — ✔**, Enable Detection — ✘ (метроном, а не измеритель — 1.4);
- Max Clocks Per Line / Max Lines — можно оставить дефолт;
- вкладка **Default/Constant Generator Timing** — вводим нашу таблицу из 1.2:

| Поле конфигуратора | Значение |
|--------------------|----------|
| Horizontal Active Size | 800 |
| Horizontal Frame Size | 1056 |
| Horizontal Sync Start / End | 840 / 968 |
| Vertical Active Size | 600 |
| Frame Size (F0/F1) | 628 |
| Vertical Sync Start / End | 601 / 605 |

*[Скриншот: тайминги в конфигураторе VTC]*

> Эти же числа умеет записать в VTC и софт через AXI-регистры — наш `hdmi-init` в части 5 именно это и делает. Зачем тогда вводить их здесь? Чтобы у блока был корректный режим сразу после сброса: полезно при отладке (паттерн-тест без процессора) и страхует от «полудефолтного» состояния.

### AXI4-Stream to Video Out

Add IP → **AXI4-Stream to Video Out**. Ключевые параметры:

- **Timing Mode: Slave** — темп задаёт внешний VTC (vid_out лишь подстраивается и притормаживает его через vtg_ce);
- Clock Mode: Independent; FIFO Depth — 1024 по умолчанию (буфер сглаживания между VDMA и развёрткой).

### rgb2dvi

Add IP → **RGB to DVI Video Encoder**:

| Параметр | Значение | Почему |
|----------|----------|--------|
| TMDS clock range | < 80 МГц (kClkRange = 1) | наши 40 МГц |
| **Generate SerialClk internally** | **✘ (false)** | оба клока подаём от своего MMCM — часть 1.4 |
| Reset active high | ✘ | будем подавать `aresetn` от proc_sys_reset |

*[Скриншот: конфигурация rgb2dvi]*

### Соединяем конвейер

Сначала — потоковые интерфейсы (толстые стрелки на диаграмме, тянутся одним движением):

```
axi_vdma_0/M_AXIS_MM2S   ──►  v_axi4s_vid_out_0/video_in
v_tc_0/vtiming_out       ──►  v_axi4s_vid_out_0/vtiming_in
v_axi4s_vid_out_0/vid_io_out ──► rgb2dvi_0/RGB
```

Затем — **критическая обратная связь**, про которую предупреждала часть 1.4:

```
v_axi4s_vid_out_0/vtg_ce ──► v_tc_0/gen_clken
```

Без неё дизайн пройдёт все проверки и даже иногда будет показывать картинку — «иногда» здесь ключевое слово. Не пропустите.

Теперь клоки, по таблице доменов из 1.4. Домен AXI (FCLK_CLK0, 50 МГц):

- `axi_vdma_0/s_axi_lite_aclk` (регистры) и `axi_vdma_0/m_axi_mm2s_aclk` (чтение DDR);
- `v_tc_0/s_axi_aclk`;
- `processing_system7_0/M_AXI_GP0_ACLK` и `S_AXI_HP0_ACLK` (клоки портов самого PS!).

Домен pixel (clk_out1, 40 МГц):

- `axi_vdma_0/m_axis_mm2s_aclk` (потоковый выход — вот она, граница CDC внутри VDMA);
- `v_tc_0/clk`, `v_axi4s_vid_out_0/aclk`, `rgb2dvi_0/PixelClk`.

И одиночный `clk_wiz_pixel/clk_out2` (200 МГц) → `rgb2dvi_0/SerialClk`.

Сбросы: `rst_axi_50M/peripheral_aresetn` → `axi_vdma_0/axi_resetn`, `v_tc_0/s_axi_aresetn`; `rst_pixel_40M/peripheral_aresetn` → `v_axi4s_vid_out_0/aresetn`, `v_tc_0/resetn`, `rgb2dvi_0/aRst_n`.

### Константы: статические входы

У vid_out и VTC есть входы разрешения, которые в полнофункциональных дизайнах дёргает логика, а у нас они должны быть просто «всегда включено». Add IP → **Constant** (`xlconstant`), значение 1, ширина 1 — и разводим с него: `v_axi4s_vid_out_0/aclken`, `vid_io_out_ce`, `v_tc_0/clken`, `s_axi_aclken`. Второй Constant со значением 0 — на вход `fid` (field id: признак поля чересстрочной развёртки; у нас прогрессивная, поэтому константный 0).

*[Скриншот: фрагмент диаграммы с конвейером и константами]*

---

## 3.6. AXI-инфраструктура и адреса

### Два SmartConnect

Конвейер собран, но он «висит в воздухе»: регистры блоков не достижимы для процессора, а VDMA не дотянется до памяти. Соединяем миры — Add IP → **AXI SmartConnect**, дважды:

- `axi_smc` — управляющий: 1 slave-вход (S00_AXI ← `M_AXI_GP0` процессора), **3 master-выхода**: M00 → `axi_vdma_0/S_AXI_LITE`, M01 → `v_tc_0/ctrl` (третий выход — для опционального I2C-блока, см. врезку ниже; если его не добавляете, хватит NUM_MI = 2);
- `axi_smc_hp` — потоковый: 1×1, `axi_vdma_0/M_AXI_MM2S` → `processing_system7_0/S_AXI_HP0`.

Зачем второй, отдельный SmartConnect на одну-единственную связь? Во-первых, разделение управляющего и потокового трафика — гигиена (конфигурационные транзакции не толкаются с видео-burst'ами). Во-вторых, SmartConnect прозрачно преобразует протоколы: HP-порт Zynq — это AXI3, VDMA говорит на AXI4 — конвертер достаётся бесплатно.

Клоки обоих SmartConnect — FCLK_CLK0, сбросы — от `rst_axi_50M`.

> **Почему не Run Connection Automation?** Зелёная полоска Vivado охотно сделает всё это за вас — и SmartConnect'ы, и сбросы. Для обучения полезнее руками; к тому же автоматика любит развести один общий interconnect на всё, а нам важна топология. Но если что-то не сходится — автоматика как подсказка легальна: посмотрите, что она сделала, и поправьте.

### Address Editor: прибиваем адреса гвоздями

Окно **Address Editor** (вкладка рядом с Diagram). Сейчас там «Unassigned» либо адреса, расставленные автоматикой. Делаем **Assign All**, а затем редактируем offset'ы вручную:

| Сегмент | Offset | Range |
|---------|--------|-------|
| `axi_vdma_0/S_AXI_LITE` | **0x43C1_0000** | 64K |
| `v_tc_0/ctrl` | **0x43C2_0000** | 64K |
| (опц.) i2c | 0x43C0_0000 | 64K |
| `S_AXI_HP0/HP0_DDR_LOWOCM` | 0x0000_0000 | 512M |

*[Скриншот: Address Editor с финальными адресами]*

Последняя строка — окно, через которое VDMA видит DDR: весь диапазон памяти, чтобы буфер по адресу `0x1E00_0000` был достижим.

Напомню мотивацию из части 1.3: эти offset'ы — контракт с софтом. `0x43C1_0000` и `0x43C2_0000` дословно появятся в Device Tree (часть 5.5) и в `#define` нашего `hdmi-init.c` (часть 5.7). Поэтому никакой автоматики — только явные значения. После любой пересборки BD стоит заглянуть сюда и проверить, что адреса не «переехали».

### Прерывания

Add IP → **Concat** (`xlconcat`), 2 входа: In0 — свободен (или irq нашего I2C), In1 ← `axi_vdma_0/mm2s_introut`; выход `dout` → `processing_system7_0/IRQ_F2P`. Сейчас прерывания никто не обслуживает (hdmi-init работает поллингом одного-единственного запуска), но линия в железе должна существовать *до* того, как она понадобится драйверу: добавить её потом — это пересборка bitstream.

> **Врезка: опциональный AXI I2C.** В репозитории проекта в BD добавлен ещё самодельный AXI-блок `i2c_master_axi` (адрес 0x43C0_0000, выведен на пины разъёма расширения T20/P20) — наследие соседнего OLED-проекта и задел под чтение EDID. На путь «консоль на HDMI» он не влияет; добавлять его или нет — на ваше усмотрение, дальше в статье он упоминаться почти не будет.

### Validate Design

Кнопка с галочкой (или F6) — **Validate Design**. Vivado проверит связность, клоковые домены интерфейсов, адресацию. Валидные предупреждения на этом этапе: «input not connected» для неиспользуемых входов (если что-то забыли из констант — вылезет здесь). Ошибок быть не должно.

*[Скриншот: успешный Validate Design]*

Сохраняем BD (Ctrl+S). Диаграмма готова — полюбуйтесь: **Regenerate Layout** разложит её красиво.

*[Скриншот: финальный Block Design целиком]*

---

## 3.7. Внешние порты, top-модуль и constraints

### Порты BD

Выход rgb2dvi должен покинуть диаграмму. Правый клик по ножке `rgb2dvi_0/TMDS_Clk_p` → **Make External** — на краю диаграммы появится порт. Повторяем для `TMDS_Clk_n`, `TMDS_Data_p[2:0]`, `TMDS_Data_n[2:0]`. Переименуем порты по-человечески (клик по порту → properties): `hdmi_clk_p`, `hdmi_clk_n`, `hdmi_data_p`, `hdmi_data_n`.

### Обёртка и наш собственный top

Правый клик по `system.bd` в Sources → **Create HDL Wrapper** → «Let Vivado manage». Получаем `system_wrapper.v` — автогенерируемый Verilog, инстанцирующий BD.

Можно было бы объявить wrapper топом и закончить. Но у платы есть мелочи, которым в BD неудобно: пин `HDMI_OUT_EN`, светодиоды, трёхстабильные I2C-пады. Поэтому пишем поверх **свой маленький top** — `fpga/src/zynq_mini_hdmi_top.v` (≈90 строк), который:

- инстанцирует `system_wrapper`, пробрасывая DDR/FIXED_IO/HDMI;
- **прижимает `hdmi_out_en_o` к единице** — тот самый ключ +5 В на разъёме из части 2.2: монитор должен видеть источник постоянно, управлять этим динамически незачем;
- вешает IOBUF'ы на пады I2C (если оставили опциональный блок) и моргает светодиодами.

Ключевые строки:

```verilog
module zynq_mini_hdmi_top (
    output wire        hdmi_clk_p,
    output wire        hdmi_clk_n,
    output wire [2:0]  hdmi_data_p,
    output wire [2:0]  hdmi_data_n,
    output wire        hdmi_out_en_o,
    /* ... DDR, FIXED_IO, LED ... */
);
    assign hdmi_out_en_o = 1'b1;   // +5V на HDMI-разъём: всегда включено

    system_wrapper u_bd (
        .hdmi_clk_p  (hdmi_clk_p),
        .hdmi_clk_n  (hdmi_clk_n),
        .hdmi_data_p (hdmi_data_p),
        .hdmi_data_n (hdmi_data_n),
        /* ... DDR, FIXED_IO ... */
    );
endmodule
```

Добавляем файл в проект (**Add Sources → Add or create design sources**) и назначаем топом: правый клик → **Set as Top** (Sources-дерево должно показать его жирным, с `system_wrapper` внутри).

### Constraints: таблица из части 2 становится XDC

**Add Sources → Add or create constraints**, создаём `zynq_mini_revb_hdmi.xdc`. Переносим таблицу пинов из 2.2 — построчно:

```tcl
# --- HDMI TMDS (банк 35) ---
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
```

Разбор каждой строки:

- `PACKAGE_PIN` — физический шарик корпуса из таблицы 2.2. Имя порта в `get_ports` должно **дословно** совпадать с портом top-модуля — опечатка здесь даст ошибку «port not found» на имплементации (и это хорошо: ошибки constraints, которые *не* ловятся, гораздо хуже);
- `IOSTANDARD TMDS_33` — тот самый токовый стандарт из 1.1; назначается на `P`-пин и `N`-пин пары одинаково;
- индексы `hdmi_data_*[0..2]` — порядок каналов B, G, R (часть 1.1): сверьтесь с таблицей, перепутанные индексы = перепутанные цвета.

Этого достаточно. Заметьте, чего в XDC **нет**: ни одного клокового constraint'а руками. Все клоки дизайна рождаются внутри (FCLK из PS, MMCM) — Vivado выводит их автоматически из конфигурации IP.

---

## 3.8. Синтез, имплементация, bitstream

Кнопка **Generate Bitstream** (Flow Navigator, внизу) — Vivado сам прогонит цепочку synthesis → implementation → write_bitstream. На нашем дизайне это 15–40 минут в зависимости от машины (предложит выбрать число потоков — дайте сколько не жалко).

Пока крутится — что проверять, когда закончится. Откройте **Implemented Design**, и первым делом:

### Timing Summary

**Reports → Timing → Report Timing Summary.** Интересуют три числа сверху: WNS, WHS, WPWS — все должны быть **положительными** (нет нарушений setup/hold/pulse width). Самый нагруженный домен нашего дизайна — 200 МГц serial: если где-то и будут проблемы, то там.

*[Скриншот: Timing Summary, все slack положительные]*

> Отрицательный WNS в нашем дизайне — почти всегда симптом ошибки сборки (не тот speed grade, лишняя логика в пиксельном домене), а не «не повезло с роутингом»: конвейер маленький и для xc7z020 тривиальный.

### Utilization

**Reports → Report Utilization.** Ориентиры для понимания масштаба: весь дизайн занимает порядка 10–15% LUT кристалла и несколько BRAM (FIFO в VDMA и vid_out). Это к вопросу «потянет ли»: видеоконвейер — лёгкая ноша, на 7z020 рядом поместится ещё много всего.

### Messages

Вкладка Messages, фильтр Critical Warnings. Допустимые в нашем потоке: предупреждения о незадействованных входах IP. Недопустимые и требующие разбирательства: всё со словами `IOSTANDARD`, `unconstrained`, `multiple driver`.

Артефакт этапа: `fpga/vivado/zynq_mini_hdmi.runs/impl_1/zynq_mini_hdmi_top.bit`. Но забирать его оттуда руками не придётся —

---

## 3.9. Экспорт аппаратной платформы: XSA

Финальный аккорд: **File → Export → Export Hardware**. В диалоге — **обязательно** выбрать «**Include bitstream**», имя файла — `zynq_mini_hdmi`, расположение — корень `fpga/`.

*[Скриншот: диалог Export Hardware с Include bitstream]*

Получаем `fpga/zynq_mini_hdmi.xsa`. Формально это ZIP; внутри — всё, что софтовому миру нужно знать о нашем железе:

| Файл внутри XSA | Что это | Кому нужно |
|------------------|---------|------------|
| `*.bit` | bitstream | в BOOT.BIN (часть 6) |
| **`ps7_init_gpl.c/h`** | инициализация PS: клоки, DDR, MIO | **U-Boot SPL (части 4–5)** |
| `ps7_init.tcl` | то же для отладчика | JTAG-сценарии |
| `*.hwh` | описание BD: блоки, адреса | генераторы device tree, отладка |

Вот и встретились две сущности из теории: конфигурация PS7, которую мы вводили в 3.3, теперь лежит сишным кодом в `ps7_init_gpl.c`, а адреса из Address Editor — в `.hwh`. XSA — это «свидетельство о рождении» нашей платформы, и весь следующий этап (часть 4) посвящён тому, чтобы аккуратно вскрыть этот архив.

**Чеклист готовности FPGA-этапа:**

- [ ] `fpga/zynq_mini_hdmi.xsa` существует и весит несколько мегабайт;
- [ ] Timing Summary — без нарушений;
- [ ] в Address Editor: VDMA = 0x43C1_0000, VTC = 0x43C2_0000;
- [ ] связь `vtg_ce → gen_clken` на месте (проверьте ещё раз!).

---

## 3.10. Врезка: то же самое одним скриптом

Всё, что мы сделали мышкой, в репозитории проекта закодировано в TCL — родном скриптовом языке Vivado. Каждое действие GUI имеет TCL-эквивалент (Vivado даже пишет его в консоль Tcl при каждом клике — подглядывайте туда, это лучший учебник):

| Что делали в GUI | TCL-эквивалент |
|------------------|----------------|
| Create Project (3.1) | `create_project zynq_mini_hdmi ./vivado -part xc7z020clg400-2` |
| IP Repository (3.2) | `set_property ip_repo_paths {...} [current_project]` |
| конфигурация PS7 (3.3) | `set_property -dict [list CONFIG.PCW_... ] $ps7` |
| провод на диаграмме | `connect_bd_net` / `connect_bd_intf_net` |
| Address Editor (3.6) | `set_property offset 0x43C10000 [get_bd_addr_segs ...]` |
| Generate Bitstream (3.8) | `launch_runs impl_1 -to_step write_bitstream` |
| Export Hardware (3.9) | `write_hw_platform -fixed -include_bit -force -file ...` |

В репозитории это три файла и обвязка:

```bash
cd fpga/scripts
./fetch_digilent_ip.sh    # клонирует Digilent vivado-library (3.2)
./run_vivado.sh -mode batch -source create_project.tcl   # 3.1–3.7: проект + BD + constraints
./run_vivado.sh -mode batch -source build_bitstream.tcl  # 3.8–3.9: synth → impl → XSA
# или всё разом:
./build_all.sh
```

`create_project.tcl` — это дословно наша глава: те же `CONFIG.*` у блоков, те же соединения, тот же Address Editor (в скрипте адреса прибиваются циклом по `get_bd_addr_segs` — с комментарием, почему именно эти значения). `build_bitstream.tcl` запускает synth/impl и в конце делает `write_hw_platform`.

Зачем это нужно, если GUI уже всё сделал:

1. **Воспроизводимость.** Каталог `vivado/` можно стереть в любой момент — проект восстанавливается из ~250 строк TCL за минуты. В git хранится текст, а не гигабайты кеша.
2. **Пересборки.** Дальше по статье будут циклы «поменял дизайн → пересобрал» (шпаргалка в части 9) — в batch-режиме это одна команда без кликов.
3. **Диффы.** Изменение «VDMA: 1 framestore → 3» в TCL — это диф в одну строку на code review. В GUI-проекте — «что-то поменялось в недрах .xpr».

Рекомендованный workflow: учиться и экспериментировать — в GUI, фиксировать результат — в TCL (выгрузить BD в скрипт можно командой `write_bd_tcl`).

---

На этом «железная» ветка почти закончена: у нас есть `zynq_mini_hdmi.xsa`, внутри которого лежат bitstream и будущий код инициализации памяти. Прежде чем уходить в Buildroot, нужно этот архив вскрыть и переложить его содержимое туда, где его найдёт U-Boot. Этому — короткая, но критически важная часть 4.
