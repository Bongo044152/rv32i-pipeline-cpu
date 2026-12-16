`timescale 1ns / 1ps

// tb_dcache_s1: isolated S1 -- cold miss on tag=1 (index=0), fills way0
// via the skip path (!vaild, both ways empty), then verifies hit + data.
//
// KEY CHANGE vs the previous version: ALL testbench-driven inputs
// (req_valid, addr, wea, addra, dina) are now changed on NEGEDGE, not
// immediately after posedge. Driving inputs at posedge with zero delay
// creates a race between the testbench process and the DUT/BRAM
// always_ff processes that wake on the same edge -- the simulator is
// free to run them in any order, so the DUT may or may not see the new
// input value on that very edge. That race is what produced the
// inconsistent "state 0->3 vs 0->0" observations across simulators.
// Negedge-driven inputs give a half-cycle of margin and remove the race.
//
// Address layout: {reserve(20), tag(6), index(4), offset(2)}
// tag=1, index=0, offset=0 -> addr = 1 << 6 = 64
module tb_dcache_s1;

    logic clk = 0;
    always #5 clk = ~clk; // 100 MHz

    // -- BRAM Port A: preload -- //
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
    logic [3:0] status;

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
    
    assign status = dut.status;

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

    // drive on negedge, hold through the following posedge
    task automatic bram_write(input [31:0] a, input [63:0] d);
        @(negedge clk);
        addra = a; dina = d; wea = 8'hFF;
        @(negedge clk);
        wea = 8'h00;
    endtask

    integer i;

    initial begin
        // deterministic cold start (D_cache has no reset on cache0/cache1)
        for (i = 0; i < 16; i++) begin
            dut.cache0[i] = 40'h0;
            dut.cache1[i] = 40'h0;
        end

        wea = 8'h00; addra = 32'h0; dina = 64'h0;
        req_valid = 1'b0; addr = 32'h0; wen = 1'b0; wdata = 32'h0;

        // preload tag=1's block: beat0 @ byte 64, beat1 @ byte 72
        bram_write(32'd64, {val(1,1), val(1,0)});
        bram_write(32'd72, {val(1,3), val(1,2)});

        // re-zero in case anything leaked during preload
        @(negedge clk);
        for (i = 0; i < 16; i++) begin
            dut.cache0[i] = 40'h0;
            dut.cache1[i] = 40'h0;
        end

        // ================= S1: cold miss, tag=1, fills way0 ================= //
        @(negedge clk);
        addr = 32'd64;
        req_valid = 1'b1;
        // inputs are now stable for half a cycle before the next posedge,
        // and stay stable through the whole miss sequence
        repeat (7) @(posedge clk);
        @(negedge clk);
        req_valid = 1'b0;
        #1; // let the combinational dmReady settle

        check(dmReady == 1'b0, "S1: dmReady deasserted after req_valid dropped");
        @(negedge clk);
        req_valid = 1'b1;
        @(posedge clk);
        #1;
        check(dmReady == 1'b1, "S1: tag=1 hits after cold miss fill");
        check(data == val(1,0), "S1: data == val(1,0)");

        $display("--------------------------------------------");
        $display("PASS=%0d FAIL=%0d", pass_count, fail_count);

        $finish;
    end

endmodule
