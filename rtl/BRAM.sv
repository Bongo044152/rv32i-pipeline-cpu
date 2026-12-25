
// Vivado Block RAM IP 的空殼，只保留 port。
// 模擬時記憶體由 C++ 的 Bram (module/bram.h) 從 Cpu 外部驅動。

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
