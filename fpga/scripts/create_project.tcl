# Vivado: ZYNQ MINI Rev.B — HDMI console (PL) + полная периферия PS
# Запуск:
#   ./run_vivado.sh -mode batch -source create_project.tcl

set script_dir [file normalize [file dirname [info script]]]
set proj_root  [file normalize ${script_dir}/..]
set repo_dir   ${proj_root}/ip/repo/vivado-library

set part_name  xc7z020clg400-2
set proj_name  zynq_mini_hdmi
set proj_dir   ${proj_root}/vivado

file mkdir ${proj_dir}

if {![file exists ${repo_dir}/ip/rgb2dvi]} {
    puts "ERROR: Digilent IP not found. Run: fpga/scripts/fetch_digilent_ip.sh"
    exit 1
}

create_project ${proj_name} ${proj_dir} -part ${part_name} -force
set_property ip_repo_paths [list ${repo_dir}] [current_project]
update_ip_catalog

source ${script_dir}/ps7_config.tcl

add_files -norecurse [glob ${proj_root}/src/*.v]
set_property top zynq_mini_hdmi_top [current_fileset]

create_bd_design "system"

# --- PS7 ---
set ps7 [create_bd_cell -type ip -vlnv xilinx.com:ip:processing_system7:5.5 processing_system7_0]
apply_bd_automation -rule xilinx.com:bd_rule:processing_system7 \
    -config {make_external "FIXED_IO, DDR" apply_board_preset "0" Master "Disable" Slave "Disable"} \
    ${ps7}
set_ps7_preset ${ps7}

# --- AXI infrastructure ---
set axi_smc [create_bd_cell -type ip -vlnv xilinx.com:ip:smartconnect:1.0 axi_smc]
set_property -dict [list CONFIG.NUM_MI {3} CONFIG.NUM_SI {1}] ${axi_smc}

# Отдельный smartconnect для VDMA → HP0 (AXI4 → AXI3 авто-конверсия)
set axi_smc_hp [create_bd_cell -type ip -vlnv xilinx.com:ip:smartconnect:1.0 axi_smc_hp]
set_property -dict [list CONFIG.NUM_MI {1} CONFIG.NUM_SI {1}] ${axi_smc_hp}

set rst_axi [create_bd_cell -type ip -vlnv xilinx.com:ip:proc_sys_reset:5.0 rst_axi_50M]
set rst_pix [create_bd_cell -type ip -vlnv xilinx.com:ip:proc_sys_reset:5.0 rst_pixel_40M]

# Clock wizard: FCLK_CLK1 (100 МГц) → pixel clk (40 МГц) + serial clk (200 МГц)
# Оба выхода из одного MMCM фазово-выровнены, что требует rgb2dvi с kGenerateSerialClk=false.
set clk_wiz [create_bd_cell -type ip -vlnv xilinx.com:ip:clk_wiz:6.0 clk_wiz_pixel]
set_property -dict [list \
    CONFIG.PRIM_IN_FREQ            {100.000} \
    CONFIG.PRIM_SOURCE             {Global_buffer} \
    CONFIG.NUM_OUT_CLKS            {2} \
    CONFIG.CLKOUT1_REQUESTED_OUT_FREQ {40.000} \
    CONFIG.CLKOUT2_USED            {true} \
    CONFIG.CLKOUT2_REQUESTED_OUT_FREQ {200.000} \
    CONFIG.USE_LOCKED              {true} \
    CONFIG.USE_RESET               {true} \
    CONFIG.RESET_TYPE              {ACTIVE_LOW} \
    CONFIG.RESET_PORT              {resetn} \
    CONFIG.MMCM_DIVCLK_DIVIDE      {1} \
    CONFIG.MMCM_CLKFBOUT_MULT_F    {10.000} \
    CONFIG.MMCM_CLKOUT0_DIVIDE_F   {25.000} \
    CONFIG.MMCM_CLKOUT1_DIVIDE     {5} \
    CONFIG.CLKOUT1_JITTER          {200.000} \
    CONFIG.CLKOUT2_JITTER          {150.000} \
] ${clk_wiz}

# --- Video pipeline ---
set vdma    [create_bd_cell -type ip -vlnv xilinx.com:ip:axi_vdma:6.3 axi_vdma_0]
set_property -dict [list \
    CONFIG.c_include_mm2s {1} \
    CONFIG.c_include_s2mm {0} \
    CONFIG.c_mm2s_genlock_mode {0} \
    CONFIG.c_num_fstores {1} \
    CONFIG.c_m_axis_mm2s_tdata_width {24} \
] ${vdma}

set v_tc    [create_bd_cell -type ip -vlnv xilinx.com:ip:v_tc:6.2 v_tc_0]
set_property -dict [list \
    CONFIG.enable_generation {true} \
    CONFIG.enable_detection  {false} \
    CONFIG.GEN_F0_VFRAME_SIZE {628} \
    CONFIG.GEN_F1_VFRAME_SIZE {628} \
    CONFIG.GEN_HACTIVE_SIZE   {800} \
    CONFIG.GEN_HFRAME_SIZE    {1056} \
    CONFIG.GEN_HSYNC_START    {840} \
    CONFIG.GEN_HSYNC_END      {968} \
    CONFIG.GEN_F0_VSYNC_HEND  {968} \
    CONFIG.GEN_F0_VSYNC_HSTART {840} \
    CONFIG.GEN_VACTIVE_SIZE   {600} \
    CONFIG.GEN_F0_VSYNC_VSTART {601} \
    CONFIG.GEN_F0_VSYNC_VEND   {605} \
    CONFIG.GEN_F1_VSYNC_VSTART {601} \
    CONFIG.GEN_F1_VSYNC_VEND   {605} \
    CONFIG.GEN_F1_VSYNC_HEND   {968} \
    CONFIG.GEN_F1_VSYNC_HSTART {840} \
] ${v_tc}

set vout    [create_bd_cell -type ip -vlnv xilinx.com:ip:v_axi4s_vid_out:4.0 v_axi4s_vid_out_0]

set rgb2dvi [create_bd_cell -type ip -vlnv digilentinc.com:ip:rgb2dvi:1.4 rgb2dvi_0]
set_property -dict [list \
    CONFIG.kClkRange         {1} \
    CONFIG.kGenerateSerialClk {false} \
    CONFIG.kRstActiveHigh    {false} \
] ${rgb2dvi}

set i2c [create_bd_cell -type module -reference i2c_master_axi i2c_master_axi_0]

# --- AXI domain (FCLK0 = 50 MHz) ---
connect_bd_net [get_bd_pins ${ps7}/FCLK_CLK0]     [get_bd_pins ${rst_axi}/slowest_sync_clk]
connect_bd_net [get_bd_pins ${ps7}/FCLK_RESET0_N] [get_bd_pins ${rst_axi}/ext_reset_in]

connect_bd_net [get_bd_pins ${ps7}/FCLK_CLK0]  [get_bd_pins ${ps7}/M_AXI_GP0_ACLK]
connect_bd_net [get_bd_pins ${ps7}/FCLK_CLK0]  [get_bd_pins ${ps7}/S_AXI_HP0_ACLK]
connect_bd_net [get_bd_pins ${ps7}/FCLK_CLK0]  [get_bd_pins ${axi_smc}/aclk]
connect_bd_net [get_bd_pins ${ps7}/FCLK_CLK0]  [get_bd_pins ${axi_smc_hp}/aclk]

connect_bd_net [get_bd_pins ${ps7}/FCLK_CLK0]  [get_bd_pins ${vdma}/s_axi_lite_aclk]
connect_bd_net [get_bd_pins ${ps7}/FCLK_CLK0]  [get_bd_pins ${vdma}/m_axi_mm2s_aclk]
connect_bd_net [get_bd_pins ${ps7}/FCLK_CLK0]  [get_bd_pins ${v_tc}/s_axi_aclk]
connect_bd_net [get_bd_pins ${ps7}/FCLK_CLK0]  [get_bd_pins ${i2c}/s_axi_aclk]

connect_bd_net [get_bd_pins ${rst_axi}/peripheral_aresetn] \
    [get_bd_pins ${axi_smc}/aresetn] \
    [get_bd_pins ${axi_smc_hp}/aresetn] \
    [get_bd_pins ${vdma}/axi_resetn] \
    [get_bd_pins ${v_tc}/s_axi_aresetn] \
    [get_bd_pins ${i2c}/s_axi_aresetn]

# --- Pixel domain (clk_wiz: 40 MHz pix + 200 MHz serial, from FCLK_CLK1=100 MHz) ---
connect_bd_net [get_bd_pins ${ps7}/FCLK_CLK1]          [get_bd_pins ${clk_wiz}/clk_in1]
connect_bd_net [get_bd_pins ${rst_axi}/peripheral_aresetn] [get_bd_pins ${clk_wiz}/resetn]

connect_bd_net [get_bd_pins ${clk_wiz}/clk_out1]   [get_bd_pins ${rst_pix}/slowest_sync_clk]
connect_bd_net [get_bd_pins ${ps7}/FCLK_RESET0_N]  [get_bd_pins ${rst_pix}/ext_reset_in]
connect_bd_net [get_bd_pins ${clk_wiz}/locked]     [get_bd_pins ${rst_pix}/dcm_locked]

connect_bd_net [get_bd_pins ${clk_wiz}/clk_out1]   [get_bd_pins ${vdma}/m_axis_mm2s_aclk]
connect_bd_net [get_bd_pins ${clk_wiz}/clk_out1]   [get_bd_pins ${v_tc}/clk]
connect_bd_net [get_bd_pins ${clk_wiz}/clk_out1]   [get_bd_pins ${vout}/aclk]
connect_bd_net [get_bd_pins ${clk_wiz}/clk_out1]   [get_bd_pins ${rgb2dvi}/PixelClk]
connect_bd_net [get_bd_pins ${clk_wiz}/clk_out2]   [get_bd_pins ${rgb2dvi}/SerialClk]

connect_bd_net [get_bd_pins ${rst_pix}/peripheral_aresetn] \
    [get_bd_pins ${vout}/aresetn] \
    [get_bd_pins ${v_tc}/resetn] \
    [get_bd_pins ${rgb2dvi}/aRst_n]

# --- AXI fabric ---
connect_bd_intf_net [get_bd_intf_pins ${ps7}/M_AXI_GP0]   [get_bd_intf_pins ${axi_smc}/S00_AXI]
connect_bd_intf_net [get_bd_intf_pins ${axi_smc}/M00_AXI] [get_bd_intf_pins ${vdma}/S_AXI_LITE]
connect_bd_intf_net [get_bd_intf_pins ${axi_smc}/M01_AXI] [get_bd_intf_pins ${v_tc}/ctrl]
connect_bd_intf_net [get_bd_intf_pins ${axi_smc}/M02_AXI] [get_bd_intf_pins ${i2c}/S_AXI]

connect_bd_intf_net [get_bd_intf_pins ${vdma}/M_AXI_MM2S]    [get_bd_intf_pins ${axi_smc_hp}/S00_AXI]
connect_bd_intf_net [get_bd_intf_pins ${axi_smc_hp}/M00_AXI] [get_bd_intf_pins ${ps7}/S_AXI_HP0]

# Video stream
connect_bd_intf_net [get_bd_intf_pins ${vdma}/M_AXIS_MM2S]  [get_bd_intf_pins ${vout}/video_in]
connect_bd_intf_net [get_bd_intf_pins ${vout}/vid_io_out]   [get_bd_intf_pins ${rgb2dvi}/RGB]
connect_bd_intf_net [get_bd_intf_pins ${v_tc}/vtiming_out]  [get_bd_intf_pins ${vout}/vtiming_in]

# vtg_ce: OUTPUT from vout — синхронизирует VTC с AXIS из VDMA
connect_bd_net [get_bd_pins ${vout}/vtg_ce] [get_bd_pins ${v_tc}/gen_clken]

# Константы для статических входов vout/v_tc
set vcc [create_bd_cell -type ip -vlnv xilinx.com:ip:xlconstant:1.1 vcc]
set_property -dict [list CONFIG.CONST_VAL {1} CONFIG.CONST_WIDTH {1}] ${vcc}
set gnd [create_bd_cell -type ip -vlnv xilinx.com:ip:xlconstant:1.1 gnd]
set_property -dict [list CONFIG.CONST_VAL {0} CONFIG.CONST_WIDTH {1}] ${gnd}

# Первое подключение создаёт сеть, далее расширяем через -net на ту же сеть
connect_bd_net [get_bd_pins ${vcc}/dout] [get_bd_pins ${vout}/aclken]
set net_vcc [get_bd_nets -of_objects [get_bd_pins ${vcc}/dout]]
connect_bd_net -net ${net_vcc} [get_bd_pins ${vout}/vid_io_out_ce]
connect_bd_net -net ${net_vcc} [get_bd_pins ${v_tc}/clken]
connect_bd_net -net ${net_vcc} [get_bd_pins ${v_tc}/s_axi_aclken]

connect_bd_net [get_bd_pins ${gnd}/dout] [get_bd_pins ${vout}/fid]

# --- HDMI ports ---
create_bd_port -dir O hdmi_clk_p
create_bd_port -dir O hdmi_clk_n
create_bd_port -dir O -from 2 -to 0 hdmi_data_p
create_bd_port -dir O -from 2 -to 0 hdmi_data_n
connect_bd_net [get_bd_ports hdmi_clk_p]  [get_bd_pins ${rgb2dvi}/TMDS_Clk_p]
connect_bd_net [get_bd_ports hdmi_clk_n]  [get_bd_pins ${rgb2dvi}/TMDS_Clk_n]
connect_bd_net [get_bd_ports hdmi_data_p] [get_bd_pins ${rgb2dvi}/TMDS_Data_p]
connect_bd_net [get_bd_ports hdmi_data_n] [get_bd_pins ${rgb2dvi}/TMDS_Data_n]

# --- OLED I2C external pads ---
create_bd_port -dir I  scl_i_ext
create_bd_port -dir O  scl_o_ext
create_bd_port -dir O  scl_oen_ext
create_bd_port -dir I  sda_i_ext
create_bd_port -dir O  sda_o_ext
create_bd_port -dir O  sda_oen_ext
create_bd_port -dir O  i2c_irq_ext
connect_bd_net [get_bd_ports scl_i_ext]    [get_bd_pins ${i2c}/scl_pad_i]
connect_bd_net [get_bd_ports scl_o_ext]    [get_bd_pins ${i2c}/scl_pad_o]
connect_bd_net [get_bd_ports scl_oen_ext]  [get_bd_pins ${i2c}/scl_padoen_o]
connect_bd_net [get_bd_ports sda_i_ext]    [get_bd_pins ${i2c}/sda_pad_i]
connect_bd_net [get_bd_ports sda_o_ext]    [get_bd_pins ${i2c}/sda_pad_o]
connect_bd_net [get_bd_ports sda_oen_ext]  [get_bd_pins ${i2c}/sda_padoen_o]
connect_bd_net [get_bd_ports i2c_irq_ext]  [get_bd_pins ${i2c}/irq_o]

# --- IRQ concat ---
set irq_concat [create_bd_cell -type ip -vlnv xilinx.com:ip:xlconcat:2.1 xlconcat_0]
set_property CONFIG.NUM_PORTS {2} ${irq_concat}
connect_bd_net [get_bd_pins ${i2c}/irq_o]          [get_bd_pins ${irq_concat}/In0]
connect_bd_net [get_bd_pins ${vdma}/mm2s_introut]  [get_bd_pins ${irq_concat}/In1]
connect_bd_net [get_bd_pins ${irq_concat}/dout]    [get_bd_pins ${ps7}/IRQ_F2P]

assign_bd_address

# Перенаправляем сегменты на детерминированные offsets (совпадает с DTS).
# Двигаем сначала верхние адреса, чтобы освободить нижние без коллизий.
foreach {needle off} {
    v_tc           0x43C20000
    axi_vdma       0x43C10000
    i2c_master_axi 0x43C00000
} {
    foreach s [get_bd_addr_segs -of_objects [get_bd_addr_spaces ${ps7}/Data]] {
        if {[string match "*${needle}*" ${s}]} {
            set_property offset ${off} [get_bd_addr_segs ${s}]
            puts "INFO: ${s} → ${off}"
        }
    }
}

regenerate_bd_layout
validate_bd_design
save_bd_design

make_wrapper -files [get_files ${proj_dir}/${proj_name}.srcs/sources_1/bd/system/system.bd] -top
add_files -norecurse ${proj_dir}/${proj_name}.gen/sources_1/bd/system/hdl/system_wrapper.v

add_files -fileset constrs_1 -norecurse ${proj_root}/constraints/zynq_mini_revb_hdmi.xdc

puts "OK: BD создан."
