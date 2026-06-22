# XSCT: упрощённый JTAG-boot — пропускаем SPL, грузим U-Boot.elf напрямую.
#
# Применение: быстрая итерация на U-Boot (когда SPL не интересен).
# Последовательность:
#   1) rst -system + ps7_init        — поднимаем DDR/MIO/clocks
#   2) fpga -file system.bit         — конфигурируем PL
#   3) В DDR:
#         uImage   @ 0x03000000
#         DTB      @ 0x02A00000
#   4) Загружаем u-boot.elf и con
#   5) CONFIG_BOOTCOMMAND U-Boot:
#         iminfo 0x03000000 → bootm 0x03000000 - 0x02A00000
#      → kernel сразу стартует, SD не нужен.

set script_dir [file normalize [file dirname [info script]]]
set proj_root  [file normalize ${script_dir}/../..]
set repo_root  [file normalize ${proj_root}/..]
set xsa_dir    ${proj_root}/xsa_extracted
set br_images  ${repo_root}/linux/output/images
set br_build   ${repo_root}/linux/output/build/uboot-custom

# u-boot.elf: предпочитаем симлинк в images/, иначе build/uboot-custom/u-boot.elf
set uboot_elf  ${br_images}/u-boot.elf
if {![file exists ${uboot_elf}]} {
    set uboot_elf ${br_build}/u-boot.elf
}
set kernel_img ${br_images}/uImage
set linux_dtb  ${br_images}/zynq-mini-revb.dtb
set bit_file   ${xsa_dir}/system.bit
set ps7_init   ${xsa_dir}/ps7_init.tcl

puts "===== Артефакты ====="
foreach pair [list \
    [list "u-boot.elf  " ${uboot_elf}] \
    [list "uImage      " ${kernel_img}] \
    [list "Linux DTB   " ${linux_dtb}] \
    [list "bitstream   " ${bit_file}] \
    [list "ps7_init.tcl" ${ps7_init}] \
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
    puts "  ./scripts/build_linux.sh"
    puts "  ./fpga/scripts/xsct/extract_xsa.sh"
    exit 1
}

connect
targets -set -nocase -filter {name =~ "*Cortex-A9 MPCore #0*"}

puts "→ rst -system"
rst -system
after 1000
stop

puts "→ ps7_init (DDR / MIO / clocks)"
source ${ps7_init}
targets -set -nocase -filter {name =~ "*Cortex-A9 MPCore #0*"}
ps7_init
ps7_post_config

puts "→ FPGA: ${bit_file}"
fpga -file ${bit_file}

puts "→ uImage  → 0x03000000"
dow -data ${kernel_img} 0x03000000

puts "→ DTB     → 0x02A00000"
dow -data ${linux_dtb}  0x02A00000

puts "→ u-boot.elf → DDR (TEXT_BASE), запуск"
dow ${uboot_elf}
con

puts ""
puts "==============================================================="
puts " UART1 picocom -b 115200 /dev/ttyUSB0:"
puts "   U-Boot ..."
puts "   zynq-mini> "
puts ""
puts " bootcmd должен автоматически выполнить:"
puts "   iminfo 0x03000000 → bootm 0x03000000 - 0x02A00000"
puts " → kernel стартует, Linux показывает [seconds.us][CPU# Tpid] ..."
puts " → на HDMI: simple-framebuffer, getty tty1, login: prompt"
puts ""
puts " Вмешаться:"
puts "   zynq-mini> bootm 0x03000000 - 0x02A00000"
puts "==============================================================="
