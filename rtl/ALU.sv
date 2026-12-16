/**
 * Arithmetic Logic Unit (ALU)
 *
 * Supports (RV32I subset):
 *   + add  : ALUOp = {shift=0, binv=0, cin=0, op=10}
 *   + sub  : ALUOp = {shift=0, binv=1, cin=1, op=10}
 *   + and  : ALUOp = {shift=0, binv=0, cin=0, op=00}
 *   + or   : ALUOp = {shift=0, binv=0, cin=0, op=01}
 *   + slt  : ALUOp = {shift=0, binv=1, cin=1, op=11}   (signed, overflow-corrected)
 *   + slli : ALUOp = {shift=1, -, -, -}
 *
 * Structure:
 *   - Normal ALU: 32-bit ripple-carry structure built from 32x `little_alu`,
 *     carry propagated bit-to-bit via Cout_bus.
 *   - Shift Logic: separate barrel shifter (5-stage, log2(32)=5) reusing A/B
 *     as shift source / shift amount when ALUOp[4] (shift) is asserted.
 */
 
package alu_pkg;
    localparam logic [4:0] ALU_ADD  = 5'b0_0_0_10;  // add
    localparam logic [4:0] ALU_SUB  = 5'b0_1_1_10;  // sub
    localparam logic [4:0] ALU_AND  = 5'b0_0_0_00;  // and
    localparam logic [4:0] ALU_OR   = 5'b0_0_0_01;  // or
    localparam logic [4:0] ALU_SLT  = 5'b0_1_1_11;  // slt (signed, overflow-corrected)
    localparam logic [4:0] ALU_SLLI = 5'b1_0_0_00;  // slli
endpackage

 
module ALU(
    input logic [4:0] ALUOp,    // { shift, binv, cin, [1:0]op )
    input logic [31:0] A,       // if shift, A = shift_src
    input logic [31:0] B,       // if shift, B = shamt
    output logic [31:0] Out,
    output logic Zero
    );
    
    // ------------ Normal ALU ------------ //
    
    logic GND;
    assign GND = 1'b0;
    logic sign_bit, overflow, less_signed;
    logic [31:0] Cout_bus;
    logic [31:0] ALU_out;
    
    // bit 0
    little_alu alu_0(
        .ALUOp(ALUOp[3:0]), .A(A[0]), .B(B[0]), .less(less_signed),
        .Out(ALU_out[0]), .Sum(), .Cout(Cout_bus[0])
    );
    
    // bit 1~30
    genvar i;
    generate
        for(i=1; i<=30; i=i+1) begin: gen_alu
            little_alu alu_i(
                .ALUOp({ALUOp[3], Cout_bus[i-1], ALUOp[1:0]}), .A(A[i]), .B(B[i]), .less(GND),
                .Out(ALU_out[i]), .Sum(), .Cout(Cout_bus[i])
            );
        end
    endgenerate
    
    // bit 31
    little_alu alu_31(
        .ALUOp({ALUOp[3], Cout_bus[30], ALUOp[1:0]}), .A(A[31]), .B(B[31]), .less(GND),
        .Out(ALU_out[31]), .Sum(sign_bit), .Cout(Cout_bus[31])
    );
    assign overflow    = Cout_bus[31] ^ Cout_bus[30];
    assign less_signed = sign_bit ^ overflow;
    
    // ------------ Shift Logic ------------ //
    
    logic [31:0] shift_bus [0:5];
    logic [ 4:0] shamt;
    assign shamt = B[4:0];      // if shift, B = shamt
    assign shift_bus[0] = A;    // if shift, A = shift_src
    generate
        for(i=0; i<=4; i=i+1) begin: gen_shift
            assign shift_bus[i+1] = shamt[i]? shift_bus[i] << 2**(i):shift_bus[i];
        end
    endgenerate
    
    assign Out = ALUOp[4]? shift_bus[5]:ALU_out;
    assign Zero = ~|Out;
endmodule

/**
 * ALU Inner Module (1-bit slice)
 *
 * Supports (ALUOp[3:0] = {binv, cin, [1:0]op}):
 *   + add : 0_10  (binv=0, op=10)
 *   + sub : 1_10  (binv=1, op=10, cin=1 forces A + ~B + 1)
 *   + and : 0_00
 *   +  or : 0_01
 *   + slt : 1_11  (binv=1, cin=1; result = corrected `less` from MSB slice)
 *
 * mux_bus select via ALUOp[1:0]:
 *   00 -> AND, 01 -> OR, 10 -> Sum (add/sub), 11 -> less (slt)
 */
module little_alu(
    input logic [3:0] ALUOp,    // { binv, cin, [1:0]op }
    input logic A,
    input logic B,
    input logic less,
    output logic Out,
    output logic Sum,
    output logic Cout
    );
    logic B_inv;
    assign B_inv = B ^ ALUOp[3];
    assign {Cout, Sum} = A + B_inv + ALUOp[2];
    
    // verilator lint_off ASCRANGE
    logic [0:3] mux_bus;
    assign mux_bus = {A & B_inv, A | B_inv, Sum, less};
    assign Out = mux_bus[ALUOp[1:0]];
    // verilator lint_on ASCRANGE
endmodule
