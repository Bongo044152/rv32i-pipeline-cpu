`timescale 1ns / 1ps

// Simulation-only replacement for the Ram.xci true dual-port BRAM.
// Addresses are byte addresses; each array entry stores eight bytes.
module Ram_sim (
    input  logic        clka,
    input  logic [7:0]  wea,
    input  logic [31:0] addra,
    input  logic [63:0] dina,
    output logic [63:0] douta,

    input  logic        clkb,
    input  logic [7:0]  web,
    input  logic [31:0] addrb,
    input  logic [63:0] dinb,
    output logic [63:0] doutb
    );

    // 512 x 64 bits = 4 KiB, covering byte addresses 0x000-0xfff.
    logic [63:0] mem [0:511];

    integer i;
    integer byte_lane_a;
    integer byte_lane_b;
    initial begin
        douta = 64'd0;
        doutb = 64'd0;
        for (i = 0; i < 512; i = i + 1)
            mem[i] = 64'd0;
    end

    // One-clock synchronous read, matching the configured BRAM IP.
    always_ff @(posedge clka) begin
        for (byte_lane_a = 0; byte_lane_a < 8; byte_lane_a = byte_lane_a + 1) begin
            if (wea[byte_lane_a])
                mem[addra[11:3]][byte_lane_a*8 +: 8] <=
                    dina[byte_lane_a*8 +: 8];
        end
        douta <= mem[addra[11:3]];
    end

    always_ff @(posedge clkb) begin
        for (byte_lane_b = 0; byte_lane_b < 8; byte_lane_b = byte_lane_b + 1) begin
            if (web[byte_lane_b])
                mem[addrb[11:3]][byte_lane_b*8 +: 8] <=
                    dinb[byte_lane_b*8 +: 8];
        end
        doutb <= mem[addrb[11:3]];
    end

endmodule
