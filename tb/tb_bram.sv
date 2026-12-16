`timescale 1ns / 1ps

// test/check bram
//
// 確認：
//  1. 驗證/確認 寫入邏輯
//  2. 驗證/確認 地址與資料的關係 -> 見下方 NOTE
//  3. 驗證/確認 port A 與 B 之間的交互關係 -> Port A 寫入，Port B 讀取
//
//   1. 發出寫入指令，位置 0x0 值 0x32
//   2. 發出讀取指令，位置 0x0
//   3. 檢查返回值
//
// NOTE: With Generate Byte-Wide address set, each 32 bit location would be byte addressable : 0x00, 0x04, 0x08...
// If you have not set the Generate Byte-wide address, then each address location would be word addressable: 0x00, 0x01,0x02...
// ref: https://adaptivesupport.amd.com/s/question/0D54U00008XkSRbSAN/embedded-memory-generator-addressing?language=en_US

module tb_bram;

    logic clka = 0;
    logic [7:0]  wea;
    logic [31:0] addra;
    logic [63:0] dina;
    logic [63:0] douta;

    logic clkb = 0;
    logic [7:0]  web;
    logic [31:0] addrb;
    logic [63:0] dinb;
    logic [63:0] doutb;

    Ram dut (
        .clka(clka), .wea(wea), .addra(addra), .dina(dina), .douta(douta),
        .clkb(clkb), .web(web), .addrb(addrb), .dinb(dinb), .doutb(doutb)
    );

    always #5 clka = ~clka; // 100 MHz
    always #5 clkb = ~clkb;

    initial begin
        wea   = 8'h00;
        addra = 32'h0;
        dina  = 64'h0;
        web   = 8'h00;
        addrb = 32'h0;
        dinb  = 64'h0;
        @(posedge clka);

        // ---- Step 1/2/3: write 0x0 via Port A, read 0x0 via Port A ---- //
        // 1. 發出寫入指令，位置 0x0 值 0x32
        addra = 32'h0;
        dina  = 64'h0000_0000_0000_0032;
        wea   = 8'hFF;              // full word write, all 8 byte lanes enabled
        @(posedge clka);
        wea   = 8'h00;              // deassert write

        // 2. 發出讀取指令，位置 0x0
        addra = 32'h0;
        @(posedge clka);            // address captured this edge
        @(posedge clka);            // douta valid (1-cycle read latency)

        // 3. 檢查返回值
        if (douta === 64'h0000_0000_0000_0032)
            $display("[PASS] Port A write/read @0x0: douta=%h", douta);
        else
            $display("[FAIL] Port A write/read @0x0: got=%h expect=%h", douta, 64'h0000_0000_0000_0032);

        // ---- Step 3 (new): Port A 寫入，Port B 讀取 ---- //
        // word addr 0x8 (next 64-bit word, byte-address granularity is 8)
        addra = 32'h8;
        dina  = 64'hDEAD_BEEF_CAFE_1234;
        wea   = 8'hFF;
        @(posedge clka);
        wea   = 8'h00;

        // 讀取交給 Port B，位址跟剛才 Port A 寫入的位址一致
        addrb = 32'h8;
        @(posedge clkb);            // address captured this edge
        @(posedge clkb);            // doutb valid (1-cycle read latency)

        if (doutb === 64'hDEAD_BEEF_CAFE_1234)
            $display("[PASS] Port A write -> Port B read @0x8: doutb=%h", doutb);
        else
            $display("[FAIL] Port A write -> Port B read @0x8: got=%h expect=%h", doutb, 64'hDEAD_BEEF_CAFE_1234);

        $finish;
    end

endmodule