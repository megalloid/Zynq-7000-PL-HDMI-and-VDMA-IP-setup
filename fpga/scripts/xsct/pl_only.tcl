# XSCT: только PL bring-up (PS init + прошивка bitstream).
# Использование:
#   ./run_xsct.sh xsct/pl_only.tcl
# После запуска: target paused, LED должны реагировать на кнопки KEY1/KEY2.

set script_dir [file normalize [file dirname [info script]]]
set proj_root  [file normalize ${script_dir}/../..]
set xsa_dir    ${proj_root}/xsa_extracted

if {![file exists ${xsa_dir}/system.bit] || ![file exists ${xsa_dir}/ps7_init.tcl]} {
    puts "ERROR: XSA не распакован. Запустите: fpga/scripts/xsct/extract_xsa.sh"
    exit 1
}

puts "→ Подключение к hw_server (по умолчанию localhost:3121)"
connect

puts "→ Поиск Cortex-A9 #0"
targets -set -nocase -filter {name =~ "*Cortex-A9 MPCore #0*"}

puts "→ Полный системный сброс (rst -system)"
rst -system
after 1000

puts "→ Загрузка ps7_init.tcl и инициализация PS (DDR, MIO, clocks)"
source ${xsa_dir}/ps7_init.tcl
targets -set -nocase -filter {name =~ "*Cortex-A9 MPCore #0*"}
ps7_init
ps7_post_config

puts "→ Прошивка PL: ${xsa_dir}/system.bit"
fpga -file ${xsa_dir}/system.bit

puts ""
puts "==============================================================="
puts " PL прошит. PS остановлен на reset vector."
puts " Нажми KEY1/KEY2 — должны реагировать LED1..LED4 на плате."
puts " (логика: led_o = {KEY2_n, KEY1_n, i2c_irq, ~i2c_irq})"
puts ""
puts " Для запуска Linux см. xsct/boot_uboot.tcl"
puts "==============================================================="
