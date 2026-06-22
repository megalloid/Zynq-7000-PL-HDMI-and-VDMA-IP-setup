# XSCT: загрузка Xilinx FSBL (с debug) через JTAG для диагностики bring-up.
# FSBL выведет в UART1 (115200, 8N1) подробный лог:
#     FSBL Start
#     PS init
#     DDR test
#     Looking for partition...
# и т.п.
# После handoff FSBL обычно прыгает в U-Boot proper из boot image.
# Здесь мы запускаем только FSBL — чтобы посмотреть, доходит ли он до handoff.

set script_dir [file normalize [file dirname [info script]]]
set proj_root  [file normalize ${script_dir}/../..]
set xsa_dir    ${proj_root}/xsa_extracted
set ws_dir     ${proj_root}/fsbl_workspace

set fsbl_elf_candidates [list \
    ${ws_dir}/fsbl/Debug/fsbl.elf \
    ${ws_dir}/fsbl/build/fsbl.elf \
]
set fsbl_elf ""
foreach c ${fsbl_elf_candidates} {
    if {[file exists ${c}]} { set fsbl_elf ${c}; break }
}
if {${fsbl_elf} eq ""} {
    puts "ERROR: fsbl.elf не найден. Сначала запусти:"
    puts "       fpga/scripts/run_xsct.sh xsct/make_fsbl.tcl"
    exit 1
}
if {![file exists ${xsa_dir}/system.bit]} {
    puts "ERROR: XSA не распакован. fpga/scripts/xsct/extract_xsa.sh"
    exit 1
}

puts "→ FSBL ELF: ${fsbl_elf}"

connect
targets -set -nocase -filter {name =~ "*Cortex-A9 MPCore #0*"}

puts "→ rst -system + stop"
rst -system
after 1500
stop

# Для FSBL мы НЕ делаем ps7_init вручную: FSBL сам инициализирует
# PS, DDR, MIO, MMU и т.д. — мы хотим увидеть это в логе.
# Bitstream тоже не грузим заранее: FSBL это сделает (если он в bootimage).
# Но для проверки HDMI-bring-up удобно прошить .bit заранее.
puts "→ FPGA: ${xsa_dir}/system.bit  (заранее, чтобы FSBL не искал bitstream)"
fpga -file ${xsa_dir}/system.bit

puts "→ dow ${fsbl_elf}"
dow ${fsbl_elf}

puts ""
puts "===== Открой picocom ЗАРАНЕЕ — сейчас стартую FSBL ====="
puts ""

con

# Дадим FSBL поработать
after 5000
stop
catch {puts "rrd pc:  [rrd pc]"}
catch {puts "rrd lr:  [rrd lr]"}
catch {puts "rrd sp:  [rrd sp]"}
catch {puts "rrd cpsr:[rrd cpsr]"}

puts ""
puts "===== UART1 SR/Tx FIFO ====="
puts -nonewline [mrd 0xE000102C]

puts ""
puts "===== Готово. FSBL запущен, target paused. ====="
puts "В picocom должен быть лог FSBL."
