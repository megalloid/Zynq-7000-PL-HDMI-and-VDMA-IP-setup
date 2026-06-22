set script_dir [file normalize [file dirname [info script]]]
set proj_root  [file normalize ${script_dir}/..]
set vivado_dir ${proj_root}/vivado

set xpr_list [glob -nocomplain -directory ${vivado_dir} *.xpr]
if {[llength ${xpr_list}] == 0} {
    set xpr_list [glob -nocomplain -directory ${vivado_dir} */*.xpr]
}
if {[llength ${xpr_list}] == 0} {
    puts "ERROR: .xpr не найден в ${vivado_dir}. Сначала: ./run_vivado.sh -mode batch -source create_project.tcl"
    exit 1
}

open_project [lindex ${xpr_list} 0]

reset_run synth_1
launch_runs synth_1 -jobs 8
wait_on_run synth_1
if {[get_property PROGRESS [get_runs synth_1]] ne "100%"} {
    puts "ERROR: synth_1 не завершился успешно"
    exit 1
}

launch_runs impl_1 -to_step write_bitstream -jobs 8
wait_on_run impl_1
if {[get_property PROGRESS [get_runs impl_1]] ne "100%"} {
    puts "ERROR: impl_1 не завершился успешно"
    exit 1
}

open_run impl_1
write_hw_platform -fixed -include_bit -force -file ${proj_root}/zynq_mini_hdmi.xsa
puts "OK: ${proj_root}/zynq_mini_hdmi.xsa"
