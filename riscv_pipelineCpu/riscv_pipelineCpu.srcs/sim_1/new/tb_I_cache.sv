`timescale 1ns / 1ps

// tb_icache: exercises I_cache (direct-mapped) through several scenarios.
// Uses the REAL Ram IP (depth=64, 64-bit wide, 512 bytes total, byte
// address, always-enable / no ena port -- matches the same IP config
// confirmed for D_cache).
//
// NOTE: test addresses are kept small (tag<=3) so all preload/access
// byte addresses stay within the real IP's 512-byte range.
//
//   S1: cold miss -> fill -> hit (word 0 of a block)
//   S2: same block, different word (word 1) -> should already be a HIT
//       (whole 128-bit block was filled by S1's miss, no second miss)
//   S3: different group (different cache index entirely) -> independent
//       cold miss, must not disturb S1/S2's block
//   S4: conflict miss -- same group as S1, different tag -> forces
//       direct-mapped overwrite of S1's block
//   S5: re-access S1's original tag/group after S4's overwrite -> must
//       now be a MISS (evicted), and refilling from BRAM must return the
//       ORIGINAL data (I_cache has no write-back, so BRAM content for
//       the original tag was never touched by the eviction in S4)
module tb_I_cache;

    logic clk = 0;
    always #5 clk = ~clk; // 100 MHz

    logic [7:0]  wea;
    logic [31:0] addra;
    logic [63:0] dina;
    logic [63:0] douta;

    Ram ram_inst (
        .clka(clk), .wea(wea), .addra(addra), .dina(dina), .douta(douta)
    );

    logic [31:0] addr;
    logic [31:0] instr;
    logic imReady;
    logic [31:0] icache_addra;

    I_cache dut (
        .clk(clk),
        .addr(addr),
        .douta(douta),
        .instr(instr),
        .imReady(imReady),
        .addra(icache_addra)
    );

    // Mux the shared BRAM port between the testbench's own preload/write
    // traffic and I_cache's normal read traffic.
    logic preload_mode;
    logic [31:0] tb_addra;
    logic [63:0] tb_dina;
    logic [7:0]  tb_wea;

    assign addra = preload_mode ? tb_addra : icache_addra;
    assign dina  = preload_mode ? tb_dina  : 64'h0;
    assign wea   = preload_mode ? tb_wea   : 8'h0;

    int pass_count = 0;
    int fail_count = 0;

    task automatic check(input logic cond, input string name);
        if (cond) begin
            pass_count++;
            $display("[PASS] %s", name);
        end else begin
            fail_count++;
            $display("[FAIL] %s", name);
        end
    endtask

    // unique per (tag, group, word-in-block) test value
    function automatic [31:0] val(input int t, input int g, input int w);
        val = (t << 8) | (g << 4) | w;
    endfunction

    // build a CPU-side address from (tag, group, word-in-block)
    // layout: {reserve(20), tag(5), index[4:2]=group(3), index[1:0]=w(2), offset(2)}
    function automatic [31:0] mk_addr(input int t, input int g, input int w);
        mk_addr = {20'd0, t[4:0], g[2:0], w[1:0], 2'b00};
    endfunction

    task automatic preload_block(input int t, input int g);
        // matches I_cache's bram_addr0/1 formula: byte addr = (t<<7)|(g<<4)
        int base_byte;
        base_byte = (t << 7) | (g << 4);
        preload_mode = 1'b1;
        tb_addra = base_byte;      tb_dina = {val(t,g,1), val(t,g,0)}; tb_wea = 8'hFF;
        @(posedge clk);
        tb_addra = base_byte + 8;  tb_dina = {val(t,g,3), val(t,g,2)}; tb_wea = 8'hFF;
        @(posedge clk);
        tb_wea = 8'h00;
        preload_mode = 1'b0;
    endtask

    task automatic do_access(input [31:0] a);
        addr = a;
        repeat (5) @(posedge clk); // enough for the 3-state miss sequence
    endtask

    initial begin
        // -- deterministic cold start (no reset in RTL) -- //
        for (int i = 0; i < 32; i++)
            dut.cache_table[i] = 38'h0;

        preload_mode = 1'b0;
        addr = 32'h0;
        @(posedge clk);

        // -- preload BRAM: tag=1/group=2, tag=1/group=3, tag=3/group=2 -- //
        // (kept small so byte addresses stay within the real IP's 512B range)
        preload_block(1, 2);
        preload_block(1, 3);
        preload_block(3, 2);
        @(posedge clk);

        // ================= S1: cold miss, word0 of tag=1/group=2 ================= //
        do_access(mk_addr(1, 2, 0));
        check(imReady == 1'b1, "S1: hit after cold miss fill");
        check(instr == val(1,2,0), "S1: instr == val(1,2,0)");

        // ================= S2: same block, word1 -- should already hit ================= //
        addr = mk_addr(1, 2, 1);
        @(posedge clk); // combinational hit, no miss handling needed
        check(imReady == 1'b1, "S2: word1 already hit (whole block filled by S1)");
        check(instr == val(1,2,1), "S2: instr == val(1,2,1)");

        // ================= S3: different group -- independent cold miss ================= //
        do_access(mk_addr(1, 3, 0));
        check(imReady == 1'b1, "S3: hit after cold miss fill (different group)");
        check(instr == val(1,3,0), "S3: instr == val(1,3,0)");

        // confirm S1's block is untouched by S3's fill
        addr = mk_addr(1, 2, 0);
        @(posedge clk);
        check(imReady == 1'b1 && instr == val(1,2,0),
              "S3: group=2 block still intact after filling group=3");

        // ================= S4: conflict miss -- same group=2, different tag=3 ================= //
        do_access(mk_addr(3, 2, 0));
        check(imReady == 1'b1, "S4: hit after conflict-miss overwrite");
        check(instr == val(3,2,0), "S4: instr == val(3,2,0)");

        // ================= S5: re-access evicted tag=1/group=2 -- must miss & refill correctly ================= //
        addr = mk_addr(1, 2, 0);
        @(posedge clk);
        check(imReady == 1'b0, "S5: tag=1/group=2 now MISSES (evicted by S4)");
        do_access(mk_addr(1, 2, 0));
        check(imReady == 1'b1, "S5: hit after refill");
        check(instr == val(1,2,0), "S5: instr == val(1,2,0) (original data intact in BRAM)");

        $display("--------------------------------------------");
        $display("PASS=%0d FAIL=%0d", pass_count, fail_count);

        $finish;
    end

endmodule