/**
 * Register: 參數化暫存器
 *
 *   flush : 同步清成 InitVal，優先於 enable
 *   enable: active-low，0 載入 data，1 保持原值
 *   InitVal: 初值，也是 flush 後的值 (PC 用 32'h800)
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
