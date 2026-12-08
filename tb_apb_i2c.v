`timescale 1ns / 1ps

module tb_apb_i2c;

    reg         pclk;
    reg         presetn;
    reg         psel;
    reg         penable;
    reg         pwrite;
    reg  [7:0]  paddr;
    reg  [31:0] pwdata;
    wire [31:0] prdata;
    wire        pready;
    wire        pslverr;
    wire        i2c_irq;

    reg  [31:0] rx_val;

    integer     err_cnt = 0;
    reg         last_rx_ack;  

    wire        scl_pad_i, scl_pad_oe;
    wire        sda_pad_i, sda_pad_oe;
    wire        i2c_scl, i2c_sda;

    reg         slave_sda_oe = 1'b0;

    assign i2c_scl   = scl_pad_oe   ? 1'b0 : 1'bz;
    assign i2c_sda   = sda_pad_oe   ? 1'b0 : 1'bz;
    assign i2c_sda   = slave_sda_oe ? 1'b0 : 1'bz; // Slave cùng đấu vào dây SDA

    pullup(i2c_scl);
    pullup(i2c_sda);

    assign scl_pad_i = i2c_scl;
    assign sda_pad_i = i2c_sda;

    apb_i2c_master_top u_dut (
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
        .scl_pad_i  (scl_pad_i),
        .scl_pad_oe (scl_pad_oe),
        .sda_pad_i  (sda_pad_i),
        .sda_pad_oe (sda_pad_oe)
    );

    initial pclk = 1'b0;
    always #10 pclk = ~pclk;

    task apb_write(input [7:0] addr, input [31:0] data);
        begin
            @(posedge pclk);
            psel    <= 1'b1;
            penable <= 1'b0;
            pwrite  <= 1'b1;
            paddr   <= addr;
            pwdata  <= data;
            @(posedge pclk);
            penable <= 1'b1;
            @(posedge pclk);
            psel    <= 1'b0;
            penable <= 1'b0;
            pwrite  <= 1'b0;
        end
    endtask

    task apb_read(input [7:0] addr, output [31:0] data);
        begin
            @(posedge pclk);
            psel    <= 1'b1;
            penable <= 1'b0;
            pwrite  <= 1'b0;
            paddr   <= addr;
            @(posedge pclk);
            penable <= 1'b1;
            @(posedge pclk);
            data    = prdata;
            psel    <= 1'b0;
            penable <= 1'b0;
        end
    endtask

    task wait_i2c_done();
        reg [31:0] sr_val;
        begin
            wait (i2c_irq == 1'b1);
            apb_read(8'h14, sr_val); // Đọc thanh ghi SR (0x14)
            last_rx_ack = sr_val[2];
            $display("[%0t] I2C Command Done! SR = 0x%02h (RX_ACK = %b)", $time, sr_val[7:0], sr_val[2]);
            apb_write(8'h14, 32'h0000_0008); // Ghi 1 vào bit [3] để xóa cờ ngắt (W1C)
        end
    endtask

    reg [7:0] slave_rx_addr;
    reg [7:0] slave_tx_data = 8'hC3;
    reg       slave_active  = 1'b0;
    integer   i;

    always @(posedge i2c_sda) begin
        if (i2c_scl === 1'b1) begin
            slave_active <= 1'b0;
            slave_sda_oe <= 1'b0;
        end
    end

    always @(negedge i2c_sda) begin
        if (i2c_scl === 1'b1 && !slave_active) begin
            slave_active = 1'b1;
            $display("[%0t] [SLAVE VIP] Phat hien dieu kien START!", $time);

            for (i = 7; i >= 0; i = i - 1) begin
                @(posedge i2c_scl);
                slave_rx_addr[i] = i2c_sda;
            end

            if (slave_rx_addr[7:1] == 7'h50) begin
                @(negedge i2c_scl);
                slave_sda_oe <= 1'b1; // Kéo SDA = 0 (Trả ACK)
                @(negedge i2c_scl);
                slave_sda_oe <= 1'b0; // Nhả SDA

                if (slave_rx_addr[0] == 1'b0) begin
                    // Master GHI: Đợi 8 bit dữ liệu rồi trả ACK
                    repeat (8) @(negedge i2c_scl);
                    slave_sda_oe <= 1'b1;
                    @(negedge i2c_scl);
                    slave_sda_oe <= 1'b0;
                end else begin
                    $display("[%0t] [SLAVE VIP] Nhan lenh READ -> Dang gui 0x%02h...", $time, slave_tx_data);
                    for (i = 7; i >= 0; i = i - 1) begin
                        slave_sda_oe <= ~slave_tx_data[i];
                        @(negedge i2c_scl);
                    end
                    slave_sda_oe <= 1'b0; // Thả SDA ở chu kỳ thứ 9 cho Master gửi NACK
                end
            end else begin
                $display("[%0t] [SLAVE VIP] Sai dia chi (0x%02h) -> Khong tra ACK!", $time, slave_rx_addr);
            end
            slave_active = 1'b0;
        end
    end

    initial begin
        $timeformat(-9, 0, " ns", 10); 
        $dumpfile("tb_apb_i2c.vcd");
        $dumpvars(0, tb_apb_i2c);

        presetn = 1'b0;
        psel    = 1'b0;
        penable = 1'b0;
        pwrite  = 1'b0;
        paddr   = 8'h00;
        pwdata  = 32'h0;
        rx_val  = 32'h0;
        #100;
        presetn = 1'b1;
        #40;

        $display("=== BAT DAU MO PHONG APB-TO-I2C MASTER ===");

        apb_write(8'h04, 32'd4);
        apb_write(8'h00, 32'h03);

        // ---------------------------------------------------------------------
        // TEST 1: GHI 1 BYTE (0xA5) vào Slave có địa chỉ 0x50
        // ---------------------------------------------------------------------
        $display("=== TEST 1: WRITE DATA (0xA5) ===");
        apb_write(8'h08, 32'hA0); 
        apb_write(8'h10, 32'h09); 
        wait_i2c_done();
        if (last_rx_ack !== 1'b0) begin err_cnt = err_cnt + 1; 
            $display("[FAIL] T1: Slave phai ACK dia chi 0xA0"); 
        end

        apb_write(8'h08, 32'hA5); 
        apb_write(8'h10, 32'h0A); 
        wait_i2c_done();
        if (last_rx_ack !== 1'b0) begin
            err_cnt = err_cnt + 1; 
            $display("[FAIL] T1: Slave phai ACK du lieu 0xA5"); 
        end else
            $display("[PASS] T1: Write 0xA5 duoc ACK");

        #500;

        // ---------------------------------------------------------------------
        // TEST 2: ĐỌC 1 BYTE (0xC3) từ Slave có địa chỉ 0x50
        // ---------------------------------------------------------------------
        $display("=== TEST 2: READ DATA (0xC3) ===");
        apb_write(8'h08, 32'hA1); 
        apb_write(8'h10, 32'h09); 
        wait_i2c_done();
        if (last_rx_ack !== 1'b0) begin 
            err_cnt = err_cnt + 1; 
            $display("[FAIL] T2: Slave phai ACK dia chi 0xA1");
        end

        apb_write(8'h10, 32'h16);
        wait_i2c_done();

        apb_read(8'h0C, rx_val);
        if (rx_val[7:0] === 8'hC3)
            $display("[%0t] [PASS] Doc du lieu thanh cong! RXR = 0x%02h", $time, rx_val[7:0]);
        else begin
            err_cnt = err_cnt + 1;
            $display("[%0t] [FAIL] Sai du lieu! Ky vong 0xC3, nhan duoc 0x%02h", $time, rx_val[7:0]);
        end

        #500;

        // ---------------------------------------------------------------------
        // TEST 3: SAI DIA CHI (0x60) -> Slave khong ACK, Master phai thay NACK
        // ---------------------------------------------------------------------
        $display("=== TEST 3: WRONG ADDRESS -> NACK ===");
        apb_write(8'h08, 32'hC0);
        apb_write(8'h10, 32'h09); 
        wait_i2c_done();
        if (last_rx_ack === 1'b1) 
            $display("[PASS] T3: Nhan NACK khi sai dia chi");
        else begin 
            err_cnt = err_cnt + 1;
            $display("[FAIL] T3: Phai la NACK"); 
        end
        
        apb_write(8'h10, 32'h02); 
        wait_i2c_done();

        #500;

        // ---------------------------------------------------------------------
        // TEST 4: REPEATED START: WRITE addr -> STA+WR (0xA1) -> READ -> STOP
        // ---------------------------------------------------------------------
        $display("=== TEST 4: REPEATED START (WRITE roi READ) ===");
        apb_write(8'h08, 32'hA0);
        apb_write(8'h10, 32'h09); 
        wait_i2c_done();
        apb_write(8'h08, 32'h10);
        apb_write(8'h10, 32'h08); 
        wait_i2c_done();
        apb_write(8'h08, 32'hA1);
        apb_write(8'h10, 32'h09); 
        wait_i2c_done();
        if (last_rx_ack !== 1'b0) begin 
            err_cnt = err_cnt + 1; 
            $display("[FAIL] T4: Repeated START khong duoc ACK"); 
        end
        
        apb_write(8'h10, 32'h16); 
        wait_i2c_done();
        apb_read(8'h0C, rx_val);
        if (rx_val[7:0] === 8'hC3) 
            $display("[PASS] T4: Repeated START doc 0x%02h", rx_val[7:0]);
        else begin 
            err_cnt = err_cnt + 1; 
            $display("[FAIL] T4: Ky vong 0xC3, nhan 0x%02h", rx_val[7:0]); 
        end

        #500;
        if (err_cnt == 0) 
            $display("=== TAT CA TEST PASS ===");
        else            
            $display("=== CO %0d LOI ===", err_cnt);
        $display("=== KET THUC MO PHONG! ===");
        $finish;
    end

endmodule
