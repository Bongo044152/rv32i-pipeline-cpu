`timescale 1ns / 1ps

// Full CPU test using the generated Ram.xci simulation model.
// The testbench temporarily owns BRAM Port B to load the program, then
// releases it back to Data_memory before allowing the CPU to run.
//
// Ram.xci must be configured as 512 x 64-bit (4 KiB) for the CPU memory
// map.  The current 64 x 64-bit configuration cannot hold address 0x800.
module Cpu_real_ram_tb;

    localparam logic [31:0] NOP = 32'h0000_0013;

    logic        clk = 1'b0;
    logic [15:0] leds;
    integer      cycles = 0;
    integer      errors = 0;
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

    // Drive one complete 64-bit BRAM word through the real IP's Port B.
    task write_bram64 (
        input logic [31:0] byte_addr,
        input logic [31:0] instr_low,
        input logic [31:0] instr_high
    );
        begin
            @(negedge clk);
            force dut.gen_fpga_ram.ram_inst.addrb = byte_addr;
            force dut.gen_fpga_ram.ram_inst.dinb  = {instr_high, instr_low};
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

    initial begin
        // Freeze the pipeline while Port B is used as a program loader.
        #1;
        force dut.stall_f = 1'b1;
        force dut.stall_d = 1'b1;
        force dut.stall_e = 1'b1;
        force dut.stall_m = 1'b1;

        $display("[INFO] Loading test program into the real Ram IP...");

        write_bram64(32'h800,
            enc_i(16'h400, 5'd0, 3'b000, 5'd9, 7'h13),
            enc_i(5,        5'd0, 3'b000, 5'd1, 7'h13));
        write_bram64(32'h808,
            enc_i(3, 5'd0, 3'b000, 5'd2, 7'h13),
            enc_r(7'h00, 5'd2, 5'd1, 3'b000, 5'd3));
        write_bram64(32'h810,
            enc_r(7'h20, 5'd2, 5'd1, 3'b000, 5'd4),
            enc_r(7'h00, 5'd2, 5'd1, 3'b111, 5'd5));
        write_bram64(32'h818,
            enc_r(7'h00, 5'd2, 5'd1, 3'b110, 5'd6),
            enc_r(7'h00, 5'd1, 5'd2, 3'b010, 5'd7));
        write_bram64(32'h820,
            enc_i(4, 5'd2, 3'b001, 5'd8, 7'h13),
            enc_s(0, 5'd8, 5'd9, 3'b010));
        write_bram64(32'h828,
            enc_i(0, 5'd9, 3'b010, 5'd10, 7'h03),
            enc_r(7'h00, 5'd1, 5'd10, 3'b000, 5'd11));
        write_bram64(32'h830,
            enc_b(8, 5'd0, 5'd11, 3'b000),
            enc_i(16'h55, 5'd0, 3'b000, 5'd12, 7'h13));
        write_bram64(32'h838,
            enc_b(8, 5'd3, 5'd3, 3'b000),
            enc_i(-1, 5'd0, 3'b000, 5'd12, 7'h13));
        write_bram64(32'h840,
            enc_jal(8, 5'd13),
            enc_i(-2, 5'd0, 3'b000, 5'd12, 7'h13));
        write_bram64(32'h848,
            enc_i(16'h100, 5'd0, 3'b000, 5'd14, 7'h13),
            enc_i(16'h081, 5'd0, 3'b000, 5'd15, 7'h13));
        write_bram64(32'h850,
            enc_s(0, 5'd15, 5'd14, 3'b010),
            enc_jal(0, 5'd0));
        write_bram64(32'h858, NOP, NOP);

        // End programming mode before the next rising edge.
        @(negedge clk);
        force dut.gen_fpga_ram.ram_inst.web = 8'h00;
        #1;
        release dut.gen_fpga_ram.ram_inst.addrb;
        release dut.gen_fpga_ram.ram_inst.dinb;
        release dut.gen_fpga_ram.ram_inst.web;

        // The cache has no reset port and may have observed BRAM while it
        // was being loaded, so invalidate it before starting the CPU.
        for (i = 0; i < 32; i = i + 1)
            dut.instr_mem.icache.cache_table[i] = 38'd0;
        dut.instr_mem.icache.state = 2'd0;
        dut.data_mem.mmio_handler.leds_reg = 16'd0;

        release dut.stall_f;
        release dut.stall_d;
        release dut.stall_e;
        release dut.stall_m;
        $display("[INFO] Program loaded; CPU released.");
    end

    initial begin
        wait (leds === 16'h0081);
        repeat (8) @(posedge clk);

        check_reg(1,  32'd5,        "addi");
        check_reg(2,  32'd3,        "addi");
        check_reg(3,  32'd8,        "add / forwarding");
        check_reg(4,  32'd2,        "sub");
        check_reg(5,  32'd1,        "and");
        check_reg(6,  32'd7,        "or");
        check_reg(7,  32'd1,        "signed slt");
        check_reg(8,  32'd48,       "slli");
        check_reg(10, 32'd48,       "sw then lw through D-cache");
        check_reg(11, 32'd53,       "load-use hazard");
        check_reg(12, 32'h0000_0055,"beq/jal flush");
        check_reg(13, 32'h0000_0844,"jal return address");
        check_reg(15, 32'h0000_0081,"MMIO store data");
        check_reg(0,  32'd0,        "x0 hardwired zero");

        if (errors == 0)
            $display("\n[PASS] Real-Ram CPU integration test passed\n");
        else
            $fatal(1, "\n[FAIL] Real-Ram CPU integration test: %0d error(s)\n", errors);
        $finish;
    end

    always @(posedge clk) begin
        cycles <= cycles + 1;
        if (cycles >= 1200)
            $fatal(1,
                "[TIMEOUT] Check that Ram.xci depth is 512 x 64-bit and inspect D-cache dmReady");
    end

endmodule
