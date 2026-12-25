/**
 * I_cache: direct-mapped，唯讀
 *
 *   容量 128B = 32 entry * 4B
 *   block 128 bits (4 word)，BRAM bus 64 bits (一個 block 分 2 beat)
 *
 * addr: {保留(20), tag(5), index(5), offset(2)}
 *   index[4:2] 選 block，index[1:0] 選 block 內的 word
 * entry (38 bits): {valid(1), tag(5), data(32)}
 *
 * FSM:
 *   state 0: hit 就完成；miss 則讀前半，到 state 1
 *   state 1: 填入前半，讀後半
 *   state 2: 填入後半，回 state 0
 *
 * imReady 只在 state 0 為 1，所以每次 miss 會 stall 3 cycle。
 *
 * state 變化與 miss penalty：doc/Report.md 3.3
 */
module I_cache(
    input logic clk,
    input logic [31:0] addr,    // reserve (20) | tag (5) | index (5) | offset (2)
    input logic [63:0] douta,   // BRAM data output (read from BRAM)
    output logic [31:0] instr,
    output logic imReady,
    output logic [31:0] addra   // BRAM address
    );

    // -- cache table -- //
    logic [37:0] cache_table[0:31]; // {valid(1), tag(5), data(32)}
    logic cache_valid;
    logic [4:0] cache_tag;
    logic [31:0] cache_data;
    logic [1:0] state;
    logic hit;

    // -- address decode -- //
    logic [4:0] addr_index;
    logic [4:0] addr_tag;
    logic [4:0] addr_index0;
    logic [4:0] addr_index1;
    logic [4:0] addr_index2;
    logic [4:0] addr_index3;
    assign addr_index = addr[6:2];
    assign addr_tag = addr[11:7];

    // refill 期間 addr 可能改變 (mispredict)，state 1 / 2 使用鎖住的副本
    logic [31:0] addr_reg;
    logic [31:0] addr_blk;      // the address the refill sequence works on
    logic [4:0] blk_tag;
    assign addr_blk = (state == 2'b00) ? addr : addr_reg;
    assign blk_tag = addr_blk[11:7];

    // four cache_table entries belonging to the same 128-bit block
    // (same block-group bits, differing only in the low 2 word-select bits)
    assign addr_index0 = {addr_blk[6:4], 2'd0};
    assign addr_index1 = {addr_blk[6:4], 2'd1};
    assign addr_index2 = {addr_blk[6:4], 2'd2};
    assign addr_index3 = {addr_blk[6:4], 2'd3};

    // -- hit detection -- //
    assign cache_valid = cache_table[addr_index][37];
    assign cache_tag = cache_table[addr_index][36:32];
    assign cache_data = cache_table[addr_index][31:0];
    assign hit = cache_valid && cache_tag == addr_tag;
    assign instr = cache_data;


    assign imReady = hit && (state == 2'b00);

    // BRAM 位址是 byte address
    logic [31:0] bram_addr0;
    logic [31:0] bram_addr1;

    assign bram_addr0 = {addr_blk[31:7], addr_blk[6:4], 1'd0, 3'b000};
    assign bram_addr1 = {addr_blk[31:7], addr_blk[6:4], 1'd1, 3'b000};

    // FSM: state 轉移與 cache table 寫入
    // table 要清成 0，否則沒填過的 entry 可能被誤判成 hit
    initial begin
        state = 2'b00;
        for (int i = 0; i < 32; i++)
            cache_table[i] = '0;
    end
    always_ff @(posedge clk) begin
        case (state)
            2'b00: begin // state 0: Accept Logic
                if (hit)
                    state <= 2'b00;   // stay; hit handled combinationally
                else begin
                    addr_reg <= addr; // latch the missing address
                    state <= 2'b01;   // miss; start burst read from BRAM
                end
            end
            2'b01: begin // state 1: Read Data, Update Cache (first half)
                cache_table[addr_index0] <= {1'b1, blk_tag, douta[31:0]};
                cache_table[addr_index1] <= {1'b1, blk_tag, douta[63:32]};
                state <= 2'b10;
            end
            2'b10: begin // state 2: Update Cache (second half)
                cache_table[addr_index2] <= {1'b1, blk_tag, douta[31:0]};
                cache_table[addr_index3] <= {1'b1, blk_tag, douta[63:32]};
                state <= 2'b00;
            end
            default: state <= 2'b00;
        endcase
    end

    // -- FSM: combinational BRAM address select for this cycle --
    always_comb begin
        addra = 32'd0;
        case (state)
            2'b00: addra = hit ? 32'd0 : bram_addr0; // state 0
            2'b01: addra = bram_addr1;               // state 1
            2'b10: addra = 32'd0;                    // state 2
            default: addra = 32'd0;
        endcase
    end
endmodule
