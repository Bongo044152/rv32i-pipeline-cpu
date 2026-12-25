/**
 * Register_file: 32 x 32-bit，x0 恆為 0
 *
 * 寫入在 negedge，讀取是組合邏輯。pipeline 其他部分用 posedge，所以 W 的
 * 寫入在下一個 posedge 前就完成 (write-first，不需要 bypass mux)。
 * 沒有 reset，初值由 initial 清成 0。
 *
 * structural hazard：doc/Report.md 3.2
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
