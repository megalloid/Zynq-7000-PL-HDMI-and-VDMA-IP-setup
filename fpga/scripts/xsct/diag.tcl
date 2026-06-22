# XSCT: диагностика — поднимаем PS+PL, грузим U-Boot, даём поработать,
# останавливаемся, читаем PC и регистры UART0/UART1.
#   PS UART regs:
#     UART0 base 0xE0000000, UART1 base 0xE0001000
#       +0x00  Control Register (CR)
#       +0x04  Mode Register   (MR)
#       +0x18  Baud Rate Generator
#       +0x2C  SR (Channel Status)
#       +0x30  Tx/Rx FIFO       (read = Rx, write = Tx)
#       +0x34  Baud Rate Divider
#     SR.bit3 (TXEMPTY=1) — UART idle, всё передано
#     SR.bit4 (TXFULL)    — буфер передачи заполнен
#     CR должен быть != 0 если UART сконфигурирован
#
#   MIO_PIN_X в SLCR: 0xF8000700 + 4*pin
#     bit0 (TRI_ENABLE), bits[7:5] (L0_SEL = peripheral mux)
#     UART1: MIO48 (RX), MIO49 (TX)
#     UART0: MIO14 (RX), MIO15 (TX) — альтернативная конфигурация

set script_dir [file normalize [file dirname [info script]]]
set proj_root  [file normalize ${script_dir}/../..]
set repo_root  [file normalize ${proj_root}/..]
set xsa_dir    ${proj_root}/xsa_extracted
set uboot_elf  ${repo_root}/linux/output/build/uboot-custom/u-boot.elf

connect
targets -set -nocase -filter {name =~ "*Cortex-A9 MPCore #0*"}

puts "→ rst -system + stop"
rst -system
after 1500
stop

puts "→ ps7_init"
source ${xsa_dir}/ps7_init.tcl
targets -set -nocase -filter {name =~ "*Cortex-A9 MPCore #0*"}
ps7_init
ps7_post_config

puts "→ FPGA"
fpga -file ${xsa_dir}/system.bit

puts "→ dow u-boot.elf"
dow ${uboot_elf}

puts ""
puts "===== Состояние ДО запуска ====="
catch {puts "rrd pc: [rrd pc]"}

puts "→ con (запуск)"
con

# Снимаем PC каждые 2 с — увидим, движется ли U-Boot или висит
for {set i 1} {${i} <= 6} {incr i} {
    after 2000
    stop
    catch {puts "  t=[expr ${i}*2]s  [rrd pc]  [rrd lr]  [rrd cpsr]"}
    con
}

puts "→ финальный stop"
stop
catch {puts "rrd pc:  [rrd pc]"}
catch {puts "rrd sp:  [rrd sp]"}
catch {puts "rrd lr:  [rrd lr]"}
catch {puts "rrd cpsr:[rrd cpsr]"}

puts ""
puts "===== MIO14/15 (UART0 alt) и MIO48/49 (UART1) ====="
foreach pin {14 15 48 49} {
    set addr [expr 0xF8000700 + 4*${pin}]
    puts -nonewline "  MIO${pin} "
    catch {puts -nonewline [mrd ${addr}]}
}

puts ""
puts "===== UART0 regs (0xE0000000): CR MR BAUDGEN SR BAUDIV ====="
foreach off {0x00 0x04 0x18 0x2C 0x34} {
    set a [expr 0xE0000000 + ${off}]
    catch {puts -nonewline [mrd ${a}]}
}

puts ""
puts "===== UART1 regs (0xE0001000): CR MR BAUDGEN SR BAUDIV ====="
foreach off {0x00 0x04 0x18 0x2C 0x34} {
    set a [expr 0xE0001000 + ${off}]
    catch {puts -nonewline [mrd ${a}]}
}

puts ""
puts "===== SLCR clocks ====="
puts "  ARM_PLL_CTRL  (0xF8000100)"; catch {puts -nonewline [mrd 0xF8000100]}
puts "  DDR_PLL_CTRL  (0xF8000104)"; catch {puts -nonewline [mrd 0xF8000104]}
puts "  IO_PLL_CTRL   (0xF8000108)"; catch {puts -nonewline [mrd 0xF8000108]}
puts "  UART_CLK_CTRL (0xF8000154)"; catch {puts -nonewline [mrd 0xF8000154]}
puts "  ARM_CLK_CTRL  (0xF8000120)"; catch {puts -nonewline [mrd 0xF8000120]}

puts ""
puts "===== Запись 'TEST\\n' напрямую в UART1 TX ====="
foreach c {0x54 0x45 0x53 0x54 0x0D 0x0A} {
    mwr -force 0xE0001030 ${c}
    after 10
}
puts "  отправлено 'TEST\\r\\n' в UART1 (если на USB-UART сидит UART1 — увидишь TEST)"

puts ""
puts "===== Запись 'TEST\\n' напрямую в UART0 TX ====="
foreach c {0x54 0x45 0x53 0x54 0x0D 0x0A} {
    mwr -force 0xE0000030 ${c}
    after 10
}
puts "  отправлено 'TEST\\r\\n' в UART0 (если USB-UART подключён к UART0 — увидишь TEST)"

puts ""
puts "===== Готово. CPU остановлен. ====="
