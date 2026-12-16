`timescale 1ns / 1ps

// Interleaves three D-cache-missing loads with taken branches.
// The addresses 0x400, 0x500 and 0x600 are all in RAM, have the same
// D-cache index (addr[5:2] == 0), and have different tags.
module Lw_branch_interleave_real_ram_tb;

    localparam logic [31:0] NOP      = 32'h0000_0013;
    localparam logic [15:0] LED_PASS = 16'h03c3;
    localparam logic [15:0] LED_FAIL = 16'h07ff;
    localparam integer      PROGRAM_SIZE = 32;

    logic        clk = 1'b0;
    logic [15:0] leds;
    logic [31:0] program_words [0:PROGRAM_SIZE-1];
    integer      cycles = 0;
    integer      errors = 0;
    integer      i;

    // Waveform markers. test_window_active is the main viewing window:
    // it rises when the CPU is released and falls when the third test
    // branch resolves (the wrong-path instruction 11 is then discarded).
    logic        cpu_started;
    logic        test_window_active;

    // Pipeline/branch signals promoted to the testbench top level so they
    // are easy to add to the waveform without opening nested scopes.
    logic [31:0] wave_pc_f;
    logic [31:0] wave_instr_f;
    logic        wave_branch_e;
    logic        wave_taken_e;
    logic [1:0]  branch_predict_state;
    logic        branch_predict_taken;
    logic        hazard_mispredict;
    logic        hazard_dcache_miss;

    // D-cache state and set-0 contents. All three test addresses map here.
    logic [2:0]  dcache_state;
    logic [3:0]  dcache_current_index;
    logic [5:0]  dcache_current_tag;
    logic        dcache_hit;
    logic        dcache_selected_way;
    logic [39:0] dcache_way0_entry;
    logic [39:0] dcache_way1_entry;
    logic        dcache_way0_valid;
    logic        dcache_way1_valid;
    logic        dcache_way0_rlu;
    logic        dcache_way1_rlu;
    logic [5:0]  dcache_way0_tag;
    logic [5:0]  dcache_way1_tag;
    logic [31:0] dcache_way0_data;
    logic [31:0] dcache_way1_data;

    Cpu #(
        .USE_SIM_RAM(1'b0)
    ) dut (
        .clk(clk),
        .leds(leds)
    );

    assign wave_pc_f             = dut.pcF;
    assign wave_instr_f          = dut.instrF;
    assign wave_branch_e         = dut.branchE;
    assign wave_taken_e          = dut.takenE;
    assign branch_predict_state  = dut.branch_pred.fsm.state;
    assign branch_predict_taken  = dut.branch_pred.fsm.predict_taken;
    assign hazard_mispredict     = dut.hazard_unit.mispredict;
    assign hazard_dcache_miss    = dut.hazard_unit.dcacheStall;
    assign dcache_state          = dut.data_mem.dcache.state;
    assign dcache_current_index  = dut.data_mem.dcache.addr_index;
    assign dcache_current_tag    = dut.data_mem.dcache.addr_tag;
    assign dcache_hit            = dut.data_mem.dcache.hit;
    assign dcache_selected_way   = dut.data_mem.dcache.way;
    assign dcache_way0_entry     = dut.data_mem.dcache.cache0[0];
    assign dcache_way1_entry     = dut.data_mem.dcache.cache1[0];
    assign dcache_way0_valid     = dcache_way0_entry[39];
    assign dcache_way1_valid     = dcache_way1_entry[39];
    assign dcache_way0_rlu       = dcache_way0_entry[38];
    assign dcache_way1_rlu       = dcache_way1_entry[38];
    assign dcache_way0_tag       = dcache_way0_entry[37:32];
    assign dcache_way1_tag       = dcache_way1_entry[37:32];
    assign dcache_way0_data      = dcache_way0_entry[31:0];
    assign dcache_way1_data      = dcache_way1_entry[31:0];

    always #5 clk = ~clk; // 100 MHz

    function automatic logic [31:0] enc_i (
        input integer     imm,
        input logic [4:0] rs1,
        input logic [2:0] funct3,
        input logic [4:0] rd,
        input logic [6:0] opcode
    );
        enc_i = {imm[11:0], rs1, funct3, rd, opcode};
    endfunction

    function automatic logic [31:0] enc_s (
        input integer     imm,
        input logic [4:0] rs2,
        input logic [4:0] rs1,
        input logic [2:0] funct3
    );
        enc_s = {imm[11:5], rs2, rs1, funct3, imm[4:0], 7'h23};
    endfunction

    function automatic logic [31:0] enc_b (
        input integer     imm,
        input logic [4:0] rs2,
        input logic [4:0] rs1,
        input logic [2:0] funct3
    );
        enc_b = {
            imm[12], imm[10:5], rs2, rs1, funct3,
            imm[4:1], imm[11], 7'h63
        };
    endfunction

    function automatic logic [31:0] enc_jal (
        input integer     imm,
        input logic [4:0] rd
    );
        enc_jal = {
            imm[20], imm[10:1], imm[11], imm[19:12], rd, 7'h6f
        };
    endfunction

    task write_bram64 (
        input logic [31:0] byte_addr,
        input logic [31:0] word_low,
        input logic [31:0] word_high
    );
        begin
            @(negedge clk);
            force dut.gen_fpga_ram.ram_inst.addrb = byte_addr;
            force dut.gen_fpga_ram.ram_inst.dinb  = {word_high, word_low};
            force dut.gen_fpga_ram.ram_inst.web   = 8'hff;
            @(posedge clk);
            #1;
        end
    endtask

    task automatic check_reg (
        input integer      reg_index,
        input logic [31:0] expected,
        input string       test_name
    );
        logic [31:0] actual;
        begin
            actual = dut.reg_file.registers[reg_index];
            if (actual !== expected) begin
                $error("[FAIL] %s: x%0d=%h, expected=%h",
                       test_name, reg_index, actual, expected);
                errors = errors + 1;
            end else begin
                $display("[PASS] %s: x%0d=%h",
                         test_name, reg_index, actual);
            end
        end
    endtask

    task automatic check_dcache_set0;
        begin
            $display("[INFO] D-cache set 0: way0={V=%b RLU=%b tag=%h data=%h}, way1={V=%b RLU=%b tag=%h data=%h}",
                     dcache_way0_valid, dcache_way0_rlu,
                     dcache_way0_tag, dcache_way0_data,
                     dcache_way1_valid, dcache_way1_rlu,
                     dcache_way1_tag, dcache_way1_data);

            // Expected replacement sequence:
            //   0x400 fills way0, 0x500 fills way1, 0x600 evicts way0.
            if ((dcache_way0_valid !== 1'b1) ||
                (dcache_way0_rlu   !== 1'b1) ||
                (dcache_way0_tag   !== 6'h18) ||
                (dcache_way0_data  !== 32'd33)) begin
                $error("[FAIL] D-cache set0 way0 should contain address 0x600");
                errors = errors + 1;
            end else begin
                $display("[PASS] D-cache set0 way0: tag=18, RLU=1, data=33");
            end

            if ((dcache_way1_valid !== 1'b1) ||
                (dcache_way1_rlu   !== 1'b0) ||
                (dcache_way1_tag   !== 6'h14) ||
                (dcache_way1_data  !== 32'd22)) begin
                $error("[FAIL] D-cache set0 way1 should contain address 0x500");
                errors = errors + 1;
            end else begin
                $display("[PASS] D-cache set0 way1: tag=14, RLU=0, data=22");
            end
        end
    endtask

    initial begin
        cpu_started       = 1'b0;
        test_window_active = 1'b0;
        cycles = 0;
        errors = 0;

        #1;
        force dut.stall_f = 1'b1;
        force dut.stall_d = 1'b1;
        force dut.stall_e = 1'b1;
        force dut.stall_m = 1'b1;

        for (i = 0; i < PROGRAM_SIZE; i = i + 1)
            program_words[i] = NOP;

        // lw 0x400 (miss), then an immediately dependent taken branch.
        program_words[0]  = enc_i(16'h400, 5'd0,  3'b000, 5'd5,  7'h13); // addi x5,x0,0x400
        program_words[1]  = enc_i(0,       5'd5,  3'b010, 5'd10, 7'h03); // lw x10,0(x5)
        program_words[2]  = enc_b(8, 5'd10, 5'd10, 3'b000);             // beq x10,x10,+8
        program_words[3]  = enc_i(1, 5'd0, 3'b000, 5'd20, 7'h13);       // must be flushed

        // lw 0x500 (same index, new tag), then another taken branch.
        program_words[4]  = enc_i(16'h500, 5'd0,  3'b000, 5'd5,  7'h13); // addi x5,x0,0x500
        program_words[5]  = enc_i(0,       5'd5,  3'b010, 5'd11, 7'h03); // lw x11,0(x5)
        program_words[6]  = enc_b(8, 5'd11, 5'd11, 3'b000);              // beq x11,x11,+8
        program_words[7]  = enc_i(2, 5'd0, 3'b000, 5'd20, 7'h13);        // must be flushed

        // lw 0x600 forces a third tag into the same two-way set.
        program_words[8]  = enc_i(16'h600, 5'd0,  3'b000, 5'd5,  7'h13); // addi x5,x0,0x600
        program_words[9]  = enc_i(0,       5'd5,  3'b010, 5'd12, 7'h03); // lw x12,0(x5)
        program_words[10] = enc_b(8, 5'd12, 5'd12, 3'b000);              // beq x12,x12,+8
        program_words[11] = enc_i(3, 5'd0, 3'b000, 5'd20, 7'h13);        // must be flushed

        // Verify the three load results and that all wrong-path writes
        // were flushed. Any mismatch jumps to the failure LED path.
        program_words[12] = enc_i(11, 5'd0, 3'b000, 5'd13, 7'h13);
        program_words[13] = enc_b(8, 5'd13, 5'd10, 3'b000);
        program_words[14] = enc_jal((28-14)*4, 5'd0);
        program_words[15] = enc_i(22, 5'd0, 3'b000, 5'd13, 7'h13);
        program_words[16] = enc_b(8, 5'd13, 5'd11, 3'b000);
        program_words[17] = enc_jal((28-17)*4, 5'd0);
        program_words[18] = enc_i(33, 5'd0, 3'b000, 5'd13, 7'h13);
        program_words[19] = enc_b(8, 5'd13, 5'd12, 3'b000);
        program_words[20] = enc_jal((28-20)*4, 5'd0);
        program_words[21] = enc_b(8, 5'd0, 5'd20, 3'b000);              // x20 must still be zero
        program_words[22] = enc_jal((28-22)*4, 5'd0);

        program_words[23] = enc_i(16'h100, 5'd0, 3'b000, 5'd14, 7'h13);// success
        program_words[24] = enc_i(16'h3c3, 5'd0, 3'b000, 5'd15, 7'h13);
        program_words[25] = enc_s(0, 5'd15, 5'd14, 3'b010);
        program_words[26] = enc_jal(0, 5'd0);

        program_words[28] = enc_i(16'h100, 5'd0, 3'b000, 5'd14, 7'h13);// failure
        program_words[29] = enc_i(16'h7ff, 5'd0, 3'b000, 5'd15, 7'h13);
        program_words[30] = enc_s(0, 5'd15, 5'd14, 3'b010);
        program_words[31] = enc_jal(0, 5'd0);

        $display("[INFO] Loading three same-index RAM values...");
        write_bram64(32'h400, 32'd11, 32'h1111_1111);
        write_bram64(32'h500, 32'd22, 32'h2222_2222);
        write_bram64(32'h600, 32'd33, 32'h3333_3333);

        $display("[INFO] Loading lw/branch interleave program...");
        for (i = 0; i < PROGRAM_SIZE/2; i = i + 1)
            write_bram64(32'h800 + i*8,
                         program_words[i*2], program_words[i*2+1]);

        @(negedge clk);
        force dut.gen_fpga_ram.ram_inst.web = 8'h00;
        #1;
        release dut.gen_fpga_ram.ram_inst.addrb;
        release dut.gen_fpga_ram.ram_inst.dinb;
        release dut.gen_fpga_ram.ram_inst.web;

        for (i = 0; i < 32; i = i + 1)
            dut.instr_mem.icache.cache_table[i] = 38'd0;
        dut.instr_mem.icache.state = 2'd0;
        dut.data_mem.mmio_handler.leds_reg = 16'd0;

        release dut.stall_f;
        release dut.stall_d;
        release dut.stall_e;
        release dut.stall_m;
        cpu_started        = 1'b1;
        test_window_active = 1'b1;
        $display("[INFO] CPU released; lw/branch interleave test started.");

        // The waveform window ends when the third branch (instruction 10,
        // PC=0x828) has resolved. Instruction 11 is its wrong-path slot.
        wait (test_window_active === 1'b0);
        #1;
        check_dcache_set0();

        // The remaining instructions only perform result checks and report
        // PASS/FAIL through MMIO; they are outside the requested waveform.
        wait ((leds === LED_PASS) || (leds === LED_FAIL));
        repeat (4) @(posedge clk);

        if (leds === LED_FAIL)
            $fatal(1, "[FAIL] CPU program detected an incorrect result");

        check_reg(10, 32'd11, "lw 0x400 after cache miss");
        check_reg(11, 32'd22, "lw 0x500 after cache miss");
        check_reg(12, 32'd33, "lw 0x600 after cache miss");
        check_reg(20, 32'd0,  "taken-branch wrong paths flushed");

        if (errors == 0)
            $display("\n[PASS] lw/branch interleave test passed\n");
        else
            $fatal(1, "\n[FAIL] lw/branch interleave test: %0d error(s)\n", errors);
        $finish;
    end

    always @(posedge clk) begin
        cycles <= cycles + 1;

        if (test_window_active && dut.branchE &&
            (dut.pc_plus4E == 32'h0000_082c) && !dut.stall_e)
            test_window_active <= 1'b0;

        if (cycles >= 5000)
            $fatal(1, "[TIMEOUT] lw/branch interleave test did not finish");
    end

endmodule
