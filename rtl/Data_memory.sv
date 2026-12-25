/**
 * Data_memory: data 端的位址路由，接 D_cache 與 MMIO_handler
 *
 * memory map 與 MMIO：doc/Report.md 1.2、1.3
 */

module Data_memory(
    // D-cache interface
    input logic clk,            // CPU clock source
    input logic req_valid,      // [Important] 本 cycle 是真的 lw / sw
    input logic [31:0] addr,    // reverse (20) | tag (6) | index (4) | offset (2)
    input logic wen,            // enable data write bit
    input logic [31:0] wdata,   // data to write
    output logic [31:0] data,   // data read out
    output logic dmReady,       // [Important] tell pipeline weither data ready or not

    // BRAM control interface
    input logic [63:0] doutb,   // BRAM data output (read from BRAM)
    output logic [31:0] addrb,  // BRAM address
    output logic [7:0] web,     // BRAM write enable
    output logic [63:0] dinb,   // BRAM data in (write into BRAM)

    // MMIO output (currently we don't have system bus)
    output logic [15:0] leds   // 16 leds
    );

    /*
    # memory map:
        + MMIO (1K): 0x00 ~ 0x3ff
        + RAM  (1K): 0x400 ~ 0x7ff  (RW)
        + Instruction Memory (2K): 0x800 ~ 0xfff  (R)
    */

    // -- Data memory router -- //
    // make decision:
    //  + to cache
    //  + to MMIO
    //  + to instruction memory (illegal access from data-side -- see
    //    note near the router mux below)
    //
    // NOTE: `(~mask & addr)` produces a 32-bit value, not a 1-bit
    // boolean -- it MUST be wrapped in a reduction-OR `|(...)` to turn
    // it into "is any of the upper bits set" (i.e. "greater than mask").
    logic to_mmio, to_cache, to_instr_memory;
    assign to_mmio = !(|(~32'h3ff & addr)); // not greater than 0x3ff
    assign to_cache = |(~32'h3ff & addr) && !(|(~32'h7ff & addr)); // >0x3ff and <=0x7ff
    assign to_instr_memory = |(~32'h7ff & addr); // greater than 0x7ff


    logic cache_req_valid;
    logic [31:0] cache_data;
    logic cache_dmReady;
    assign cache_req_valid = req_valid && to_cache;
    D_cache dcache(.req_valid(cache_req_valid), .data(cache_data), .dmReady(cache_dmReady), .*);

    logic mmio_req_vaild;
    logic [31:0] mmio_data;
    logic mmio_dmReady;
    assign mmio_req_vaild = req_valid && to_mmio;
    MMIO_handler mmio_handler(.req_valid(mmio_req_vaild), .data(mmio_data), .dmReady(mmio_dmReady), .*);

    // data 與 dmReady 要在這裡明確選擇：兩個子模組的同名 port 若都靠 .*
    // 接出來，會造成 multiple drivers。
    always_comb begin
        if(cache_req_valid) begin
            data = cache_data;
            dmReady = cache_dmReady;
        end else if(mmio_req_vaild) begin
            data = mmio_data;
            dmReady = mmio_dmReady;
        end else if(req_valid && to_instr_memory) begin
            // 非法存取：不動記憶體，讀到 0，直接 ready 避免 deadlock
            // TODO: 改成觸發 exception
            data = 32'd0;
            dmReady = 1'b1;
        end else begin
            data = 32'd0;   // default
            dmReady = 1'b1; // allow pipeline
        end
    end

endmodule


module MMIO_handler(
    // MMIO interface
    input logic clk,            // CPU clock source
    input logic req_valid,
    input logic [31:0] addr,    // reverse (20) | tag (6) | index (4) | offset (2)
    input logic wen,            // enable data write bit
    input logic [31:0] wdata,   // data to write
    output logic [31:0] data,   // data read out
    output logic dmReady,       // [reserve interface]

    // MMIO output (currently we don't have system bus)
    output logic [15:0] leds   // 16 leds
    );

    /*
    # MMIO
    ## device
        + led: 0x100 ~ 0x103 (RW)
    */

    logic [15:0] leds_reg;
    initial leds_reg = 16'd0;
    assign leds = leds_reg;

    assign dmReady = 1'b1;

    // 暫時比較爛的解決方案，反正目前 led 要讀
    assign data = {16'd0, leds_reg};

    always_ff @(posedge clk) begin
        if(req_valid && wen) begin
            // 暫時比較爛的解決方案，反正目前也只有支援 lw 指令
            if(32'h100 <= addr && addr <= 32'h103) begin
                leds_reg <= wdata[15:0];
            end
        end
    end
endmodule
