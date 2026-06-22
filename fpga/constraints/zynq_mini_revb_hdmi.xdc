# ZYNQ MINI Rev.B — PL constraints (HDMI + периферия)
# HDMI: прямое TMDS из PL (см. schematic / Habr pinout)
# Part: xc7z020clg400-2

# --- HDMI TMDS (bank 34/35) ---
set_property -dict {PACKAGE_PIN H16 IOSTANDARD TMDS_33} [get_ports hdmi_clk_p]
set_property -dict {PACKAGE_PIN H17 IOSTANDARD TMDS_33} [get_ports hdmi_clk_n]
set_property -dict {PACKAGE_PIN D19 IOSTANDARD TMDS_33} [get_ports {hdmi_data_p[0]}]
set_property -dict {PACKAGE_PIN D20 IOSTANDARD TMDS_33} [get_ports {hdmi_data_n[0]}]
set_property -dict {PACKAGE_PIN C20 IOSTANDARD TMDS_33} [get_ports {hdmi_data_p[1]}]
set_property -dict {PACKAGE_PIN B20 IOSTANDARD TMDS_33} [get_ports {hdmi_data_n[1]}]
set_property -dict {PACKAGE_PIN B19 IOSTANDARD TMDS_33} [get_ports {hdmi_data_p[2]}]
set_property -dict {PACKAGE_PIN A20 IOSTANDARD TMDS_33} [get_ports {hdmi_data_n[2]}]

# 5V power enable на разъёме HDMI (активный высокий)
set_property -dict {PACKAGE_PIN H18 IOSTANDARD LVCMOS33} [get_ports hdmi_out_en_o]

create_clock -period 13.333 -name hdmi_clk [get_ports hdmi_clk_p]

# --- OLED / CAM1 I2C (bit-bang через AXI I2C master) ---
set_property PACKAGE_PIN T20 [get_ports oled_sda_io]
set_property PACKAGE_PIN P20 [get_ports oled_scl_io]
set_property IOSTANDARD LVCMOS33 [get_ports {oled_sda_io oled_scl_io}]
set_property PULLUP TRUE [get_ports {oled_sda_io oled_scl_io}]

# --- PL LED (bank 34) ---
set_property PACKAGE_PIN T12 [get_ports {led_o[0]}]
set_property PACKAGE_PIN U12 [get_ports {led_o[1]}]
set_property PACKAGE_PIN V12 [get_ports {led_o[2]}]
set_property PACKAGE_PIN W13 [get_ports {led_o[3]}]
set_property IOSTANDARD LVCMOS33 [get_ports {led_o[*]}]

# --- PL keys (bank 35), active low ---
set_property PACKAGE_PIN M20 [get_ports key1_n_i]
set_property PACKAGE_PIN M19 [get_ports key2_n_i]
set_property IOSTANDARD LVCMOS33 [get_ports {key1_n_i key2_n_i}]
set_property PULLUP TRUE [get_ports {key1_n_i key2_n_i}]

# PL 50 MHz (X1) — при необходимости отдельного clk_wiz; pixel clock от axi_dynclk.
# set_property PACKAGE_PIN K17 [get_ports pl_clk_50m_i]
