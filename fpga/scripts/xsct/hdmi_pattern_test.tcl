# Bare-metal проверка HDMI pipeline через JTAG.
# Грузит FPGA, кладёт colorbars в DDR, программирует VTC и VDMA,
# и весь pipeline (VDMA → AXIS → v_axi4s_vid_out → rgb2dvi → TMDS)
# начинает выгонять цветные полосы на HDMI выход.
#
# Использование:
#   ./run_xsct.sh xsct/hdmi_pattern_test.tcl
#
# Перед запуском: ./gen_colorbars.py  (создаёт colorbars.raw)

set script_dir [file normalize [file dirname [info script]]]
set proj_root  [file normalize ${script_dir}/../..]
set xsa_dir    ${proj_root}/xsa_extracted
set fpga_scripts_dir [file normalize ${script_dir}/..]

set bit_file      ${xsa_dir}/system.bit
set ps7_init_tcl  ${xsa_dir}/ps7_init.tcl
set xsa_file      ${proj_root}/zynq_mini_hdmi.xsa
set pattern_file  ${fpga_scripts_dir}/colorbars.raw

# --- Параметры дизайна ----------------------------------------------------

set VDMA_BASE      0x43C10000
set VTC_BASE       0x43C20000
set FB_ADDR        0x0A000000   ;# адрес frame buffer в DDR (вне Linux/U-Boot)

set WIDTH          800
set HEIGHT         600
set BYTES_PER_PIX  3
set STRIDE         [expr {${WIDTH} * ${BYTES_PER_PIX}}]   ;# 2400
set HSIZE_BYTES    ${STRIDE}                              ;# 2400

# --- VTC регистры (xvtc_hw.h) --------------------------------------------
set VTC_CTL        0x000
set VTC_GASIZE     0x060   ;# Generator Active Size  (VAct<<16 | HAct)
set VTC_GPOL       0x06C   ;# Generator Polarity
set VTC_GHSIZE     0x070   ;# Generator HTotal
set VTC_GVSIZE     0x074   ;# Generator VTotal
set VTC_GHSYNC     0x078   ;# Generator HSync   (HEnd<<16 | HStart)
set VTC_GVBHOFF    0x07C   ;# Generator Vblank Hoffset
set VTC_GVSYNC     0x080   ;# Generator VSync   (VEnd<<16 | VStart)
set VTC_GVSHOFF    0x084   ;# Generator Vsync Hoffset

# bits CTL: SW=0x1, RU=0x2, GE=0x4
set VTC_CTL_VAL    [expr {0x1 | 0x2 | 0x4}]

# GPOL: ActiveVideo=4, HSync=8, VSync=10  (биты "active high")
# SVGA 800x600@60 — positive HSync, positive VSync.
set VTC_GPOL_VAL   [expr {0x4 | 0x8 | 0x10 | 0x20 | 0x40}]

# Тайминги (из create_project.tcl)
set GASIZE_VAL   [expr {(600 << 16) | 800}]    ;# 0x02580320
set GHSIZE_VAL   1056                          ;# 0x420
set GVSIZE_VAL   628                           ;# 0x274
set GHSYNC_VAL   [expr {(968 << 16) | 840}]    ;# 0x03C80348
set GVSYNC_VAL   [expr {(605 << 16) | 601}]    ;# 0x025D0259

# --- VDMA регистры (xaxivdma_hw.h) ---------------------------------------
# Базовые offsets для MM2S канала (TX): 0x00..0x1C
set VDMA_MM2S_CR     0x00
set VDMA_MM2S_SR     0x04
set VDMA_PARKPTR     0x28
# Frame-size регистры:
set VDMA_MM2S_VSIZE  0x50    ;# Запись запускает transfer!
set VDMA_MM2S_HSIZE  0x54
set VDMA_MM2S_STRIDE 0x58
set VDMA_MM2S_FRMBUF 0x5C

# --- helpers --------------------------------------------------------------
proc reg_w {addr val} {
    puts [format "  mwr 0x%08X 0x%08X" ${addr} ${val}]
    mwr -force ${addr} ${val}
}
# Возвращает значение регистра как integer.
proc reg_r {addr} {
    set raw [mrd -force ${addr}]
    set toks [regexp -all -inline {[0-9a-fA-F]+} ${raw}]
    if {[llength ${toks}] >= 2} {
        scan [lindex ${toks} 1] %x v
        return ${v}
    }
    return 0
}
proc reg_rhex {addr} {
    return [format 0x%08X [reg_r ${addr}]]
}

# --- main -----------------------------------------------------------------
if {![file exists ${bit_file}]} {
    puts "ERROR: ${bit_file} не найден. fpga/scripts/xsct/extract_xsa.sh"
    exit 1
}
if {![file exists ${pattern_file}]} {
    puts "ERROR: ${pattern_file} не найден. fpga/scripts/gen_colorbars.py"
    exit 1
}

connect
targets -set -nocase -filter {name =~ "*Cortex-A9 MPCore #0*"}

puts "→ rst -system + ps7_init"
rst -system
after 800
source ${ps7_init_tcl}
targets -set -nocase -filter {name =~ "*Cortex-A9 MPCore #0*"}
ps7_init
ps7_post_config

puts "→ Прошиваем FPGA: ${bit_file}"
fpga -file ${bit_file}

