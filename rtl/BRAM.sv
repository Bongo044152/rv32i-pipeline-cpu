
// NOTE: 專案由 xilinx vivado 轉過來的，因此要重新複製 BRAM 的程式碼，否則會無法執行

module BRAM (
    // Port A
    input  logic        clka,
    input  logic [7:0]  wea,
    input  logic [31:0] addra,
    input  logic [63:0] dina,
    output logic [63:0] douta,

    // Port B
    input  logic        clkb,
    input  logic [7:0]  web,
    input  logic [31:0] addrb,
    input  logic [63:0] dinb,
    output logic [63:0] doutb
);
endmodule
