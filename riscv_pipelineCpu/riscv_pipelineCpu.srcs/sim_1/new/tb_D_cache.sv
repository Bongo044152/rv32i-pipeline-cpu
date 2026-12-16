`timescale 1ns / 1ps

// tb_dcache_full: comprehensive D_cache test suite.
//
// All testbench-driven inputs (req_valid, addr, wen, wdata, wea, addra,
// dina) are changed on NEGEDGE, never immediately after posedge with
// zero delay. Driving inputs at posedge creates a race between the
// testbench process and the DUT/BRAM always_ff processes waking on the
// same edge (simulator execution order across processes on the same
// edge is unspecified) -- negedge-driven inputs give a full half-cycle
// of margin, matching how a real upstream register's output would
// settle before the next capturing edge in actual hardware.
//
// Address layout: {reserve(20), tag(6), index(4), offset(2)}
// All test addresses use index=0, offset=0 -> addr = tag << 6
module tb_D_cache;

    logic clk = 0;
    always #5 clk = ~clk; // 100 MHz

    // -- BRAM Port A: preload / verification reads -- //
    logic [7:0]  wea;
    logic [31:0] addra;
    logic [63:0] dina;
    logic [63:0] douta;

    // -- BRAM Port B: driven by D_cache -- //
    logic [7:0]  web;
    logic [31:0] addrb;
    logic [63:0] dinb;
    logic [63:0] doutb;

    Ram ram_inst (
        .clka(clk), .wea(wea), .addra(addra), .dina(dina), .douta(douta),
        .clkb(clk), .web(web), .addrb(addrb), .dinb(dinb), .doutb(doutb)
    );

    // -- D-cache -- //
    logic req_valid;
    logic [31:0] addr;
    logic wen;
    logic [31:0] wdata;
    logic [31:0] data;
    logic dmReady;

    D_cache dut (
        .clk(clk),
        .req_valid(req_valid),
        .addr(addr),
        .wen(wen),
        .wdata(wdata),
        .data(data),
        .dmReady(dmReady),
        .doutb(doutb),
        .addrb(addrb),
        .web(web),
        .dinb(dinb)
    );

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

    function automatic [31:0] val(input int t, input int w);
        val = (t << 8) | w;
    endfunction

    // -- Port A helpers (negedge-driven) -- //
    task automatic bram_write(input [31:0] a, input [63:0] d);
        @(negedge clk);
        addra = a; dina = d; wea = 8'hFF;
        @(negedge clk);
        wea = 8'h00;
    endtask

    task automatic bram_read(input [31:0] a, output [63:0] d);
        @(negedge clk);
        addra = a;
        @(posedge clk); // address captured
        @(posedge clk); // douta valid (1-cycle read latency)
        #1;
        d = douta;
    endtask

    task automatic preload_block(input int t);
        bram_write(t*64,   {val(t,1), val(t,0)});
        bram_write(t*64+8, {val(t,3), val(t,2)});
    endtask

    // -- D-cache access helper (negedge-driven). Leaves req_valid HIGH
    // on return so dmReady can be checked correctly; caller must lower
    // req_valid explicitly afterward (see end_access). -- //
    task automatic do_access(input [31:0] a);
        @(negedge clk);
        addr = a;
        req_valid = 1'b1;
        wen = 1'b0;
        repeat (7) @(posedge clk); // generous margin for the full FSM round trip
        #1;
    endtask

    task automatic end_access();
        @(negedge clk);
        req_valid = 1'b0;
    endtask

    task automatic do_write_access(input [31:0] a, input [31:0] d);
        @(negedge clk);
        addr = a;
        req_valid = 1'b1;
        wen = 1'b1;
        wdata = d;
        @(posedge clk);
        @(negedge clk);
        wen = 1'b0;
        req_valid = 1'b0;
    endtask

    integer i;
    logic [63:0] rd;

    initial begin
        for (i = 0; i < 16; i++) begin
            dut.cache0[i] = 40'h0;
            dut.cache1[i] = 40'h0;
        end

        wea = 8'h00; addra = 32'h0; dina = 64'h0;
        req_valid = 1'b0; addr = 32'h0; wen = 1'b0; wdata = 32'h0;

        preload_block(1);
        preload_block(2);
        preload_block(3);

        // re-zero after preload, in case any background activity leaked
        // (D_cache has no reset port in this version; guards against it)
        @(negedge clk);
        for (i = 0; i < 16; i++) begin
            dut.cache0[i] = 40'h0;
            dut.cache1[i] = 40'h0;
        end

        // ================= S1: cold miss, fills way0 (skip path) ================= //
        do_access(32'd64); // tag=1
        check(dmReady == 1'b1, "S1: tag=1 hits after cold miss fill");
        check(data == val(1,0), "S1: data == val(1,0)");
        check(dut.cache0[0][39] == 1'b1 && dut.cache0[0][37:32] == 6'd1,
              "S1: way0[0] valid, tag=1");
        check(dut.cache1[0][39] == 1'b0, "S1: way1[0] still invalid (no eviction)");
        end_access();

        // ================= S2: second miss, fills way1 (skip path) ================= //
        do_access(32'd128); // tag=2
        check(dmReady == 1'b1, "S2: tag=2 hits after cold miss fill");
        check(data == val(2,0), "S2: data == val(2,0)");
        check(dut.cache1[0][39] == 1'b1 && dut.cache1[0][37:32] == 6'd2,
              "S2: way1[0] valid, tag=2");
        end_access();

        // sanity: re-check S1 is still correct after S2's fill
        do_access(32'd64);
        check(data == val(1,0), "S2b: tag=1 (way0) still correct after way1 fill");
        end_access();

        // ================= S3: real eviction (both ways now valid) ================= //
        do_access(32'd192); // tag=3
        check(dmReady == 1'b1, "S3: tag=3 hits after real eviction");
        check(data == val(3,0), "S3: data == val(3,0)");
        end_access();

        // ================= S4: write-back sanity readback ================= //
        bram_read(32'd64, rd);
        $display("[INFO] BRAM@tag1(0x40): %h", rd);
        bram_read(32'd128, rd);
        $display("[INFO] BRAM@tag2(0x80): %h", rd);

        // ================= S5: CPU write path (wen=1) on a hit ================= //
        do_write_access(32'd192, 32'hCAFEBABE); // tag=3, currently cached
        do_access(32'd192);
        check(data == 32'hCAFEBABE, "S5: CPU write via wen updates cached data");
        end_access();

        // ================= S6: req_valid=0 must not disturb cache state ================= //
        @(negedge clk);
        req_valid = 1'b0;
        addr = 32'd999999; // deliberately garbage/out-of-pattern address
        repeat (5) @(posedge clk);
        do_access(32'd192);
        check(dmReady == 1'b1 && data == 32'hCAFEBABE,
              "S6: req_valid=0 with garbage addr did not corrupt cache");
        end_access();

        // ================= S7: repeated hits keep data stable ================= //
        do_access(32'd128); // tag=2, unrelated to S5's write
        check(data == val(2,0), "S7: tag=2 unaffected by tag=3's CPU write");
        end_access();

        // ================= S8: cold restart, exhaustive whole-table check ================= //
        // Fresh cold start (independent of S1-S7's cache state). >=3 reads
        // across 4 distinct groups (fills the entire 16-entry table via
        // way0), >=3 CPU writes on hits, then an exhaustive check of every
        // entry in both cache0[0:15] and cache1[0:15].
        //
        // Address layout for this section: addr(tag,group,w) = tag*64 +
        // group*16 + w*4 (group = index[3:2], w = index[1:0]).
        for (i = 0; i < 16; i++) begin
            dut.cache0[i] = 40'h0;
            dut.cache1[i] = 40'h0;
        end

        s8_preload_block(1, 0);
        s8_preload_block(2, 1);
        s8_preload_block(3, 2);
        s8_preload_block(4, 3);

        @(negedge clk);
        for (i = 0; i < 16; i++) begin
            dut.cache0[i] = 40'h0;
            dut.cache1[i] = 40'h0;
        end

        // -- 4 reads (cold misses, one per group) -- //
        do_access(s8_addr(1,0,0));
        check(dmReady == 1'b1 && data == s8_val(1,0,0), "S8-R1: (tag=1,group=0) hit, correct data");
        end_access();

        do_access(s8_addr(2,1,0));
        check(dmReady == 1'b1 && data == s8_val(2,1,0), "S8-R2: (tag=2,group=1) hit, correct data");
        end_access();

        do_access(s8_addr(3,2,0));
        check(dmReady == 1'b1 && data == s8_val(3,2,0), "S8-R3: (tag=3,group=2) hit, correct data");
        end_access();

        do_access(s8_addr(4,3,0));
        check(dmReady == 1'b1 && data == s8_val(4,3,0), "S8-R4: (tag=4,group=3) hit, correct data");
        end_access();

        // -- 3 CPU writes (wen updates on hits) -- //
        do_write_access(s8_addr(1,0,1), S8_WA);
        end_access();
        do_write_access(s8_addr(2,1,2), S8_WB);
        end_access();
        do_write_access(s8_addr(3,2,0), S8_WC);
        end_access();

        do_access(s8_addr(1,0,1));
        check(data == S8_WA, "S8-W1 readback: (tag=1,group=0,w=1) == WA");
        end_access();

        do_access(s8_addr(2,1,2));
        check(data == S8_WB, "S8-W2 readback: (tag=2,group=1,w=2) == WB");
        end_access();

        do_access(s8_addr(3,2,0));
        check(data == S8_WC, "S8-W3 readback: (tag=3,group=2,w=0) == WC");
        end_access();

        // -- exhaustive whole-table check -- //
        $display("---- S8 cache0 dump ----");
        for (i = 0; i < 16; i++)
            $display("cache0[%0d] = %h", i, dut.cache0[i]);
        $display("---- S8 cache1 dump ----");
        for (i = 0; i < 16; i++)
            $display("cache1[%0d] = %h", i, dut.cache1[i]);

        check(dut.cache0[0]  == {2'b11, 6'd1, s8_val(1,0,0)}, "S8-table: cache0[0]  (tag1,g0,w0)");
        check(dut.cache0[1]  == {2'b11, 6'd1, S8_WA},           "S8-table: cache0[1]  (tag1,g0,w1) overwritten");
        check(dut.cache0[2]  == {2'b11, 6'd1, s8_val(1,0,2)}, "S8-table: cache0[2]  (tag1,g0,w2)");
        check(dut.cache0[3]  == {2'b11, 6'd1, s8_val(1,0,3)}, "S8-table: cache0[3]  (tag1,g0,w3)");

        check(dut.cache0[4]  == {2'b11, 6'd2, s8_val(2,1,0)}, "S8-table: cache0[4]  (tag2,g1,w0)");
        check(dut.cache0[5]  == {2'b11, 6'd2, s8_val(2,1,1)}, "S8-table: cache0[5]  (tag2,g1,w1)");
        check(dut.cache0[6]  == {2'b11, 6'd2, S8_WB},           "S8-table: cache0[6]  (tag2,g1,w2) overwritten");
        check(dut.cache0[7]  == {2'b11, 6'd2, s8_val(2,1,3)}, "S8-table: cache0[7]  (tag2,g1,w3)");

        check(dut.cache0[8]  == {2'b11, 6'd3, S8_WC},           "S8-table: cache0[8]  (tag3,g2,w0) overwritten");
        check(dut.cache0[9]  == {2'b11, 6'd3, s8_val(3,2,1)}, "S8-table: cache0[9]  (tag3,g2,w1)");
        check(dut.cache0[10] == {2'b11, 6'd3, s8_val(3,2,2)}, "S8-table: cache0[10] (tag3,g2,w2)");
        check(dut.cache0[11] == {2'b11, 6'd3, s8_val(3,2,3)}, "S8-table: cache0[11] (tag3,g2,w3)");

        check(dut.cache0[12] == {2'b11, 6'd4, s8_val(4,3,0)}, "S8-table: cache0[12] (tag4,g3,w0)");
        check(dut.cache0[13] == {2'b11, 6'd4, s8_val(4,3,1)}, "S8-table: cache0[13] (tag4,g3,w1)");
        check(dut.cache0[14] == {2'b11, 6'd4, s8_val(4,3,2)}, "S8-table: cache0[14] (tag4,g3,w2)");
        check(dut.cache0[15] == {2'b11, 6'd4, s8_val(4,3,3)}, "S8-table: cache0[15] (tag4,g3,w3)");

        for (i = 0; i < 16; i++) begin
            check(dut.cache1[i] == 40'h0, $sformatf("S8-table: cache1[%0d] untouched (all-zero)", i));
        end

        $display("--------------------------------------------");
        $display("PASS=%0d FAIL=%0d", pass_count, fail_count);

        $finish;
    end

    // -- S8-specific helpers (namespaced to avoid clashing with the
    // simpler S1-S7 val()/preload_block() which use a different
    // address/value scheme) -- //
    localparam [31:0] S8_WA = 32'hAAAA0001;
    localparam [31:0] S8_WB = 32'hBBBB0002;
    localparam [31:0] S8_WC = 32'hCCCC0003;

    function automatic [31:0] s8_val(input int t, input int g, input int w);
        s8_val = (t << 12) | (g << 8) | w;
    endfunction

    function automatic [31:0] s8_addr(input int t, input int g, input int w);
        s8_addr = (t * 64) + (g * 16) + (w * 4);
    endfunction

    task automatic s8_preload_block(input int t, input int g);
        int base;
        base = (t * 64) + (g * 16);
        bram_write(base,   {s8_val(t,g,1), s8_val(t,g,0)});
        bram_write(base+8, {s8_val(t,g,3), s8_val(t,g,2)});
    endtask

endmodule