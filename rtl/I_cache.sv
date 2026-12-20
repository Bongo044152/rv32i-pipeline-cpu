/**
 * I_cache: direct-mapped instruction cache
 *
 * Supports:
 *   - Direct-mapped, read-only (no write-back)
 *   - Size: 128 bytes (32 entries x 32-bit data)
 *   - Block size: 128 bits (4 words), fetched from BRAM on every miss
 *   - BRAM data bus: 64 bits (2 words per beat, so a miss takes 2 beats)
 *
 * Address layout (addr, 32 bits):
 *   addr[31:12] = reserve (20 bits)
 *   addr[11:7]  = tag     (5 bits)
 *   addr[6:2]   = index   (5 bits)
 *   addr[1:0]   = offset  (2 bits)
 *
 *   `index` is implicitly split into two parts (not separately named,
 *   but implied by how addr_index0~3 are built below):
 *     index[4:2] (addr[6:4]) -- selects the block group (8 groups total,
 *                                32 entries / 4 per block)
 *     index[1:0] (addr[3:2]) -- selects which of the 4 words within that
 *                                128-bit block this address falls on
 *
 * Cache table entry format: {valid(1), tag(5), data(32)} = 38 bits,
 * 32 entries total, indexed by `index`.
 *
 * FSM (3-state):
 *   cache hit  : state 0 -> state 0
 *   cache miss : state 0 -> state 1 -> state 2 -> state 0
 *
 *   state 0 (Accept Logic)      : check hit/miss; on miss, issue the
 *                                 first BRAM read (bram_addr0) and move
 *                                 to state 1
 *   state 1 (Read Data, Update) : latch the first beat (fills index0/1),
 *                                 issue the second BRAM read (bram_addr1),
 *                                 move to state 2
 *   state 2 (Update)            : latch the second beat (fills index2/3),
 *                                 return to state 0
 *
 * Miss penalty: imReady is only asserted in state 0 (see below), so every
 * miss costs 3 cycles (state 0 -> 1 -> 2 -> 0), whichever half of the
 * block the address falls on.
 *
 * NOTE: on hit, `instr`/`imReady` are driven combinationally straight
 * from the cache table (no pipeline register). This may need revisiting
 * once this is wired into an actual pipeline.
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

    // addr may change during a refill (mispredict redirects PC), so states 1/2 must
    // use this copy to fill the block that actually missed. State 0 still
    // follows the live addr (hit detection, first BRAM access).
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

    // NOTE: imReady is gated by `state == 0`, same as D_cache: ready is only
    // signaled after the FSM has returned to state 0, i.e. the whole block
    // has been filled.
    assign imReady = hit && (state == 2'b00);

    // -- BRAM address generation -- //
    // NOTE: `addra` on the Ram IP is a BYTE address (MEM_ADDRESS_MODE =
    // BYTE_ADDRESS, from C_ENABLE_32BIT_ADDRESS), not a word index.
    logic [31:0] bram_addr0;
    logic [31:0] bram_addr1;

    assign bram_addr0 = {addr_blk[31:7], addr_blk[6:4], 1'd0, 3'b000};
    assign bram_addr1 = {addr_blk[31:7], addr_blk[6:4], 1'd1, 3'b000};

    // -- FSM: state transition + cache_table write --
    // D_cache 同樣把 table 清成 0；沒有清的話，valid / tag 是任意值，
    // 沒填過的 entry 可能被誤判成 hit。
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
