/**
 * ctrl_pkg: Controller / Sext 共用的 opcode 常數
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
 * Controller: RV32I 子集的控制訊號 (組合邏輯)
 *
 *   R: add, sub, and, or, slt    I: addi, slli, lw
 *   S: sw    B: beq    J: jal
 *
 * 位於 F stage，因為 Branch_prediction 在 F 就需要 branch / jump；
 * 控制訊號之後隨 pipeline register 往後傳。
 *
 * ALUSrc 只選 SrcB，SrcA 固定是 rs1。
 *
 * NOTE: load / store / branch 不檢查 func3，lb、sh、bne 等未支援的指令
 * 會被當成 lw、sw、beq。未知的 opcode 全部訊號為 0 (等同 nop)。
 *
 * 放在 F 的理由：doc/Report.md 3.1
 * 支援的指令：doc/Report.md 1.1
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
 * Sext: immediate sign-extension
 *
 * 直接吃 op，不依賴 Controller 的輸出。
 *
 *   I: instr[31:20]
 *   S: instr[31:25], instr[11:7]
 *   B: instr[31], instr[7], instr[30:25], instr[11:8], 0
 *   J: instr[31], instr[19:12], instr[20], instr[30:21], 0
 */
module Sext(
    input  logic [6:0] op,       // instruction[6:0]
    input  logic [31:7] immSrc,  // instr[31:7]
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
 * ctrl_ALUDecoder: 由 ALUOp 與 func 欄位決定 ALUCtrl
 *
 *   00: add (位址計算)    01: sub (branch 比較)
 *   10: R-type            11: I-type (addi, slli)
 *
 * 未支援的組合一律輸出 ALU_SLT。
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
