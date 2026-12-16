/**
 * Register: generic parameterized register
 *
 * - flush : synchronous clear (active-high). When flush=1 on a clock
 *   edge, `out` is cleared to `InitVal`, overriding `enable`.
 * - enable: ACTIVE-LOW load enable. When enable=0, `data` is loaded on
 *   the next clock edge. When enable=1, the register holds its current
 *   value.
 *
 * `InitVal` (default 0) sets both the simulation-time initial value and
 * the value `flush` clears to -- e.g. for a PC register that needs to
 * boot at a non-zero address, instantiate with
 * `Register #(.Size(32), .InitVal(32'h800)) pc (...)`.
 */
module Register
    #(parameter Size = 32,
      parameter [Size-1:0] InitVal = {Size{1'b0}}) (
        input  logic clk,
        input  logic flush,
        input  logic enable,
        input  logic [Size-1:0] data,
        output logic [Size-1:0] out
    );

    logic [Size-1:0] value;
    initial value = InitVal;

    always_ff @(posedge clk) begin
        if (flush)
            value <= InitVal;
        else if (!enable)
            value <= data;
    end

    assign out = value;
endmodule
