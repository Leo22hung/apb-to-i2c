`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 11/15/2026 07:45:04 PM
// Design Name: 
// Module Name: apb_i2c_master_top
// Project Name: 
// Target Devices: 
// Tool Versions: 
// Description: 
// 
// Dependencies: 
// 
// Revision:
// Revision 0.01 - File Created
// Additional Comments:
// 
//////////////////////////////////////////////////////////////////////////////////


// File: rtl/apb_i2c_master_top.v
// Description: Top-level wrapper connecting APB Registers, Clock Gen, and Core FSM

module apb_i2c_master_top (
    input  wire        pclk,
    input  wire        presetn,

    // APB Slave Interface
    input  wire        psel,
    input  wire        penable,
    input  wire        pwrite,
    input  wire [7:0]  paddr,
    input  wire [31:0] pwdata,
    output wire [31:0] prdata,
    output wire        pready,
    output wire        pslverr,

    // Interrupt Output
    output wire        i2c_irq,

    // I2C Open-Drain Interface
    input  wire        scl_pad_i,
    output wire        scl_pad_oe,
    input  wire        sda_pad_i,
    output wire        sda_pad_oe
);

    // Dây nối nội bộ giữa các khối (Internal Interconnect Wires)
    wire        core_en;
    wire [15:0] prescale;
    wire [7:0]  tx_data;
    wire [7:0]  rx_data;
    wire        cmd_sta, cmd_sto, cmd_rd, cmd_wr, cmd_ack;
    wire        cmd_done, i2c_busy, rx_ack;
    wire        scl_sync, sda_sync;
    wire        tick_4x;

    // 1. Khối Thanh ghi APB (apb_regs)
    apb_regs u_apb_regs (
        .pclk       (pclk),
        .presetn    (presetn),
        .psel       (psel),
        .penable    (penable),
        .pwrite     (pwrite),
        .paddr      (paddr),
        .pwdata     (pwdata),
        .prdata     (prdata),
        .pready     (pready),
        .pslverr    (pslverr),
        .i2c_irq    (i2c_irq),
        .core_en_o  (core_en),
        .prescale_o (prescale),
        .tx_data_o  (tx_data),
        .rx_data_i  (rx_data),
        .cmd_sta_o  (cmd_sta),
        .cmd_sto_o  (cmd_sto),
        .cmd_rd_o   (cmd_rd),
        .cmd_wr_o   (cmd_wr),
        .cmd_ack_o  (cmd_ack),
        .cmd_done_i (cmd_done),
        .i2c_busy_i (i2c_busy),
        .rx_ack_i   (rx_ack)
    );

    // 2. Khối Chia tần & Đồng bộ tín hiệu (i2c_clk_gen)
    i2c_clk_gen u_i2c_clk_gen (
        .pclk       (pclk),
        .presetn    (presetn),
        .core_en_i  (core_en),
        .prescale_i (prescale),
        .scl_pad_i  (scl_pad_i),
        .sda_pad_i  (sda_pad_i),
        .scl_oe_i   (scl_pad_oe),
        .scl_sync_o (scl_sync),
        .sda_sync_o (sda_sync),
        .tick_4x_o  (tick_4x)
    );

    // 3. Khối Máy trạng thái trung tâm (i2c_core_fsm)
    i2c_core_fsm u_i2c_core_fsm (
        .pclk       (pclk),
        .presetn    (presetn),
        .core_en_i  (core_en),      
        .tick_4x_i  (tick_4x),      
        .cmd_sta_i  (cmd_sta),     
        .cmd_sto_i  (cmd_sto),
        .cmd_rd_i   (cmd_rd),
        .cmd_wr_i   (cmd_wr),
        .cmd_ack_i  (cmd_ack),
        .tx_data_i  (tx_data),
        .rx_data_o  (rx_data),
        .cmd_done_o (cmd_done),
        .i2c_busy_o (i2c_busy),
        .rx_ack_o   (rx_ack),
        .scl_sync_i (scl_sync),
        .sda_sync_i (sda_sync),
        .scl_pad_oe (scl_pad_oe),
        .sda_pad_oe (sda_pad_oe)
     );
endmodule