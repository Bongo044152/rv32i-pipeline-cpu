// D-cache
// Size: 128B (bytes)
// two-way set associative
// write allocated, alwayse write back (without dirty bit)
// flush size: 128 bits
// cache line: 64 bits

/*
Address layout (4K, 32bits): {reverse (20), tag (6), index (4), offset (2)};
*/

/*
cache-table (two-way):

cache_table[index(4)] = {vaild (1), LRU (1), tag (6), data (32)};

vaild (1): vaild bit
LRU   (1): 1 = resently used, otherwise `0`
tag   (6): address' tag
data  (32): stored data
---
total: 40 bits
*/

/*
FSM (5-state):

start from `state 0`:
    if cache miss, prepare `pos resister` and emit write single (to bram),
        and goto `state 1`

state 1:
    emit write single (to bram), and goto `state 2`

state 2:
    emit read single (to bram), and goto `state 3`

state 3:
    emit read single (to bram), update data, and goto `state 3`

state 4:
    update data, and back to `state 0`

finally cache hit on `state 0`
*/

module D_cache(
    // D-cache interface
    input logic clk,            // CPU clock source
    input logic req_valid,      // [Important] CPU is issuing a real request this cycle
                                 // (gates all FSM activity -- without this,
                                 // D_cache would opportunistically process
                                 // whatever `addr` happens to be every cycle,
                                 // even when the CPU isn't really requesting
                                 // anything, e.g. during reset or stall)
    input logic [31:0] addr,    // reverse (20) | tag (6) | index (4) | offset (2)
    input logic wen,            // enable data write bit
    input logic [31:0] wdata,   // data to write
    output logic [31:0] data,   // data read out
    output logic dmReady,       // [Important] tell pipeline weither data ready or not

    // BRAM control interface
    input logic [63:0] doutb,   // BRAM data output (read from BRAM)
    output logic [31:0] addrb,  // BRAM address
    output logic [7:0] web,     // BRAM write enable
    output logic [63:0] dinb    // BRAM data in (write into BRAM)
    );

    // -- (two-way) cache table -- //
    logic [39:0] cache0 [0:15];
    logic [39:0] cache1 [0:15];
    logic [2:0] state;
    logic hit0, hit1, hit;
    logic v0, v1, vaild;
    logic way, way_rlu;
    logic way_reg; // latched copy of `way`, frozen for the duration of a
                    // miss sequence

    // empty cache
    initial begin
        int i;
        for (i = 0; i < 16; i++) begin
            cache0[i] = 40'h0;
            cache1[i] = 40'h0;
        end
    end

    // -- address decode -- //
    logic [3:0] addr_index;
    logic [5:0] addr_tag;
    logic [3:0] addr_index_arr [0:3];
    assign addr_index = addr[5:2];
    assign addr_tag = addr[11:6];


    // addr may change during a miss, so states 1-4 must use this copy to
    // refill the block that actually missed. State 0 still follows the live
    // addr (hit detection, victim selection, first BRAM access).
    logic [31:0] addr_reg;
    logic [31:0] addr_blk;      // the address the miss sequence works on
    logic [5:0] blk_tag;
    assign addr_blk = (state == 3'd0) ? addr : addr_reg;
    assign blk_tag = addr_blk[11:6];

    // four cache_table entries belonging to the same 128-bit block
    // (same block-group bits, differing only in the low 2 word-select bits)
    genvar i;
    generate
        for (i = 0; i <= 3; i = i + 1) begin : gen_addr_index_arr
            assign addr_index_arr[i] = {addr_blk[5:4], i[1:0]};
        end
    endgenerate


    // -- hit detection -- //
    assign hit0 = v0 && cache0[addr_index][37:32] == addr_tag;  // vaild && tag the same as addr_tag
    assign hit1 = v1 && cache1[addr_index][37:32] == addr_tag;  // vaild && tag the same as addr_tag
    assign hit = hit0 | hit1;
    assign data = hit0? cache0[addr_index][31:0]:cache1[addr_index][31:0];

    // NOTE: on hit, data is available immediately (combinational, allows
    // single-cycle pipelined access).
    assign dmReady = req_valid && hit && (state == 3'd0);

    // -- vaild or not -- //
    assign v0 = cache0[addr_index_arr[0]][39];
    assign v1 = cache1[addr_index_arr[0]][39];

    // -- way decition -- //
    logic [2:0] rlu_sum;  // range: [0, 4]

    // if sum of cache0 rlu < 3 -> rlu_way = 0;
    assign rlu_sum = cache0[addr_index_arr[0]][38] + cache0[addr_index_arr[1]][38]
                                + cache0[addr_index_arr[2]][38] + cache0[addr_index_arr[3]][38];
    assign way_rlu = rlu_sum[2] || rlu_sum[1];
    assign way = v0 && (!v1 || way_rlu);
    assign vaild = way? v1:v0;

    // -- BRAM address generation -- //
    // NOTE: all of these now use `way_reg` (the latched decision), not
    // the live `way`, since they're only ever consumed in states 1-4
    // (after the decision has already been frozen at state 0's exit).
    logic [31:0] bram_read_addr0;
    logic [31:0] bram_read_addr1;
    logic [31:0] bram_write_addr0;
    logic [31:0] bram_write_addr1;
    logic [63:0] bram_write_data0;
    logic [63:0] bram_write_data1;

    assign bram_read_addr0 = {addr_blk[31:6], addr_blk[5:4], 1'd0, 3'b000}; // +0
    assign bram_read_addr1 = {addr_blk[31:6], addr_blk[5:4], 1'd1, 3'b000}; // +8

    // NOTE: way_reg for lately state
    assign bram_write_addr0 = way?
            /* cache 1 */ {20'd0 /* reverse */, cache1[addr_index_arr[0]][37:32] /* tag */, addr_index_arr[0] /* index */, 2'b00 /* offset */}:
            /* cache 0 */ {20'd0 /* reverse */, cache0[addr_index_arr[0]][37:32] /* tag */, addr_index_arr[0] /* index */, 2'b00 /* offset */};

    assign bram_write_addr1 = way_reg?
            /* cache 1 */ {20'd0 /* reverse */, cache1[addr_index_arr[2]][37:32] /* tag */, addr_index_arr[2] /* index */, 2'b00 /* offset */}:
            /* cache 0 */ {20'd0 /* reverse */, cache0[addr_index_arr[2]][37:32] /* tag */, addr_index_arr[2] /* index */, 2'b00 /* offset */};

    assign bram_write_data0 = way?
            /* cache 1 */ {cache1[addr_index_arr[1]][31:0], cache1[addr_index_arr[0]][31:0]}:
            /* cache 0 */ {cache0[addr_index_arr[1]][31:0], cache0[addr_index_arr[0]][31:0]};

    assign bram_write_data1 = way_reg?
            /* cache 1 */ {cache1[addr_index_arr[3]][31:0], cache1[addr_index_arr[2]][31:0]}:
            /* cache 0 */ {cache0[addr_index_arr[3]][31:0], cache0[addr_index_arr[2]][31:0]};

    // -- FSM: state transition + cache table writes (registered) -- //
    initial state = 3'd0;   // start from `state 0`
    always_ff @(posedge clk) begin
        case (state)
            3'd0: begin // state 0: Accept Logic
                if (!req_valid) begin
                    // no real request this cycle -- do not touch the
                    // cache or issue any BRAM traffic, stay in state 0
                    state <= 3'd0;
                end
                else if(hit) begin
                    // state no change
                    state <= 3'd0;

                    // if wen, write data to cache and update rlu
                    if(wen) begin
                        if(hit0) begin
                            /* hit cache 0 */

                            // update data
                            cache0[addr_index] <= {2'b11 /* vaild + rlu */, addr_tag /* tag */, wdata /* data */};

                            // update rlu
                            cache1[addr_index][38] <= 1'b0;
                        end else begin
                            /* hit cache 1 */

                            // update data
                            cache1[addr_index] <= {2'b11 /* vaild + rlu */, addr_tag /* tag */, wdata /* data */};

                            // update rlu
                            cache0[addr_index][38] <= 1'b0;
                        end
                    end
                end
                else if(vaild) begin
                    // real eviction needed: write-back issued this cycle
                    // (see always_comb below), goto `state 1`
                    way_reg <= way; // latch the decision before it can drift
                    addr_reg <= addr;
                    state <= 3'd1;
                end else begin
                    // no eviction needed (target way is empty): skip the
                    // write-back states (1,2) and jump straight to state 3.
                    // The read0 request for this case is issued THIS cycle
                    // (see always_comb below), so it's already in flight by
                    // the time state 3 consumes doutb.
                    way_reg <= way; // latch the decision before it can drift
                    addr_reg <= addr;
                    state <= 3'd3;
                end
            end
            3'd1: begin // state 1: write into bram
                state <= 3'd2;
            end
            3'd2: begin // state 2: read from bram
                state <= 3'd3;
            end
            3'd3: begin // state 3: update cache and read from bram
                state <= 3'd4;

                if(way_reg == 0 /* cache 0 */) begin
                    // update data
                    cache0[addr_index_arr[0]] <= { 2'b11 /* vaild, RLU */, blk_tag /* tag */, doutb[31:0] /* data */};
                    cache0[addr_index_arr[1]] <= { 2'b11 /* vaild, RLU */, blk_tag /* tag */, doutb[63:32] /* data */};
                    // update rlu
                    cache1[addr_index_arr[0]][38] <= 1'b0;
                    cache1[addr_index_arr[1]][38] <= 1'b0;
                end else begin
                    /* cache 1 */

                    // update data
                    cache1[addr_index_arr[0]] <= { 2'b11 /* vaild, RLU */, blk_tag /* tag */, doutb[31:0] /* data */};
                    cache1[addr_index_arr[1]] <= { 2'b11 /* vaild, RLU */, blk_tag /* tag */, doutb[63:32] /* data */};
                    // update rlu
                    cache0[addr_index_arr[0]][38] <= 1'b0;
                    cache0[addr_index_arr[1]][38] <= 1'b0;
                end
            end
            3'd4: begin // state 4: update cache
                state <= 3'd0;

                if(way_reg == 0 /* cache 0 */) begin
                    // update data
                    cache0[addr_index_arr[2]] <= { 2'b11 /* vaild, RLU */, blk_tag /* tag */, doutb[31:0] /* data */};
                    cache0[addr_index_arr[3]] <= { 2'b11 /* vaild, RLU */, blk_tag /* tag */, doutb[63:32] /* data */};
                    // update rlu
                    cache1[addr_index_arr[2]][38] <= 1'b0;
                    cache1[addr_index_arr[3]][38] <= 1'b0;
                end else begin
                    /* cache 1 */

                    // update data
                    cache1[addr_index_arr[2]] <= { 2'b11 /* vaild, RLU */, blk_tag /* tag */, doutb[31:0] /* data */};
                    cache1[addr_index_arr[3]] <= { 2'b11 /* vaild, RLU */, blk_tag /* tag */, doutb[63:32] /* data */};
                    // update rlu
                    cache0[addr_index_arr[2]][38] <= 1'b0;
                    cache0[addr_index_arr[3]][38] <= 1'b0;
                end
            end
            default: state <= 3'd0;
        endcase
    end

    // -- FSM: BRAM control signals, driven combinationally from `state` -- //
    // (see NOTE at the top of the file for why this must NOT be registered)
    always_comb begin
        addrb = 32'd0;
        dinb  = 64'd0;
        web   = 8'd0;
        case (state)
            3'd0: begin
                if (req_valid && !hit) begin
                    if (vaild) begin
                        // real eviction: write back the victim's old data
                        addrb = bram_write_addr0;
                        dinb  = bram_write_data0;
                        web   = 8'hff;
                    end else begin
                        // empty victim slot: no write-back needed, go
                        // straight to reading the new block's first beat
                        addrb = bram_read_addr0;
                    end
                end
                // else (no request, or a hit): no BRAM traffic needed
            end
            3'd1: begin // write back second half of the evicted block
                addrb = bram_write_addr1;
                dinb  = bram_write_data1;
                web   = 8'hff;
            end
            3'd2: begin // read first half of the new block
                addrb = bram_read_addr0;
            end
            3'd3: begin // read second half of the new block
                addrb = bram_read_addr1;
            end
            3'd4: ; // no BRAM traffic
            default: ;
        endcase
    end

endmodule
