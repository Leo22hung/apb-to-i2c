`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 11/10/2026 06:20:50 PM
// Design Name: 
// Module Name: i2c_core_fsm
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


module i2c_core_fsm (
    input  wire       pclk,
    input  wire       presetn,

    input  wire       core_en_i,
    input  wire       tick_4x_i,     // Xung nhịp 4 pha từ i2c_clk_gen

    // Lệnh và dữ liệu từ apb_regs
    input  wire       cmd_sta_i,
    input  wire       cmd_sto_i,
    input  wire       cmd_rd_i,
    input  wire       cmd_wr_i,
    input  wire       cmd_ack_i,     // 0: Master gửi ACK, 1: Master gửi NACK
    input  wire [7:0] tx_data_i,

    // Trạng thái và dữ liệu trả về apb_regs
    output reg  [7:0] rx_data_o,
    output reg        cmd_done_o,    // Pulse 1 clock báo đã xong lệnh hiện tại
    output reg        i2c_busy_o,    // 1: Bus đang bận (từ START đến STOP)
    output reg        rx_ack_o,      // 0: Slave ACK, 1: Slave NACK

    // Giao tiếp với đường dây I2C (đã đồng bộ & điều khiển Open-Drain)
    input  wire       scl_sync_i,
    input  wire       sda_sync_i,
    output wire       scl_pad_oe,    // 1: Kéo SCL xuống 0; 0: Thả nổi SCL (mức 1)
    output wire       sda_pad_oe     // 1: Kéo SDA xuống 0; 0: Thả nổi SDA (mức 1)
);

    // -------------------------------------------------------------------------
    // 1. Định nghĩa các trạng thái của FSM
    // -------------------------------------------------------------------------
    localparam [2:0] ST_IDLE   = 3'd0,
                     ST_START  = 3'd1,
                     ST_WRITE  = 3'd2,
                     ST_WR_ACK = 3'd3,
                     ST_READ   = 3'd4,
                     ST_RD_ACK = 3'd5,
                     ST_STOP   = 3'd6,
                     ST_DONE   = 3'd7;

    reg [2:0] state;
    reg [1:0] phase;      // Đếm 4 pha: 0, 1, 2, 3 trong mỗi chu kỳ bit
    reg [2:0] bit_cnt;    // Đếm 8 bit: từ 7 xuống 0
    reg [7:0] tx_sr;      // Thanh ghi dịch phát (Transmit Shift Register)
    reg [7:0] rx_sr;      // Thanh ghi dịch nhận (Receive Shift Register)

    // Mức logic mong muốn trên dây (1: High/Float-Z, 0: Low/Pull-down)
    reg scl_out;
    reg sda_out;

    // Quy đổi sang tín hiệu điều khiển Open-Drain Output Enable
    assign scl_pad_oe = ~scl_out;
    assign sda_pad_oe = ~sda_out;

    wire has_cmd = cmd_sta_i | cmd_sto_i | cmd_rd_i | cmd_wr_i;

    // -------------------------------------------------------------------------
    // 2. Máy trạng thái chính (Main Sequential FSM)
    // -------------------------------------------------------------------------
    always @(posedge pclk or negedge presetn) begin
        if (!presetn) begin
            state      <= ST_IDLE;
            phase      <= 2'd0;
            bit_cnt    <= 3'd7;
            tx_sr      <= 8'h00;
            rx_sr      <= 8'h00;
            rx_data_o  <= 8'h00;
            scl_out    <= 1'b1;
            sda_out    <= 1'b1;
            cmd_done_o <= 1'b0;
            i2c_busy_o <= 1'b0;
            rx_ack_o   <= 1'b0;
        end else if (!core_en_i) begin
            state      <= ST_IDLE;
            phase      <= 2'd0;
            scl_out    <= 1'b1;
            sda_out    <= 1'b1;
            cmd_done_o <= 1'b0;
            i2c_busy_o <= 1'b0;
        end else begin
            // Mặc định cmd_done_o chỉ bật lên trong 1 chu kỳ pclk ở ST_DONE
            cmd_done_o <= 1'b0;

            case (state)
                // -------------------------------------------------------------
                // ST_IDLE: Chờ lệnh mới từ CPU
                // -------------------------------------------------------------
                ST_IDLE: begin
                    phase   <= 2'd0;
                    bit_cnt <= 3'd7;
                    // FIX: bo qua lenh cu con ton tai trong chu ky cmd_done_o = 1
                    if (has_cmd && !cmd_done_o) begin
                        tx_sr <= tx_data_i; // Nạp sẵn byte cần ghi
                        if (cmd_sta_i)      state <= ST_START;
                        else if (cmd_wr_i)  state <= ST_WRITE;
                        else if (cmd_rd_i)  state <= ST_READ;
                        else if (cmd_sto_i) state <= ST_STOP;
                    end
                end

                // -------------------------------------------------------------
                // ST_START: Phát điều kiện START hoặc Repeated START
                // -------------------------------------------------------------
                ST_START: begin
                    if (tick_4x_i) begin
                        phase <= phase + 2'd1;
                        case (phase)
                            2'd0: begin scl_out <= 1'b0; sda_out <= 1'b1; end // FIX: SDA len 1 khi SCL con thap (Repeated START)
                            2'd1: begin scl_out <= 1'b1; sda_out <= 1'b1; end
                            2'd2: begin scl_out <= 1'b1; sda_out <= 1'b0; i2c_busy_o <= 1'b1; end // SDA 1->0 khi SCL=1
                            2'd3: begin
                                scl_out <= 1'b0; sda_out <= 1'b0;
                                bit_cnt <= 3'd7;
                                // Nếu lệnh có kèm WR (ví dụ STA + WR địa chỉ) thì sang ST_WRITE luôn
                                if (cmd_wr_i)      state <= ST_WRITE;
                                else if (cmd_rd_i) state <= ST_READ;
                                else               state <= ST_DONE;
                            end
                        endcase
                    end
                end

                // -------------------------------------------------------------
                // ST_WRITE: Dịch 8 bit từ tx_sr[7] ra đường SDA (MSB First)
                // -------------------------------------------------------------
                ST_WRITE: begin
                    if (tick_4x_i) begin
                        phase <= phase + 2'd1;
                        case (phase)
                            2'd0: begin scl_out <= 1'b0; sda_out <= tx_sr[7]; end // Đặt bit ra SDA khi SCL=0
                            2'd1: begin scl_out <= 1'b1; end                      // Nâng SCL=1
                            2'd2: begin scl_out <= 1'b1; end                      // Giữ SCL=1
                            2'd3: begin
                                scl_out <= 1'b0;                                  // Hạ SCL=0
                                tx_sr   <= {tx_sr[6:0], 1'b0};                    // Dịch trái chuẩn bị bit kế tiếp
                                if (bit_cnt == 3'd0) state   <= ST_WR_ACK;
                                else                 bit_cnt <= bit_cnt - 3'd1;
                            end
                        endcase
                    end
                end

                // -------------------------------------------------------------
                // ST_WR_ACK: Chu kỳ thứ 9 - Thả SDA để đọc ACK/NACK từ Slave
                // -------------------------------------------------------------
                ST_WR_ACK: begin
                    if (tick_4x_i) begin
                        phase <= phase + 2'd1;
                        case (phase)
                            2'd0: begin scl_out <= 1'b0; sda_out <= 1'b1; end     // Thả nổi SDA (sda_out=1 -> Z)
                            2'd1: begin scl_out <= 1'b1; end                      // Nâng SCL=1
                            2'd2: begin scl_out <= 1'b1; rx_ack_o <= sda_sync_i; end // Lấy mẫu ACK từ Slave
                            2'd3: begin
                                scl_out <= 1'b0;
                                if (cmd_sto_i) state <= ST_STOP;
                                else           state <= ST_DONE;
                            end
                        endcase
                    end
                end

                // -------------------------------------------------------------
                // ST_READ: Đọc 8 bit từ Slave vào rx_sr (MSB First)
                // -------------------------------------------------------------
                ST_READ: begin
                    if (tick_4x_i) begin
                        phase <= phase + 2'd1;
                        case (phase)
                            // TODO 1: Hoàn thiện 4 pha của ST_READ
                            // - Phase 0: Hạ scl_out = 0, thả nổi sda_out = 1 (để Slave lái SDA)
                            // - Phase 1: Nâng scl_out = 1
                            // - Phase 2: Giữ scl_out = 1, dịch bit đọc được vào rx_sr: rx_sr <= {rx_sr[6:0], sda_sync_i};
                            // - Phase 3: Hạ scl_out = 0. Kiểm tra nếu bit_cnt == 0 thì chuyển state <= ST_RD_ACK,
                            //            ngược lại giảm bit_cnt đi 1.
                            2'd0: begin scl_out <= 1'b0; sda_out <= 1'b1; end
                            2'd1: begin scl_out <= 1'b1; end
                            2'd2: begin scl_out <= 1'b1; rx_sr <= {rx_sr[6:0], sda_sync_i}; end
                            2'd3: begin 
                                scl_out <= 1'b0;
                                if (bit_cnt == 0) state <= ST_RD_ACK;
                                else bit_cnt <= bit_cnt - 3'b1;
                            end 
                        endcase
                    end
                end

                // -------------------------------------------------------------
                // ST_RD_ACK: Chu kỳ thứ 9 sau khi đọc - Master phát ACK hoặc NACK
                // -------------------------------------------------------------
                ST_RD_ACK: begin
                    if (tick_4x_i) begin
                        phase <= phase + 2'd1;
                        case (phase)
                            // TODO 2: Hoàn thiện 4 pha của ST_RD_ACK
                            // - Phase 0: Hạ scl_out = 0, xuất sda_out <= cmd_ack_i (0 là ACK, 1 là NACK)
                            // - Phase 1: Nâng scl_out = 1
                            // - Phase 2: Giữ scl_out = 1, đồng thời chốt dữ liệu ra ngoài: rx_data_o <= rx_sr;
                            // - Phase 3: Hạ scl_out = 0. Nếu có cmd_sto_i thì sang ST_STOP, ngược lại sang ST_DONE.
                            2'd0: begin scl_out <= 1'b0; sda_out <= cmd_ack_i; end 
                            2'd1: begin scl_out <= 1'b1; end 
                            2'd2: begin scl_out <= 1'b1; rx_data_o <= rx_sr; end
                            2'd3: begin 
                                scl_out <= 1'b0;
                                if (cmd_sto_i) state <= ST_STOP;
                                else state <= ST_DONE;
                            end
                        endcase
                    end
                end

                // -------------------------------------------------------------
                // ST_STOP: Phát điều kiện STOP (SDA chuyển từ 0 -> 1 khi SCL = 1)
                // -------------------------------------------------------------
                ST_STOP: begin
                    if (tick_4x_i) begin
                        phase <= phase + 2'd1;
                        case (phase)
                            // TODO 3: Hoàn thiện 4 pha của ST_STOP
                            // - Phase 0: scl_out <= 1'b0; sda_out <= 1'b0; (Đảm bảo SDA=0 trước)
                            // - Phase 1: scl_out <= 1'b1; sda_out <= 1'b0; (Nâng SCL lên 1 trước)
                            // - Phase 2: scl_out <= 1'b1; sda_out <= 1'b1; i2c_busy_o <= 1'b0; (Nhả SDA lên 1 -> STOP!)
                            // - Phase 3: Chuyển state <= ST_DONE;
                            2'd0: begin scl_out <= 1'b0; sda_out <= 1'b0; end 
                            2'd1: begin scl_out <= 1'b1; sda_out <= 1'b0; end 
                            2'd2: begin scl_out <= 1'b1; sda_out <= 1'b1; i2c_busy_o <= 1'b0; end
                            2'd3: begin state <= ST_DONE; end
                        endcase
                    end
                end

                // -------------------------------------------------------------
                // ST_DONE: Báo hoàn thành lệnh (1 clock pulse) rồi về ST_IDLE
                // -------------------------------------------------------------
                ST_DONE: begin
                    cmd_done_o <= 1'b1;
                    state      <= ST_IDLE;
                end

                default: state <= ST_IDLE;
            endcase
        end
    end

endmodule
