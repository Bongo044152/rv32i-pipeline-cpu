/**
 * Instr_memory: fetch 端的位址路由，內含 I_cache
 *
 * 合法的 fetch 範圍只有 0x800 ~ 0xfff (memory map 見下方)。
 *
 * memory map：doc/Report.md 1.2
 */

module Instr_memory(
    // fetch interface
    input  logic        clk,
    input  logic [31:0] addr,     // fetch address (PC)
    output logic [31:0] instr,    // fetched instruction
    output logic        imReady,  // fetch ready

    // BRAM control interface (I_cache's native Port A signals)
    input  logic [63:0] douta,    // BRAM data output (read from BRAM)
    output logic [31:0] addra     // BRAM address
    );

    /*
    # memory map:
        + MMIO (1K): 0x00 ~ 0x3ff
        + RAM  (1K): 0x400 ~ 0x7ff
        + Instruction Memory (2K): 0x800 ~ 0xfff  (the only range legal
          to FETCH from)
    */

    // -- Instruction memory router -- //
    // Legal fetch range is 0x800~0xfff; fetching from MMIO/RAM range is
    // an illegal instruction-side access (mirrors Data_memory's
    // to_instr_memory illegal-access check on the data side).
    logic to_instr_memory;
    assign to_instr_memory = |(~32'h7ff & addr) && !(|(~32'hfff & addr)); // >0x7ff and <=0xfff

    logic [31:0] icache_instr;
    logic        icache_imReady;
    I_cache icache(
        .clk(clk),
        .addr(addr),
        .douta(douta),
        .instr(icache_instr),
        .imReady(icache_imReady),
        .addra(addra)
    );

    // NOTE: I_cache 沒有 req_valid，非法位址仍會發出 BRAM 讀取並可能換掉
    // cache line，這裡只能覆蓋輸出。
    // 非法 fetch：instr = 0 (等同 nop)，直接 ready 避免 deadlock。
    // TODO: 改成觸發 instruction access fault
    always_comb begin
        if (to_instr_memory) begin
            instr   = icache_instr;
            imReady = icache_imReady;
        end else begin
            // illegal fetch address (MMIO/RAM range)
            instr   = 32'd0;
            imReady = 1'b1;
        end
    end

endmodule
