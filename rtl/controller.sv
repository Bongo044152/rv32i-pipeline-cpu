/**
 * ctrl_pkg: shared types and opcode constants for the Controller subsystem
 *
 * Provides:
 *   - Opcode constants (Rop, Iop_load, Iop_math, Sop, Bop, Jop)
 */
package ctrl_pkg;
// Instruction Operation Code reference
localparam Rop      = 7'd51;  // add, sub, slt, or, and
localparam Iop_load = 7'd3;   // lw
localparam Iop_math = 7'd19;  // addi, slli
localparam Sop      = 7'd35;  // sw
localparam Bop       = 7'd99;  // beq
localparam Jop       = 7'd111; // jal
endpackage


/**
 * Controller: combinational logic for RV32I subset
 *
 * Supports:
 *   R type : add, sub, and, or, slt
 *   I type : addi, lw, slli
 *   S type : sw
 *   B type : beq
 *   J type : jal
 *
 * ALUSrc here is effectively ALUSrcB only: ALUSrcA is hardwired to rs1
 * in the datapath (see schematic), so no selection line is needed for it.
 *
 * NOTE: this module now lives in FETCH (not Decode) per the design
 * decision to move the whole Control Unit forward -- Branch_prediction
 * needs `branch`/`jump` before Decode would normally produce them. The
 * trade-off: the IF/ID pipeline register must now carry every one of
 * these control signals forward, not just the raw instruction.
 */
module Controller(
    input logic [2:0] func3,    // instruction[14:12]
    input logic [6:0] func7,    // instruction[31:25]
    input logic [6:0] op,       // instruction[6:0]
    output logic RegFileWen,    // Enable Register file write
    output logic [1:0] WBSrc,   // write-back mux's selection line
    output logic MemWen,        // Enable memory file write
    output logic branch,        // do branch ?
    output logic jump,          // do jump ? (op == Jop)
    output logic [4:0] ALUCtrl, // ALU control signal (tells ALU what to do)
    output logic ALUSrc         // ALU source B: 0 = rs2, 1 = immediate
    );

    import ctrl_pkg::*;
    logic [1:0] ALUOp;   // control signal for ctrl_ALUDecoder
    ctrl_ALUDecoder alu_decoder ( .ALUOp, .func3, .func7, .ALUCtrl);

    assign jump = (op == Jop);

    always_comb begin
        RegFileWen = 1'b0;
        WBSrc = 2'b00;  // 0: ALU result, 1: Data Memory, 2: PCplus4
        MemWen = 1'b0;
        branch = 1'b0;
        ALUSrc = 1'b0;
        ALUOp  = 2'b00; // default: memory address calculation (add)

        case (op)
            Rop: begin
                RegFileWen = 1'b1;
                ALUOp = 2'b10;      // R-type, decode via func3/func7
            end
            Iop_load: begin
                RegFileWen = 1'b1;
                WBSrc = 2'b01;
                ALUSrc = 1'b1;
                ALUOp = 2'b00;      // memory address calculation (add)
            end
            Iop_math: begin
                RegFileWen = 1'b1;
                ALUSrc = 1'b1;
                ALUOp = 2'b11;      // I-type math, decode via func3
            end
            Sop: begin
                MemWen = 1'b1;
                ALUSrc = 1'b1;
                ALUOp = 2'b00;      // memory address calculation (add)
            end
            Bop: begin
                branch = 1'b1;
                ALUSrc = 1'b0;
                ALUOp = 2'b01;      // branch comparison (sub)
            end
            Jop: begin  // jal
                RegFileWen = 1'b1;
                WBSrc = 2'b10;
                // jal doesn't use the ALU for a result; ALUOp stays default
            end
        endcase
    end

endmodule


