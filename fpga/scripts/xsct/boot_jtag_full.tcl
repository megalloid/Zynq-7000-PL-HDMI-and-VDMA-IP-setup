# XSCT: полная JTAG bootstrap-цепочка Zynq.
#
# Последовательность:
#   1) rst -system                 — сброс Zynq (JTAG-mode)
#   2) ps7_init                    — DDR/MIO/clocks (из XSA)
#   3) ps7_post_config + fpga -file system.bit  — конфигурация PL
#   4) Загружаем в DDR:
#         uImage      @ 0x03000000  (kernel)
#         DTB         @ 0x02A00000  (Linux DTB для bootm)
#         u-boot.img  @ 0x10000000  (SPL_LOAD_FIT_ADDRESS)
#   5) Загружаем SPL ELF (u-boot-spl) и con
#   6) SPL → U-Boot proper @ 0x04000000 → CONFIG_BOOTCOMMAND:
#         iminfo 0x03000000   → bootm 0x03000000 - 0x02A00000
#         (если в RAM нет валидного uImage — fallback на SD/MMC)
#
# В UART должна пойти полная цепочка SPL → U-Boot → Linux → fbcon

set script_dir [file normalize [file dirname [info script]]]
set proj_root  [file normalize ${script_dir}/../..]
set repo_root  [file normalize ${proj_root}/..]
set xsa_dir    ${proj_root}/xsa_extracted
set br_build   ${repo_root}/linux/output/build/uboot-custom
set br_images  ${repo_root}/linux/output/images

set spl_elf    ${br_build}/spl/u-boot-spl
set uboot_img  ${br_images}/u-boot.img
set kernel_img ${br_images}/uImage
set linux_dtb  ${br_images}/zynq-mini-revb.dtb
set bit_file   ${xsa_dir}/system.bit
set ps7_init   ${xsa_dir}/ps7_init.tcl

puts "===== Артефакты ====="
foreach pair [list \
    [list "SPL ELF      " ${spl_elf}] \
    [list "u-boot.img   " ${uboot_img}] \
    [list "uImage       " ${kernel_img}] \
    [list "Linux DTB    " ${linux_dtb}] \
    [list "bitstream    " ${bit_file}] \
    [list "ps7_init.tcl " ${ps7_init}] \
] {
    set name [lindex $pair 0]
    set path [lindex $pair 1]
    if {[file exists ${path}]} {
        set sz [file size ${path}]
        puts "  OK  ${name} ${path}  (${sz} B)"
    } else {
        puts "  MISS ${name} ${path}"
        set missing 1
    }
}
if {[info exists missing]} {
    puts ""
    puts "ERROR: отсутствуют артефакты. Сначала:"
    puts "  ./scripts/build_linux.sh                       (kernel+u-boot+SPL)"
    puts "  ./fpga/scripts/build_bitstream.tcl + extract_xsa.sh"
    exit 1
}

connect
targets -set -nocase -filter {name =~ "*Cortex-A9 MPCore #0*"}

puts "→ rst -system + stop"
rst -system
after 1500
stop

puts "→ ps7_init (DDR / MIO / clocks)"
source ${ps7_init}
targets -set -nocase -filter {name =~ "*Cortex-A9 MPCore #0*"}
ps7_init
ps7_post_config

puts "→ FPGA: ${bit_file}"
fpga -file ${bit_file}

puts "→ Linux DTB  → 0x02A00000"
dow -data ${linux_dtb}  0x02A00000

puts "→ uImage     → 0x03000000"
dow -data ${kernel_img} 0x03000000

puts "→ u-boot.img → 0x10000000  (SPL_LOAD_FIT_ADDRESS)"
dow -data ${uboot_img}  0x10000000

puts "→ SPL ELF (OCM @ 0x0)"
dow ${spl_elf}

puts ""
puts "→ con (запуск SPL → U-Boot → autoboot RAM → Linux)"
con

puts ""
puts "==============================================================="
puts " В UART1 picocom -b 115200 /dev/ttyUSB0:"
puts "   U-Boot SPL ... for Xilinx Zynq"
puts "   Trying to boot from RAM"
puts "   U-Boot ..."
puts "   zynq-mini> ## Booting from RAM ..."
puts "   Starting kernel ..."
puts "   [    0.000000][    T0] Booting Linux on physical CPU 0x0"
puts ""
puts " autoboot должен сработать автоматически (bootcmd → bootm)."
puts " Если хочешь вмешаться — нажми любую клавишу при отсчёте, и:"
puts "   zynq-mini> bootm 0x03000000 - 0x02A00000"
puts "==============================================================="
