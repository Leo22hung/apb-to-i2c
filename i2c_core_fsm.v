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
    input  wire       tick_4x_i,    

    input  wire       cmd_sta_i,
    input  wire       cmd_sto_i,
    input  wire       cmd_rd_i,
    input  wire       cmd_wr_i,
    input  wire       cmd_ack_i,    
    input  wire [7:0] tx_data_i,

    output reg  [7:0] rx_data_o,
    output reg        cmd_done_o,   
    output reg        i2c_busy_o,    
    output reg        rx_ack_o,      

    input  wire       scl_sync_i,
    input  wire       sda_sync_i,
    output wire       scl_pad_oe,  
    output wire       sda_pad_oe     
);

    localparam [2:0] ST_IDLE   = 3'd0,
                     ST_START  = 3'd1,
                     ST_WRITE  = 3'd2,
                     ST_WR_ACK = 3'd3,
                     ST_READ   = 3'd4,
                     ST_RD_ACK = 3'd5,
                     ST_STOP   = 3'd6,
                     ST_DONE   = 3'd7;

    reg [2:0] state;
    reg [1:0] phase;      
    reg [2:0] bit_cnt;    
    reg [7:0] tx_sr;      
    reg [7:0] rx_sr;      

    reg scl_out;
    reg sda_out;

    assign scl_pad_oe = ~scl_out;
    assign sda_pad_oe = ~sda_out;

    wire has_cmd = cmd_sta_i | cmd_sto_i | cmd_rd_i | cmd_wr_i;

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
                ST_IDLE: begin
                    phase   <= 2'd0;
                    bit_cnt <= 3'd7;
                    if (has_cmd && !cmd_done_o) begin
                        tx_sr <= tx_data_i; 
                        if (cmd_sta_i)      state <= ST_START;
                        else if (cmd_wr_i)  state <= ST_WRITE;
                        else if (cmd_rd_i)  state <= ST_READ;
                        else if (cmd_sto_i) state <= ST_STOP;
                    end
                end

                ST_START: begin
                    if (tick_4x_i) begin
                        phase <= phase + 2'd1;
                        case (phase)
                            2'd0: begin scl_out <= 1'b0; sda_out <= 1'b1; end 
                            2'd1: begin scl_out <= 1'b1; sda_out <= 1'b1; end
                            2'd2: begin scl_out <= 1'b1; sda_out <= 1'b0; i2c_busy_o <= 1'b1; end // SDA 1->0 khi SCL=1
                            2'd3: begin
                                scl_out <= 1'b0; sda_out <= 1'b0;
                                bit_cnt <= 3'd7;
                                if (cmd_wr_i)      state <= ST_WRITE;
                                else if (cmd_rd_i) state <= ST_READ;
                                else               state <= ST_DONE;
                            end
                        endcase
                    end
                end
                
                ST_WRITE: begin
                    if (tick_4x_i) begin
                        phase <= phase + 2'd1;
                        case (phase)
                            2'd0: begin scl_out <= 1'b0; sda_out <= tx_sr[7]; end 
                            2'd1: begin scl_out <= 1'b1; end                      
                            2'd2: begin scl_out <= 1'b1; end                     
                            2'd3: begin
                                scl_out <= 1'b0;                                  
                                tx_sr   <= {tx_sr[6:0], 1'b0};                   
                                if (bit_cnt == 3'd0) state   <= ST_WR_ACK;
                                else                 bit_cnt <= bit_cnt - 3'd1;
                            end
                        endcase
                    end
                end

                ST_WR_ACK: begin
                    if (tick_4x_i) begin
                        phase <= phase + 2'd1;
                        case (phase)
                            2'd0: begin scl_out <= 1'b0; sda_out <= 1'b1; end     
                            2'd1: begin scl_out <= 1'b1; end                      
                            2'd2: begin scl_out <= 1'b1; rx_ack_o <= sda_sync_i; end 
                            2'd3: begin
                                scl_out <= 1'b0;
                                if (cmd_sto_i) state <= ST_STOP;
                                else           state <= ST_DONE;
                            end
                        endcase
                    end
                end

                ST_READ: begin
                    if (tick_4x_i) begin
                        phase <= phase + 2'd1;
                        case (phase)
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

                ST_RD_ACK: begin
                    if (tick_4x_i) begin
                        phase <= phase + 2'd1;
                        case (phase)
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

                ST_STOP: begin
                    if (tick_4x_i) begin
                        phase <= phase + 2'd1;
                        case (phase)
                            2'd0: begin scl_out <= 1'b0; sda_out <= 1'b0; end 
                            2'd1: begin scl_out <= 1'b1; sda_out <= 1'b0; end 
                            2'd2: begin scl_out <= 1'b1; sda_out <= 1'b1; i2c_busy_o <= 1'b0; end
                            2'd3: begin state <= ST_DONE; end
                        endcase
                    end
                end

                ST_DONE: begin
                    cmd_done_o <= 1'b1;
                    state      <= ST_IDLE;
                end

                default: state <= ST_IDLE;
            endcase
        end
    end

endmodule
