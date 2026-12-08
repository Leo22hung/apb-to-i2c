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

    input  wire        core_en_i,      // Từ apb_regs: Cho phép bộ đếm chạy
    input  wire [15:0] prescale_i,     // Từ apb_regs: Hệ số chia tần

    // Tín hiệu vật lý từ chân Pin ngoài vào
    input  wire        scl_pad_i,
    input  wire        sda_pad_i,

    // Trạng thái điều khiển SCL hiện tại từ FSM (để phát hiện Clock Stretching)
    input  wire        scl_oe_i,       // 1: Master đang kéo SCL=0; 0: Master thả SCL=Z (mức 1)

    // Tín hiệu đã đồng bộ hóa sang miền pclk (đưa vào FSM)
    output wire        scl_sync_o,
    output wire        sda_sync_o,

    // Xung điều khiển 1-clock pulse cho FSM
    output reg         tick_4x_o
);

    // -------------------------------------------------------------------------
    // 1. Bộ đồng bộ 2-FF (2-Stage Synchronizer) chống Metastability
    // -------------------------------------------------------------------------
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

    // -------------------------------------------------------------------------
    // 2. Phát hiện Clock Stretching từ Slave
    // -------------------------------------------------------------------------
    // Master thả nổi SCL (scl_oe_i == 0 -> kỳ vọng SCL lên 1), nhưng đường dây thực tế vẫn ở 0
    // TODO 2: Viết biểu thức tổ hợp cho wire clk_stretch
    // FIX: tri hoan scl_oe_i 2 FF cho khop do tre cua scl_sync_o, tranh bao stretch gia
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

    // -------------------------------------------------------------------------
    // 3. Bộ đếm Prescaler tạo xung tick_4x_o
    // -------------------------------------------------------------------------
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