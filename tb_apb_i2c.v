`timescale 1ns / 1ps

module tb_apb_i2c;

    // -------------------------------------------------------------------------
    // 1. Khai báo tín hiệu hệ thống & APB
    // -------------------------------------------------------------------------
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

    // Biến 32-bit hứng dữ liệu khi CPU đọc từ thanh ghi RXR
    reg  [31:0] rx_val;

    // Ket qua tu dong kiem tra
    integer     err_cnt = 0;
    reg         last_rx_ack;   // RX_ACK cua lenh vua xong (SR bit 2)

    // Tín hiệu I2C Open-Drain
    wire        scl_pad_i, scl_pad_oe;
    wire        sda_pad_i, sda_pad_oe;
    wire        i2c_scl, i2c_sda;

    // Slave giả lập kéo đường SDA (0: thả nổi, 1: kéo xuống 0 để phát ACK/Data)
    reg         slave_sda_oe = 1'b0;

    // Slave giả lập kéo đường SCL xuống 0 để thực hiện Clock Stretching
    reg         slave_scl_oe = 1'b0;
    integer     stretch_ns   = 0;      // 0: không stretch; >0: giữ SCL thấp bấy nhiêu ns

    // -------------------------------------------------------------------------
    // 2. Mô hình hóa đường truyền Open-Drain (Pull-up + Tri-state buffer)
    // -------------------------------------------------------------------------
    assign i2c_scl   = scl_pad_oe   ? 1'b0 : 1'bz;
    assign i2c_scl   = slave_scl_oe ? 1'b0 : 1'bz; // Slave cùng đấu vào dây SCL (clock stretching)
    assign i2c_sda   = sda_pad_oe   ? 1'b0 : 1'bz;
    assign i2c_sda   = slave_sda_oe ? 1'b0 : 1'bz; // Slave cùng đấu vào dây SDA

    pullup(i2c_scl);
    pullup(i2c_sda);

    assign scl_pad_i = i2c_scl;
    assign sda_pad_i = i2c_sda;

    // -------------------------------------------------------------------------
    // 3. Khởi tạo DUT (Device Under Test)
    // -------------------------------------------------------------------------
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

    // Tạo xung nhịp PCLK = 50 MHz (Chu kỳ = 20ns -> đảo mức mỗi 10ns)
    initial pclk = 1'b0;
    always #10 pclk = ~pclk;

    // -------------------------------------------------------------------------
    // 4. Các Task mô phỏng hoạt động đọc/ghi của CPU trên Bus APB
    // -------------------------------------------------------------------------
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

    // Task chờ cờ ngắt i2c_irq bật lên 1 rồi tự động xóa cờ ngắt (W1C)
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

    // Task phát STA + WR một byte địa chỉ, trả về thời gian hoàn thành lệnh (ns)
    task cmd_sta_wr(input [7:0] b, output integer dur);
        integer t0;
        begin
            apb_write(8'h08, {24'd0, b});
            t0 = $time;
            apb_write(8'h10, 32'h09);
            wait_i2c_done();
            dur = $time - t0;
        end
    endtask

    // -------------------------------------------------------------------------
    // 5. Mô hình I2C Slave VIP (Bắt đúng START/STOP, hỗ trợ Write & Read 0xC3)
    // -------------------------------------------------------------------------
    reg [7:0] slave_rx_addr;
    reg [7:0] slave_tx_data = 8'hC3;
    reg       slave_active  = 1'b0;
    integer   i;
    integer   dur_a, dur_b;

    // Reset trạng thái Slave ngay khi phát hiện điều kiện STOP (SDA 0->1 khi SCL=1)
    always @(posedge i2c_sda) begin
        if (i2c_scl === 1'b1) begin
            slave_active <= 1'b0;
            slave_sda_oe <= 1'b0;
        end
    end

    // Bắt điều kiện START (SDA 1->0 khi SCL=1)
    always @(negedge i2c_sda) begin
        if (i2c_scl === 1'b1 && !slave_active) begin
            slave_active = 1'b1;
            $display("[%0t] [SLAVE VIP] Phat hien dieu kien START!", $time);

            // 1. Thu 8 bit đầu tiên (7-bit Addr + 1-bit R/W) ở sườn lên SCL
            for (i = 7; i >= 0; i = i - 1) begin
                @(posedge i2c_scl);
                slave_rx_addr[i] = i2c_sda;
            end

            // Kiểm tra đúng địa chỉ 7'h50 (0xA0 hoặc 0xA1) mới trả ACK
            if (slave_rx_addr[7:1] == 7'h50) begin
                @(negedge i2c_scl);
                slave_sda_oe <= 1'b1; // Kéo SDA = 0 (Trả ACK)
                if (stretch_ns > 0) begin
                    // Giữ SCL thấp ở đầu chu kỳ ACK -> Master phải đứng chờ rồi mới lấy mẫu ACK
                    slave_scl_oe = 1'b1;
                    #(stretch_ns);
                    slave_scl_oe = 1'b0;
                end
                @(negedge i2c_scl);
                slave_sda_oe <= 1'b0; // Nhả SDA

                // 2. Xử lý theo bit R/W (0 = Write, 1 = Read)
                if (slave_rx_addr[0] == 1'b0) begin
                    // Master GHI: Đợi 8 bit dữ liệu rồi trả ACK
                    repeat (8) @(negedge i2c_scl);
                    slave_sda_oe <= 1'b1;
                    @(negedge i2c_scl);
                    slave_sda_oe <= 1'b0;
                end else begin
                    // Master ĐỌC: Đẩy từng bit của 0xC3 ra SDA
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

    // -------------------------------------------------------------------------
    // 6. Kịch bản Kiểm thử Chính (Main Test Stimulus)
    // -------------------------------------------------------------------------
    initial begin
        $timeformat(-9, 0, " ns", 10); // FIX: %t in ra ns dung don vi
        $dumpfile("tb_apb_i2c.vcd");
        $dumpvars(0, tb_apb_i2c);

        // Khởi tạo và Reset hệ thống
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

        // Cấu hình PRESCALE (0x04) = 4 và bật CTRL (0x00) = 0x03 (CORE_EN=1, IRQ_EN=1)
        apb_write(8'h04, 32'd4);
        apb_write(8'h00, 32'h03);

        // ---------------------------------------------------------------------
        // TEST 1: GHI 1 BYTE (0xA5) vào Slave có địa chỉ 0x50
        // ---------------------------------------------------------------------
        $display("=== TEST 1: WRITE DATA (0xA5) ===");
        apb_write(8'h08, 32'hA0); // Ghi 0xA0 (Addr 0x50 + Write 0) vào TXR
        apb_write(8'h10, 32'h09); // Ghi STA=1, WR=1 vào CMD
        wait_i2c_done();
        if (last_rx_ack !== 1'b0) begin err_cnt = err_cnt + 1; 
            $display("[FAIL] T1: Slave phai ACK dia chi 0xA0"); 
        end

        apb_write(8'h08, 32'hA5); // Ghi dữ liệu 0xA5 vào TXR
        apb_write(8'h10, 32'h0A); // Ghi WR=1, STO=1 vào CMD
        wait_i2c_done();
        if (last_rx_ack !== 1'b0) begin err_cnt = err_cnt + 1;
            $display("[FAIL] T1: Slave phai ACK du lieu 0xA5"); 
        end
        else
            $display("[PASS] T1: Write 0xA5 duoc ACK");

        // Nghỉ 500ns để bus I2C ổn định hoàn toàn sau STOP
        #500;

        // ---------------------------------------------------------------------
        // TEST 2: ĐỌC 1 BYTE (0xC3) từ Slave có địa chỉ 0x50
        // ---------------------------------------------------------------------
        $display("=== TEST 2: READ DATA (0xC3) ===");
        apb_write(8'h08, 32'hA1); // Ghi 0xA1 (Addr 0x50 + Read 1) vào TXR
        apb_write(8'h10, 32'h09); // Ghi STA=1, WR=1 vào CMD
        wait_i2c_done();
        if (last_rx_ack !== 1'b0) begin err_cnt = err_cnt + 1;
             $display("[FAIL] T2: Slave phai ACK dia chi 0xA1"); 
        end

        apb_write(8'h10, 32'h16); // Ghi RD=1, ACK=1 (NACK), STO=1 vào CMD
        wait_i2c_done();

        // Đọc kết quả từ thanh ghi RXR (0x0C) và tự động so sánh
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
        apb_write(8'h10, 32'h09); // STA + WR
        wait_i2c_done();
        if (last_rx_ack === 1'b1) 
            $display("[PASS] T3: Nhan NACK khi sai dia chi");
        else begin err_cnt = err_cnt + 1; 
            $display("[FAIL] T3: Phai la NACK"); 
        end
        
        apb_write(8'h10, 32'h02); // STO
        wait_i2c_done();

        #500;

        // ---------------------------------------------------------------------
        // TEST 4: REPEATED START: WRITE addr -> STA+WR (0xA1) -> READ -> STOP
        // ---------------------------------------------------------------------
        $display("=== TEST 4: REPEATED START (WRITE roi READ) ===");
        apb_write(8'h08, 32'hA0);
        apb_write(8'h10, 32'h09); // STA + WR addr(W)
        wait_i2c_done();
        apb_write(8'h08, 32'h10);
        apb_write(8'h10, 32'h08); // WR 1 byte, khong STOP
        wait_i2c_done();
        apb_write(8'h08, 32'hA1);
        apb_write(8'h10, 32'h09); // Repeated START + WR addr(R)
        wait_i2c_done();
        if (last_rx_ack !== 1'b0) begin err_cnt = err_cnt + 1; 
            $display("[FAIL] T4: Repeated START khong duoc ACK"); 
        end
        
        apb_write(8'h10, 32'h16); // RD + NACK + STO
        wait_i2c_done();
        apb_read(8'h0C, rx_val);
        if (rx_val[7:0] === 8'hC3) 
            $display("[PASS] T4: Repeated START doc 0x%02h", rx_val[7:0]);
        else begin err_cnt = err_cnt + 1; 
            $display("[FAIL] T4: Ky vong 0xC3, nhan 0x%02h", rx_val[7:0]);
        end

        #500;

        // ---------------------------------------------------------------------
        // TEST 5: CLOCK STRETCHING - Slave giữ SCL thấp 3000ns ở chu kỳ ACK
        // ---------------------------------------------------------------------
        $display("=== TEST 5: CLOCK STRETCHING ===");
        // 5a: không stretch -> đo thời gian chuẩn
        stretch_ns = 0;
        cmd_sta_wr(8'hA0, dur_a);
        apb_write(8'h08, 32'h5A); // Slave VIP cần nhận đủ 1 byte dữ liệu mới hoàn tất giao dịch
        apb_write(8'h10, 32'h0A); // WR + STO
        wait_i2c_done();
        #500;
        // 5b: có stretch
        stretch_ns = 3000;
        cmd_sta_wr(8'hA0, dur_b);
        if (last_rx_ack !== 1'b0) begin err_cnt = err_cnt + 1; 
            $display("[FAIL] T5: ACK sai khi co stretching"); end
        if (dur_b >= dur_a + 2500) 
            $display("[PASS] T5: Master cho Slave nha SCL (chuan %0d ns, stretch %0d ns)", dur_a, dur_b);
        else begin err_cnt = err_cnt + 1;
             $display("[FAIL] T5: Master khong cho stretching (chuan %0d ns, stretch %0d ns)", dur_a, dur_b); end
        stretch_ns = 0;
        
        apb_write(8'h08, 32'h5A);
        apb_write(8'h10, 32'h0A); // WR + STO
        wait_i2c_done();

        #500;
        if (err_cnt == 0)
            $display("=== TAT CA TEST PASS ===");
        else
            $display("=== CO %0d LOI ===", err_cnt);
            
        $display("=== KET THUC MO PHONG! ===");
        $finish;
    end

endmodule
