`timescale 1ns / 1ps

module Cpu_tb;

    localparam logic [31:0] NOP = 32'h0000_0013; // addi x0, x0, 0

    logic        clk = 1'b0;
    logic [15:0] leds;
    integer      errors;
    integer      cycles;
    integer      i;

    Cpu #(
        .USE_SIM_RAM(1'b1)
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

    // Put one 32-bit instruction into the correct half of a 64-bit word.
    task automatic put_instr (
        input logic [31:0] byte_addr,
        input logic [31:0] instruction
    );
        begin
            if (byte_addr[2])
                dut.gen_sim_ram.ram_inst.mem[byte_addr[11:3]][63:32] = instruction;
            else
                dut.gen_sim_ram.ram_inst.mem[byte_addr[11:3]][31:0] = instruction;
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

    initial begin
        errors = 0;
        cycles = 0;

        // The current cache/MMIO RTL has no reset input.  Give the
        // simulation deterministic power-on values before the first clock.
        #1;
        for (i = 0; i < 32; i = i + 1)
            dut.instr_mem.icache.cache_table[i] = 38'd0;
        dut.data_mem.mmio_handler.leds_reg = 16'd0;

        // Program starts at the CPU reset PC, 0x800.
        // Establish the RAM base well before the cache-miss sequence.
        put_instr(32'h800, enc_i(16'h400, 5'd0, 3'b000, 5'd9, 7'h13)); // addi x9,x0,0x400
        put_instr(32'h804, enc_i(5,     5'd0, 3'b000, 5'd1,  7'h13)); // addi x1,x0,5
        put_instr(32'h808, enc_i(3,     5'd0, 3'b000, 5'd2,  7'h13)); // addi x2,x0,3
        put_instr(32'h80c, enc_r(7'h00, 5'd2, 5'd1, 3'b000, 5'd3));   // add x3,x1,x2
        put_instr(32'h810, enc_r(7'h20, 5'd2, 5'd1, 3'b000, 5'd4));   // sub x4,x1,x2
        put_instr(32'h814, enc_r(7'h00, 5'd2, 5'd1, 3'b111, 5'd5));   // and x5,x1,x2
        put_instr(32'h818, enc_r(7'h00, 5'd2, 5'd1, 3'b110, 5'd6));   // or x6,x1,x2
        put_instr(32'h81c, enc_r(7'h00, 5'd1, 5'd2, 3'b010, 5'd7));   // slt x7,x2,x1
        put_instr(32'h820, enc_i(4,     5'd2, 3'b001, 5'd8,  7'h13)); // slli x8,x2,4
        put_instr(32'h824, enc_s(0, 5'd8,  5'd9, 3'b010));             // sw x8,0(x9)
        put_instr(32'h828, enc_i(0, 5'd9,  3'b010, 5'd10, 7'h03));     // lw x10,0(x9)
        put_instr(32'h82c, enc_r(7'h00, 5'd1, 5'd10, 3'b000, 5'd11)); // add x11,x10,x1

        put_instr(32'h830, enc_b(8, 5'd0,  5'd11, 3'b000));           // beq x11,x0,+8 (not taken)
        put_instr(32'h834, enc_i(16'h55, 5'd0, 3'b000, 5'd12, 7'h13)); // addi x12,x0,0x55
        put_instr(32'h838, enc_b(8, 5'd3,  5'd3, 3'b000));            // beq x3,x3,+8 (taken)
        put_instr(32'h83c, enc_i(-1, 5'd0, 3'b000, 5'd12, 7'h13));    // must be flushed
        put_instr(32'h840, enc_jal(8, 5'd13));                         // jal x13,+8
        put_instr(32'h844, enc_i(-2, 5'd0, 3'b000, 5'd12, 7'h13));    // must be skipped

        put_instr(32'h848, enc_i(16'h100, 5'd0, 3'b000, 5'd14, 7'h13)); // LED address
        put_instr(32'h84c, enc_i(16'h081, 5'd0, 3'b000, 5'd15, 7'h13)); // LED pattern
        put_instr(32'h850, enc_s(0, 5'd15, 5'd14, 3'b010));             // sw x15,0(x14)
        put_instr(32'h854, enc_jal(0, 5'd0));                            // done: jal x0,done

        // Fill the rest of the fetched cache block with legal NOPs.
        put_instr(32'h858, NOP);
        put_instr(32'h85c, NOP);
    end

    // Wait for the MMIO store. A timeout turns a deadlock into a useful failure.
    initial begin
        wait (leds === 16'h0081);
        repeat (8) @(posedge clk); // allow all older writes to retire

        check_reg(1,  32'd5,       "addi");
        check_reg(2,  32'd3,       "addi");
        check_reg(3,  32'd8,       "add / forwarding");
        check_reg(4,  32'd2,       "sub");
        check_reg(5,  32'd1,       "and");
        check_reg(6,  32'd7,       "or");
        check_reg(7,  32'd1,       "signed slt");
        check_reg(8,  32'd48,      "slli");
        check_reg(10, 32'd48,      "sw then lw through D-cache");
        check_reg(11, 32'd53,      "load-use hazard");
        check_reg(12, 32'h00000055,"beq/jal flush");
        check_reg(13, 32'h00000844,"jal return address");
        check_reg(15, 32'h00000081,"MMIO store data");
        check_reg(0,  32'd0,       "x0 hardwired zero");

        if (leds !== 16'h0081) begin
            $error("[FAIL] LED MMIO: leds=%h, expected=0081", leds);
            errors = errors + 1;
        end else begin
            $display("[PASS] LED MMIO: leds=%h", leds);
        end

        if (errors == 0)
            $display("\n[PASS] Cpu integration test passed\n");
        else
            $fatal(1, "\n[FAIL] Cpu integration test: %0d error(s)\n", errors);
        $finish;
    end

    always @(posedge clk) begin
        cycles <= cycles + 1;
        if (cycles >= 1000)
            $fatal(1, "[TIMEOUT] LED completion value was not observed");
    end

endmodule
