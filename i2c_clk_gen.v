`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 11/09/2026 12:26:51 AM
// Design Name: 
// Module Name: i2c_clk_gen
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


module i2c_clk_gen (
    input  wire        pclk,
    input  wire        presetn,

    input  wire        core_en_i,      
    input  wire [15:0] prescale_i,     
    
    input  wire        scl_pad_i,
    input  wire        sda_pad_i,

    input  wire        scl_oe_i,      
    
    output wire        scl_sync_o,
    output wire        sda_sync_o,

    output reg         tick_4x_o
);

    reg scl_d1, scl_d2;
    reg sda_d1, sda_d2;

    always @(posedge pclk or negedge presetn) begin
        if (!presetn) begin
            // Khi reset, trạng thái mặc định của bus I2C (nhờ trở kéo lên) là mức 1
            scl_d1 <= 1'b1;
            scl_d2 <= 1'b1;
            sda_d1 <= 1'b1;
            sda_d2 <= 1'b1;
        end else begin
            // TODO 1: Nối tầng Flip-Flop thứ nhất (nhận từ pad_i) và thứ hai (nhận từ d1)
            scl_d1 <= scl_pad_i;
            scl_d2 <= scl_d1;
            sda_d1 <= sda_pad_i;
            sda_d2 <= sda_d1;
        end
    end

    assign scl_sync_o = scl_d2;
    assign sda_sync_o = sda_d2;

    reg scl_oe_d1, scl_oe_d2;
    always @(posedge pclk or negedge presetn) begin
        if (!presetn) begin
            scl_oe_d1 <= 1'b0;
            scl_oe_d2 <= 1'b0;
        end else begin
            scl_oe_d1 <= scl_oe_i;
            scl_oe_d2 <= scl_oe_d1;
        end
    end

    wire clk_stretch = !scl_oe_d2 && !scl_sync_o;

    reg [15:0] cnt;

    always @(posedge pclk or negedge presetn) begin
        if (!presetn) begin
            cnt       <= 16'd0;
            tick_4x_o <= 1'b0;
        end else if (!core_en_i) begin
            // Khi IP bị disable, nạp lại bộ đếm và tắt xung tick
            cnt       <= prescale_i;
            tick_4x_o <= 1'b0;
        end else if (clk_stretch) begin
            // Khi Slave đang giữ SCL, tạm dừng đếm và không phát xung tick_4x_o
            cnt       <= cnt;
            tick_4x_o <= 1'b0;
        end else begin
            // TODO 3: Nếu cnt == 0 thì nạp lại cnt <= prescale_i và bật tick_4x_o <= 1'b1;
            //         Ngược lại (cnt != 0) thì giảm cnt đi 1 và tắt tick_4x_o <= 1'b0;
            if (cnt == 0) begin 
                cnt <= prescale_i;
                tick_4x_o <= 1'b1;
            end else begin 
                cnt <= cnt - 1;
                tick_4x_o <= 1'b0;
            end 
        end
    end

endmodule
