`timescale 1ns / 1ps

// Bubble-sort integration test using the real Ram.xci simulation model.
//
// Memory layout used by this test:
//   0x400-0x44f : 20 signed 32-bit array elements
//   0x7f4-0x7fb : stack frame (array base and element count)
//   0x800-...   : test program
//
// LED result:
//   16'h05a5 : sorting and in-program verification passed
//   16'h07ff : array was not sorted in ascending signed order
module Bubble_sort_real_ram_tb;

    localparam logic [31:0] NOP          = 32'h0000_0013;
    localparam logic [15:0] LED_PASS     = 16'h05a5;
    localparam logic [15:0] LED_FAIL     = 16'h07ff;
    localparam integer      PROGRAM_SIZE = 48;

    logic        clk = 1'b0;
    logic [15:0] leds;
    logic [31:0] program_words [0:PROGRAM_SIZE-1];
    logic [31:0] input_data [0:19];
    integer      cycles = 0;
    integer      i;

    Cpu #(
        .USE_SIM_RAM(1'b0)
    ) dut (
        .clk(clk),
        .leds(leds)
    );

    always #5 clk = ~clk; // 100 MHz

    function automatic logic [31:0] enc_r (
        input logic [6:0] funct7,
        input logic [4:0] rs2,
        input logic [4:0] rs1,
        input logic [2:0] funct3,
        input logic [4:0] rd
    );
        enc_r = {funct7, rs2, rs1, funct3, rd, 7'h33};
    endfunction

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

    // Program or initialize one complete 64-bit word through the real
    // Block Memory Generator's Port B.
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

    initial begin
        // Hold every pipeline stage while Port B is the testbench loader.
        #1;
        force dut.stall_f = 1'b1;
        force dut.stall_d = 1'b1;
        force dut.stall_e = 1'b1;
        force dut.stall_m = 1'b1;

        // Unsorted signed input containing duplicates, zero and negatives.
        input_data[0]  =  32'd37;
        input_data[1]  = -32'sd4;
        input_data[2]  =  32'd99;
        input_data[3]  =  32'd0;
        input_data[4]  =  32'd12;
        input_data[5]  = -32'sd50;
        input_data[6]  =  32'd7;
        input_data[7]  =  32'd7;
        input_data[8]  =  32'd1024;
        input_data[9]  = -32'sd1;
        input_data[10] =  32'd256;
        input_data[11] =  32'd3;
        input_data[12] = -32'sd20;
        input_data[13] =  32'd88;
        input_data[14] =  32'd42;
        input_data[15] =  32'd5;
        input_data[16] = -32'sd100;
        input_data[17] =  32'd64;
        input_data[18] =  32'd11;
        input_data[19] =  32'd1;

        // Register use:
        //   x2  sp       x5  array base     x6  remaining passes
        //   x7  index    x8  inner limit    x9  current address
        //   x10 left     x11 right          x12 comparison result
        //   x14 MMIO address                x15 LED value
        for (i = 0; i < PROGRAM_SIZE; i = i + 1)
            program_words[i] = NOP;

        program_words[0]  = enc_i(16'h7fc, 5'd0, 3'b000, 5'd2,  7'h13); // addi sp,x0,0x7fc
        program_words[1]  = enc_i(-8,       5'd2, 3'b000, 5'd2,  7'h13); // addi sp,sp,-8
        program_words[2]  = enc_i(16'h400, 5'd0, 3'b000, 5'd5,  7'h13); // addi x5,x0,0x400
        program_words[3]  = enc_s(0, 5'd5, 5'd2, 3'b010);                // sw x5,0(sp)
        program_words[4]  = enc_i(20, 5'd0, 3'b000, 5'd6, 7'h13);       // addi x6,x0,20
        program_words[5]  = enc_s(4, 5'd6, 5'd2, 3'b010);                // sw x6,4(sp)
        program_words[6]  = enc_i(-1, 5'd6, 3'b000, 5'd6, 7'h13);       // addi x6,x6,-1

        // outer_loop (index 7): execute 19 bubble-sort passes.
        program_words[7]  = enc_b((24-7)*4, 5'd0, 5'd6, 3'b000);        // beq x6,x0,sort_done
        program_words[8]  = enc_i(0, 5'd2, 3'b010, 5'd9, 7'h03);        // lw x9,0(sp)
        program_words[9]  = enc_i(0, 5'd0, 3'b000, 5'd7, 7'h13);        // addi x7,x0,0
        program_words[10] = enc_i(4, 5'd2, 3'b010, 5'd8, 7'h03);        // lw x8,4(sp)
        program_words[11] = enc_i(-1, 5'd8, 3'b000, 5'd8, 7'h13);       // addi x8,x8,-1

        // inner_loop (index 12): compare adjacent signed elements.
        program_words[12] = enc_b((22-12)*4, 5'd8, 5'd7, 3'b000);       // beq x7,x8,next_pass
        program_words[13] = enc_i(0, 5'd9, 3'b010, 5'd10, 7'h03);       // lw x10,0(x9)
        program_words[14] = enc_i(4, 5'd9, 3'b010, 5'd11, 7'h03);       // lw x11,4(x9)
        program_words[15] = enc_r(7'h00, 5'd10, 5'd11, 3'b010, 5'd12);  // slt x12,x11,x10
        program_words[16] = enc_b((19-16)*4, 5'd0, 5'd12, 3'b000);      // beq x12,x0,no_swap
        program_words[17] = enc_s(0, 5'd11, 5'd9, 3'b010);              // sw x11,0(x9)
        program_words[18] = enc_s(4, 5'd10, 5'd9, 3'b010);              // sw x10,4(x9)
        program_words[19] = enc_i(4, 5'd9, 3'b000, 5'd9, 7'h13);        // no_swap: addi x9,x9,4
        program_words[20] = enc_i(1, 5'd7, 3'b000, 5'd7, 7'h13);        // addi x7,x7,1
        program_words[21] = enc_jal((12-21)*4, 5'd0);                    // jal x0,inner_loop
        program_words[22] = enc_i(-1, 5'd6, 3'b000, 5'd6, 7'h13);       // next_pass: addi x6,x6,-1
        program_words[23] = enc_jal((7-23)*4, 5'd0);                     // jal x0,outer_loop

        // Verify the sorted array in software before reporting PASS.
        program_words[24] = enc_i(0, 5'd2, 3'b010, 5'd5, 7'h03);        // sort_done: lw x5,0(sp)
        program_words[25] = enc_i(8, 5'd2, 3'b000, 5'd2, 7'h13);        // addi sp,sp,8
        program_words[26] = enc_i(0, 5'd0, 3'b000, 5'd7, 7'h13);        // addi x7,x0,0
        program_words[27] = enc_i(19, 5'd0, 3'b000, 5'd8, 7'h13);       // addi x8,x0,19
        program_words[28] = enc_r(7'h00, 5'd0, 5'd5, 3'b000, 5'd9);     // add x9,x5,x0
        program_words[29] = enc_b((38-29)*4, 5'd8, 5'd7, 3'b000);       // verify: beq x7,x8,success
        program_words[30] = enc_i(0, 5'd9, 3'b010, 5'd10, 7'h03);       // lw x10,0(x9)
        program_words[31] = enc_i(4, 5'd9, 3'b010, 5'd11, 7'h03);       // lw x11,4(x9)
        program_words[32] = enc_r(7'h00, 5'd10, 5'd11, 3'b010, 5'd12);  // slt x12,x11,x10
        program_words[33] = enc_b((35-33)*4, 5'd0, 5'd12, 3'b000);      // beq x12,x0,verify_next
        program_words[34] = enc_jal((42-34)*4, 5'd0);                    // jal x0,fail
        program_words[35] = enc_i(4, 5'd9, 3'b000, 5'd9, 7'h13);        // verify_next: addi x9,x9,4
        program_words[36] = enc_i(1, 5'd7, 3'b000, 5'd7, 7'h13);        // addi x7,x7,1
        program_words[37] = enc_jal((29-37)*4, 5'd0);                    // jal x0,verify

        program_words[38] = enc_i(16'h100, 5'd0, 3'b000, 5'd14, 7'h13);// success: LED address
        program_words[39] = enc_i(16'h5a5, 5'd0, 3'b000, 5'd15, 7'h13);// PASS pattern
        program_words[40] = enc_s(0, 5'd15, 5'd14, 3'b010);             // sw x15,0(x14)
        program_words[41] = enc_jal(0, 5'd0);                            // success_halt

        program_words[42] = enc_i(16'h100, 5'd0, 3'b000, 5'd14, 7'h13);// fail: LED address
        program_words[43] = enc_i(16'h7ff, 5'd0, 3'b000, 5'd15, 7'h13);// FAIL pattern
        program_words[44] = enc_s(0, 5'd15, 5'd14, 3'b010);             // sw x15,0(x14)
        program_words[45] = enc_jal(0, 5'd0);                            // fail_halt

        $display("[INFO] Loading 20 array elements into real Ram IP...");
        for (i = 0; i < 10; i = i + 1)
            write_bram64(32'h400 + i*8, input_data[i*2], input_data[i*2+1]);

        $display("[INFO] Loading bubble-sort program into real Ram IP...");
        for (i = 0; i < PROGRAM_SIZE/2; i = i + 1)
            write_bram64(32'h800 + i*8,
                         program_words[i*2], program_words[i*2+1]);

        // Return Port B to Data_memory before starting the CPU.
        @(negedge clk);
        force dut.gen_fpga_ram.ram_inst.web = 8'h00;
        #1;
        release dut.gen_fpga_ram.ram_inst.addrb;
        release dut.gen_fpga_ram.ram_inst.dinb;
        release dut.gen_fpga_ram.ram_inst.web;

        // The caches have no reset ports. Invalidate any instruction data
        // observed while Port B was loading memory, then release the CPU.
        for (i = 0; i < 32; i = i + 1)
            dut.instr_mem.icache.cache_table[i] = 38'd0;
        dut.instr_mem.icache.state = 2'd0;
        dut.data_mem.mmio_handler.leds_reg = 16'd0;

        release dut.stall_f;
        release dut.stall_d;
        release dut.stall_e;
        release dut.stall_m;
        $display("[INFO] CPU released; bubble sort started.");
    end

    initial begin
        wait ((leds === LED_PASS) || (leds === LED_FAIL));

        if (leds === LED_PASS) begin
            if (dut.reg_file.registers[2] !== 32'h0000_07fc)
                $fatal(1, "[FAIL] Stack pointer was not restored: sp=%h",
                       dut.reg_file.registers[2]);
            $display("[PASS] Bubble sort completed and verified by the CPU.");
            $display("[PASS] Stack pointer restored to 0x7fc.");
            $finish;
        end else begin
            $fatal(1, "[FAIL] CPU found an out-of-order array pair.");
        end
    end

    always @(posedge clk) begin
        cycles <= cycles + 1;
        if (cycles >= 20000)
            $fatal(1, "[TIMEOUT] Bubble sort did not finish");
    end

endmodule
