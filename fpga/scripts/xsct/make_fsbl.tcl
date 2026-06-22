# XSCT: создание и сборка Xilinx FSBL с verbose debug.
# Запуск:   ./run_xsct.sh xsct/make_fsbl.tcl
# Выход:    fpga/fsbl_workspace/fsbl/Debug/fsbl.elf

set script_dir [file normalize [file dirname [info script]]]
set proj_root  [file normalize ${script_dir}/../..]
set xsa_file   ${proj_root}/zynq_mini_hdmi.xsa
set ws_dir     ${proj_root}/fsbl_workspace

if {![file exists ${xsa_file}]} {
    puts "ERROR: ${xsa_file} не найден. Сначала собери bitstream:"
    puts "       fpga/scripts/build_all.sh"
    exit 1
}

file mkdir ${ws_dir}
setws ${ws_dir}

# Чистим прежний workspace (но xsa-файл оставляем)
catch {platform remove -name zmh_plat}
catch {app remove fsbl}

puts "→ Создаю platform 'zmh_plat' из ${xsa_file}"
platform create -name zmh_plat -hw ${xsa_file} -no-boot-bsp
platform active zmh_plat

puts "→ Создаю domain 'std_a9' (ps7_cortexa9_0, standalone)"
domain create -name std_a9 -proc ps7_cortexa9_0 -os standalone -arch 32-bit

# FSBL template требует xilffs (FAT FS, для SD-карты)
puts "→ Добавляю xilffs в BSP"
bsp setlib -name xilffs

platform write
platform generate

puts "→ Создаю app 'fsbl' (template Zynq FSBL)"
app create -name fsbl -platform zmh_plat -domain std_a9 \
    -template "Zynq FSBL"

# Включаем максимально подробный debug
app config -name fsbl define-compiler-symbols FSBL_DEBUG_INFO
app config -name fsbl define-compiler-symbols FSBL_DEBUG

puts "→ Сборка FSBL"
app build -name fsbl

set elf [glob -nocomplain ${ws_dir}/fsbl/Debug/fsbl.elf ${ws_dir}/fsbl/build/fsbl.elf]
if {[llength ${elf}] == 0} {
    puts "ERROR: fsbl.elf не найден после сборки"
    exit 1
}
puts "OK: [lindex ${elf} 0]"