/**
 * Sext: immediate sign-extension unit (RV32I)
 *
 * NOTE: takes `op` directly (not a Controller-derived format select signal)
 * so it can run independently of Controller. This is required because
 * branch/jump target calculation happens in Fetch, before Controller (which
 * lives in Decode) has produced anything -- Sext must be self-sufficient
 * from `op` alone to support that.
 *
 * Table 7.5 ImmSrc encoding:
 *   00 : I-type, {20{Instr[31]}}, Instr[31:20]
 *   01 : S-type, {20{Instr[31]}}, Instr[31:25], Instr[11:7]
 *   10 : B-type, {20{Instr[31]}}, Instr[7], Instr[30:25], Instr[11:8], 1'b0
 *   11 : J-type, {12{Instr[31]}}, Instr[19:12], Instr[20], Instr[30:21], 1'b0
 */
module Sext(
    input  logic [6:0] op,       // instruction[6:0]
    input  logic [31:7] immSrc,
    output logic [31:0] Out
    );
    import ctrl_pkg::*;

    always_comb begin
        case (op)
            Iop_load:   Out = {{20{immSrc[31]}}, immSrc[31:20]};
            Iop_math:   Out = {{20{immSrc[31]}}, immSrc[31:20]};
            Sop: Out = {{20{immSrc[31]}}, immSrc[31:25], immSrc[11:7]};
            Bop: Out = {{20{immSrc[31]}}, immSrc[7], immSrc[30:25], immSrc[11:8], 1'b0};
            Jop: Out = {{12{immSrc[31]}}, immSrc[19:12], immSrc[20], immSrc[30:21], 1'b0};
            default: Out = 32'h0;   // R-type: no immediate
        endcase
    end
endmodule


/**
 * ctrl_ALUDecoder: selects ALUCtrl (see alu_pkg) based on ALUOp + instruction funct fields
 *
 * ALUOp encoding (from Controller):
 *   00 : memory address calculation (add)  -> ALU_ADD
 *   01 : branch comparison (sub)           -> ALU_SUB
 *   10 : R-type, decode via func3/func7
 *   11 : I-type math (addi/slli), decode via func3
 */
module ctrl_ALUDecoder(
    input logic [1:0] ALUOp,
    input logic [2:0] func3,
    input logic [6:0] func7,
    output logic [4:0] ALUCtrl
    );
    import alu_pkg::*;

    // -- R-type funct -- //
    localparam add_func3 = 3'd0;    // same funct3 as sub, disambiguated by func7
    localparam sub_func3 = 3'd0;    // same funct3 as add, disambiguated by func7
    localparam slt_func3 = 3'd2;
    localparam or_func3  = 3'd6;
    localparam and_func3 = 3'd7;

    localparam sub_func7 = 7'd32;   // add: func7=0, sub: func7=32

    // -- I-type funct -- //
    localparam addi_func3 = 3'd0;
    localparam slli_func3 = 3'd1;

    always_comb begin
        case(ALUOp)
            2'b00:      ALUCtrl = ALU_ADD;  // for memory address calculation
            2'b01:      ALUCtrl = ALU_SUB;  // for branch comparison
            2'b10:  begin   // R-type
                    case(func3)
                        add_func3: begin    // add/sub share func3, split by func7
                                if(func7 == sub_func7)
                                    ALUCtrl = ALU_SUB;
                                else
                                    ALUCtrl = ALU_ADD;
                            end
                        slt_func3:  ALUCtrl = ALU_SLT;
                        or_func3 :  ALUCtrl = ALU_OR;
                        and_func3:  ALUCtrl = ALU_AND;
                        default:    ALUCtrl = ALU_SLT;  /* default case */
                    endcase
                end
            2'b11:  begin   // I-type (math: addi, slli)
                    if(func3 == addi_func3)
                        ALUCtrl = ALU_ADD;
                    else if(func3 == slli_func3)
                        ALUCtrl = ALU_SLLI;
                    else
                        ALUCtrl = ALU_SLT;  /* default case */
                end
            default:    ALUCtrl = ALU_SLT;  /* default case */
        endcase
    end
endmodule