# loadhw регистрирует memory map (адреса PL AXI slaves) у hw_server.
# Без этого XSCT блокирует доступ к 0x43Cxxxxx с
# "PL AXI slave ports access is not allowed".
if {[file exists ${xsa_file}]} {
    puts "→ loadhw ${xsa_file}"
    loadhw -hw ${xsa_file} -mem-ranges [list {0x40000000 0xBFFFFFFF}]
} else {
    puts "WARN: XSA не найден (${xsa_file}). mwr в PL может блокироваться."
}

puts "→ Кладём color bars в DDR @ [format 0x%08X ${FB_ADDR}]"
dow -data ${pattern_file} ${FB_ADDR}
puts "  ${pattern_file} ([file size ${pattern_file}] bytes) загружен"

# Перепроверим — читаем первые 16 байт
puts "→ Проверяем DDR @ FB:"
puts -nonewline "  "
puts [mrd ${FB_ADDR} 4]

# --- VTC: enable generator (defaults уже зашиты при синтезе IP) ---------
puts "→ Программируем VTC @ [format 0x%08X ${VTC_BASE}]"
# Software reset сначала
reg_w [expr {${VTC_BASE} + ${VTC_CTL}}] 0x80000000
after 50
reg_w [expr {${VTC_BASE} + ${VTC_CTL}}] 0x00000000
after 50

# Прописываем timing-регистры явно (на случай если CONFIG.GEN_* применился только к defaults генератора, а не к runtime регистрам)
reg_w [expr {${VTC_BASE} + ${VTC_GASIZE}}]  ${GASIZE_VAL}
reg_w [expr {${VTC_BASE} + ${VTC_GPOL}}]    ${VTC_GPOL_VAL}
reg_w [expr {${VTC_BASE} + ${VTC_GHSIZE}}]  ${GHSIZE_VAL}
reg_w [expr {${VTC_BASE} + ${VTC_GVSIZE}}]  ${GVSIZE_VAL}
reg_w [expr {${VTC_BASE} + ${VTC_GHSYNC}}]  ${GHSYNC_VAL}
reg_w [expr {${VTC_BASE} + ${VTC_GVBHOFF}}] 0
reg_w [expr {${VTC_BASE} + ${VTC_GVSYNC}}]  ${GVSYNC_VAL}
reg_w [expr {${VTC_BASE} + ${VTC_GVSHOFF}}] 0

# Включаем: SW Enable + Reg Update + Generator Enable
reg_w [expr {${VTC_BASE} + ${VTC_CTL}}] ${VTC_CTL_VAL}
after 50

puts "  VTC CTL    = [reg_rhex [expr {${VTC_BASE} + ${VTC_CTL}}]]"
puts "  VTC GASIZE = [reg_rhex [expr {${VTC_BASE} + ${VTC_GASIZE}}]]"
puts "  VTC GTSTAT = [reg_rhex [expr {${VTC_BASE} + 0x064}]]    (bit 0 = locked)"

# --- VDMA MM2S: reset → программируем → старт ---------------------------
puts "→ Программируем VDMA MM2S @ [format 0x%08X ${VDMA_BASE}]"
# Reset
reg_w [expr {${VDMA_BASE} + ${VDMA_MM2S_CR}}] 0x00000004
# wait reset clear (бит RESET в CR самоочищается)
for {set i 0} {${i} < 20} {incr i} {
    set cr [reg_r [expr {${VDMA_BASE} + ${VDMA_MM2S_CR}}]]
    if {(${cr} & 0x4) == 0} { break }
    after 50
}

# Park pointer: read frame = 0, write frame = 0
reg_w [expr {${VDMA_BASE} + ${VDMA_PARKPTR}}]     0x00000000

# Set START_ADDR
reg_w [expr {${VDMA_BASE} + ${VDMA_MM2S_FRMBUF}}] ${FB_ADDR}
# Set stride
reg_w [expr {${VDMA_BASE} + ${VDMA_MM2S_STRIDE}}] ${STRIDE}
# Set HSize
reg_w [expr {${VDMA_BASE} + ${VDMA_MM2S_HSIZE}}]  ${HSIZE_BYTES}

# RUN
reg_w [expr {${VDMA_BASE} + ${VDMA_MM2S_CR}}] 0x00000001
after 50

# Set VSize — это TRIGGER, запускает transfer
reg_w [expr {${VDMA_BASE} + ${VDMA_MM2S_VSIZE}}] ${HEIGHT}

after 200

puts "  VDMA CR = [reg_rhex [expr {${VDMA_BASE} + ${VDMA_MM2S_CR}}]]"
puts "  VDMA SR = [reg_rhex [expr {${VDMA_BASE} + ${VDMA_MM2S_SR}}]]   (bit 0=Halted, bit 1=Idle, bit[11:4]=err)"

puts ""
puts "==============================================================="
puts " HDMI pipeline запущен."
puts " На мониторе ожидается: 8 вертикальных полос 800x600 @ 60 Гц"
puts "    white, yellow, cyan, green, magenta, red, blue, black"
puts ""
puts " Если 'No signal' — проверить:"
puts "   1. EDID/HPD: монитор должен показать что увидел источник."
puts "   2. clock-out из MMCM: clk_wiz locked = ?"
puts "   3. VTC SR (offset 0x064): 0x10000 = generator AV signal OK"
puts "==============================================================="

# Не отключаемся — JTAG держим открытым, чтобы можно было читать регистры
# Для выхода: Ctrl+C или закройте picocom от XSCT.
