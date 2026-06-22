`timescale 1ns / 1ps
// Top: PS7 (BD) + HDMI TMDS + AXI I2C (OLED) + GPIO
module zynq_mini_hdmi_top (
    // HDMI TMDS out (PL)
    output wire        hdmi_clk_p,
    output wire        hdmi_clk_n,
    output wire [2:0]  hdmi_data_p,
    output wire [2:0]  hdmi_data_n,
    output wire        hdmi_out_en_o,

    // OLED on PL I2C (CAM1 header)
    inout  wire        oled_sda_io,
    inout  wire        oled_scl_io,

    output wire [3:0]  led_o,
    input  wire        key1_n_i,
    input  wire        key2_n_i,

    inout  wire [14:0] DDR_addr,
    inout  wire [2:0]  DDR_ba,
    inout  wire        DDR_cas_n,
    inout  wire        DDR_ck_n,
    inout  wire        DDR_ck_p,
    inout  wire        DDR_cke,
    inout  wire        DDR_cs_n,
    inout  wire [3:0]  DDR_dm,
    inout  wire [31:0] DDR_dq,
    inout  wire [3:0]  DDR_dqs_n,
    inout  wire [3:0]  DDR_dqs_p,
    inout  wire        DDR_odt,
    inout  wire        DDR_ras_n,
    inout  wire        DDR_reset_n,
    inout  wire        DDR_we_n,
    inout  wire        FIXED_IO_ddr_vrn,
    inout  wire        FIXED_IO_ddr_vrp,
    inout  wire [53:0] FIXED_IO_mio,
    inout  wire        FIXED_IO_ps_clk,
    inout  wire        FIXED_IO_ps_porb,
    inout  wire        FIXED_IO_ps_srstb
);

    wire scl_i, scl_o, scl_oen;
    wire sda_i, sda_o, sda_oen;
    wire i2c_irq;

    IOBUF iobuf_scl (.O(scl_i), .IO(oled_scl_io), .I(scl_o), .T(scl_oen));
    IOBUF iobuf_sda (.O(sda_i), .IO(oled_sda_io), .I(sda_o), .T(sda_oen));

    assign hdmi_out_en_o = 1'b1;

    system_wrapper u_bd (
        .DDR_addr           (DDR_addr),
        .DDR_ba             (DDR_ba),
        .DDR_cas_n          (DDR_cas_n),
        .DDR_ck_n           (DDR_ck_n),
        .DDR_ck_p           (DDR_ck_p),
        .DDR_cke            (DDR_cke),
        .DDR_cs_n           (DDR_cs_n),
        .DDR_dm             (DDR_dm),
        .DDR_dq             (DDR_dq),
        .DDR_dqs_n          (DDR_dqs_n),
        .DDR_dqs_p          (DDR_dqs_p),
        .DDR_odt            (DDR_odt),
        .DDR_ras_n          (DDR_ras_n),
        .DDR_reset_n        (DDR_reset_n),
        .DDR_we_n           (DDR_we_n),
        .FIXED_IO_ddr_vrn   (FIXED_IO_ddr_vrn),
        .FIXED_IO_ddr_vrp   (FIXED_IO_ddr_vrp),
        .FIXED_IO_mio       (FIXED_IO_mio),
        .FIXED_IO_ps_clk    (FIXED_IO_ps_clk),
        .FIXED_IO_ps_porb   (FIXED_IO_ps_porb),
        .FIXED_IO_ps_srstb  (FIXED_IO_ps_srstb),

        .hdmi_clk_p         (hdmi_clk_p),
        .hdmi_clk_n         (hdmi_clk_n),
        .hdmi_data_p        (hdmi_data_p),
        .hdmi_data_n        (hdmi_data_n),

        .scl_i_ext          (scl_i),
        .scl_o_ext          (scl_o),
        .scl_oen_ext        (scl_oen),
        .sda_i_ext          (sda_i),
        .sda_o_ext          (sda_o),
        .sda_oen_ext        (sda_oen),
        .i2c_irq_ext        (i2c_irq)
    );

    assign led_o = {key2_n_i, key1_n_i, i2c_irq, ~i2c_irq};

endmodule
