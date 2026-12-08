`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 11/08/2026 11:57:36 PM
// Design Name: 
// Module Name: apb_regs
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


// File: rtl/apb_regs.v
// Description: APB Slave Interface & Register File for I2C Master IP

module apb_regs (
    input  wire        pclk,
    input  wire        presetn,      // Active-low reset

    // APB Slave Interface
    input  wire        psel,
    input  wire        penable,
    input  wire        pwrite,
    input  wire [7:0]  paddr,
    input  wire [31:0] pwdata,
    output reg  [31:0] prdata,
    output wire        pready,
    output wire        pslverr,

    // Interrupt Output
    output wire        i2c_irq,

    // Interface to I2C Clock Gen & Core FSM
    output reg         core_en_o,
    output reg  [15:0] prescale_o,
    output reg  [7:0]  tx_data_o,
    input  wire [7:0]  rx_data_i,

    output reg         cmd_sta_o,
    output reg         cmd_sto_o,
    output reg         cmd_rd_o,
    output reg         cmd_wr_o,
    output reg         cmd_ack_o,

    input  wire        cmd_done_i,   // Pulse 1 clock từ FSM báo đã xong lệnh
    input  wire        i2c_busy_i,   // Trạng thái bus từ FSM
    input  wire        rx_ack_i      // ACK/NACK nhận được từ Slave
);

    // -------------------------------------------------------------------------
    // 1. Địa chỉ các thanh ghi (Register Offsets)
    // -------------------------------------------------------------------------
    localparam ADDR_CTRL     = 8'h00;
    localparam ADDR_PRESCALE = 8'h04;
    localparam ADDR_TXR      = 8'h08;
    localparam ADDR_RXR      = 8'h0C;
    localparam ADDR_CMD      = 8'h10;
    localparam ADDR_SR       = 8'h14;

    // -------------------------------------------------------------------------
    // 2. Tín hiệu điều khiển APB nội bộ
    // -------------------------------------------------------------------------
    wire apb_write = psel & penable & pwrite;
    wire apb_read  = psel & penable & ~pwrite; // FIX: chi doc o access phase

    assign pready  = 1'b1; // Luôn sẵn sàng (Zero wait-state)
    assign pslverr = 1'b0; // Không báo lỗi bus (hoặc có thể mở rộng sau)

    // Các thanh ghi nội bộ bổ sung
    reg irq_en;
    reg irq_flag;
    reg rx_ack_reg;

    wire tip = cmd_sta_o | cmd_sto_o | cmd_rd_o | cmd_wr_o;

    // -------------------------------------------------------------------------
    // 3. Logic Ghi Thanh Ghi (Sequential Write Logic)
    // -------------------------------------------------------------------------
    
    // Thanh ghi CTRL (0x00) và PRESCALE (0x04) - ĐÃ VIẾT MẪU
    always @(posedge pclk or negedge presetn) begin
        if (!presetn) begin
            core_en_o  <= 1'b0;
            irq_en     <= 1'b0;
            prescale_o <= 16'hFFFF; // Giá trị mặc định
            tx_data_o  <= 8'h00;
        end else if (apb_write) begin
            case (paddr)
                ADDR_CTRL: begin
                    core_en_o <= pwdata[0];
                    irq_en    <= pwdata[1];
                end
                ADDR_PRESCALE: begin
                    prescale_o <= pwdata[15:0];
                end
                ADDR_TXR: begin
                    // TODO 1: Gán dữ liệu từ pwdata vào tx_data_o
                    tx_data_o <= pwdata[7:0];
                end
                default: ;
            endcase
        end
    end

    // Thanh ghi CMD (0x10) - Tự xóa khi cmd_done_i == 1
    always @(posedge pclk or negedge presetn) begin
        if (!presetn) begin
            cmd_sta_o <= 1'b0;
            cmd_sto_o <= 1'b0;
            cmd_rd_o  <= 1'b0;
            cmd_wr_o  <= 1'b0;
            cmd_ack_o <= 1'b0;
        end else if (!core_en_o) begin
            // Khi tắt IP -> Xóa các cờ lệnh về 0
            cmd_sta_o <= 1'b0;
            cmd_sto_o <= 1'b0;
            cmd_rd_o  <= 1'b0;
            cmd_wr_o  <= 1'b0;
        end else if (apb_write && (paddr == ADDR_CMD) && (!tip || cmd_done_i)) begin
            // FIX: chi nhan lenh moi khi ranh (hoac dung chu ky done) -> khong ghi de lenh dang chay
            //      va khong bi nuot khi trung chu ky cmd_done_i
            // TODO 2: Gán pwdata[0..4] vào cmd_sta_o, cmd_sto_o, cmd_rd_o, cmd_wr_o, cmd_ack_o
            cmd_sta_o <= pwdata[0];
            cmd_sto_o <= pwdata[1];
            cmd_rd_o  <= pwdata[2];
            cmd_wr_o  <= pwdata[3];
            cmd_ack_o <= pwdata[4];
        end else if (cmd_done_i) begin
            // FSM vừa chạy xong lệnh -> Xóa các cờ lệnh về 0
            cmd_sta_o <= 1'b0;
            cmd_sto_o <= 1'b0;
            cmd_rd_o  <= 1'b0;
            cmd_wr_o  <= 1'b0;
        end
    end

    // Thanh ghi SR (0x14) - Lưu rx_ack và xử lý cờ ngắt W1C (irq_flag)
    always @(posedge pclk or negedge presetn) begin
        if (!presetn) begin
            rx_ack_reg <= 1'b0;
            irq_flag   <= 1'b0;
        end else begin
            if (cmd_done_i) begin
                rx_ack_reg <= rx_ack_i; // Chốt bit ACK từ FSM
                irq_flag   <= 1'b1;     // Bật cờ ngắt khi xong lệnh
            end else if (apb_write && (paddr == ADDR_SR) && pwdata[3]) begin
                // TODO 3: Xóa cờ irq_flag về 0 khi CPU ghi 1 vào bit [3] (Write-1-to-Clear)
                irq_flag <= 1'b0;
                
            end
        end
    end

    // -------------------------------------------------------------------------
    // 4. Logic Đọc Thanh Ghi (Combinational Read Logic)
    // -------------------------------------------------------------------------
    always @(*) begin
        prdata = 32'h0000_0000;
        if (apb_read) begin
            case (paddr)
                ADDR_CTRL:     prdata = {30'd0, irq_en, core_en_o};
                ADDR_PRESCALE: prdata = {16'd0, prescale_o};
                ADDR_TXR:      prdata = {24'd0, tx_data_o};
                ADDR_RXR:      prdata = {24'd0, rx_data_i};
                ADDR_SR: begin
                    // TODO 4: Ghép 4 bit {irq_flag, rx_ack_reg, i2c_busy_i, tip} vào prdata
                    prdata = {28'd0, irq_flag, rx_ack_reg, i2c_busy_i, tip}; 
                end
                default:       prdata = 32'h0000_0000;
            endcase
        end
    end

    // -------------------------------------------------------------------------
    // 5. Đầu ra Ngắt (Interrupt Output)
    // -------------------------------------------------------------------------
    // TODO 5: Viết lệnh assign cho i2c_irq (chỉ bật lên 1 khi cả irq_flag và irq_en đều bằng 1)
    assign i2c_irq = irq_flag & irq_en;
    
endmodule