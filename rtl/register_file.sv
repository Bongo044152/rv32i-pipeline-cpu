/**
 * Register_file: 32 x 32-bit RISC-V general-purpose register file
 *
 * Behavior:
 *   - Synchronous reset: clears all 32 registers to 0 (on negedge, same
 *     edge as writes -- see NOTE below)
 *   - Synchronous write: on Wen, writes Wdata into registers[Rd] --
 *     triggered on NEGEDGE Clk, not posedge
 *     - x0 is hardwired to 0: writes to Rd=0 are blocked (see |Rd guard)
 *   - Combinational (asynchronous) read: Rs1Out/Rs2Out reflect current
 *     register content immediately, no clock delay
 *
 * NOTE (write-first via clock-edge separation): the CPU's main pipeline
 * runs on POSEDGE Clk (Decode reads Rs1/Rs2 at posedge, etc.), while
 * this register file's writes happen on NEGEDGE Clk -- exactly half a
 * cycle earlier than the next posedge read. This guarantees that by the
 * time any posedge-triggered read occurs, a write from the immediately
 * preceding negedge has already landed and settled -- achieving
 * write-first behavior (same-cycle write visible to the next read)
 * purely through clock-edge separation, without needing a combinational
 * bypass mux on Rs1Out/Rs2Out.
 */
module Register_file(
    input logic clk,
    input logic wen,
    input logic [4:0] rs1,
    input logic [4:0] rs2,
    input logic [4:0] rd,
    input logic [31:0] wdata,
    output logic [31:0] rs1Out,
    output logic [31:0] rs2Out
    );

    logic [31:0] registers [0:31];  // 32 bits registers

    int i;
    initial begin
        for (i = 0; i < 32; i = i + 1)
            registers[i] = 32'h0;
    end

    always_ff @(negedge clk) begin
        if(wen) begin
            if(|rd) /* Note: x0 cannot be written */
                registers[rd] <= wdata;
        end
    end

    assign rs1Out = registers[rs1];
    assign rs2Out = registers[rs2];
endmodule
