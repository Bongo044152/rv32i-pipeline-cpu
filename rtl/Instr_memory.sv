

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

    // instr + imReady router (decision)
    //
    // NOTE: unlike D_cache, I_cache has no `req_valid` gating input --
    // it opportunistically processes whatever `addr` currently is,
    // every cycle, regardless of whether that address is actually
    // legal. This means when `addr` falls in the illegal (MMIO/RAM)
    // range, I_cache STILL issues real BRAM traffic and may evict/
    // pollute a legitimate cache line at that index -- this router can
    // only override the OUTWARD-facing `instr`/`imReady`, it cannot
    // prevent I_cache's internal state from being disturbed. If this
    // matters, I_cache would need the same req_valid treatment D_cache
    // already has; not added here since that's a separate interface
    // decision.
    //
    // The illegal-fetch branch mirrors Data_memory's to_instr_memory
    // handling: assert imReady=1 immediately to avoid a pipeline
    // deadlock, without claiming any real instruction was fetched.
    // TODO: trigger an instruction-access-fault interrupt here instead.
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
