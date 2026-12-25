/**
 * pipeline_hazard_handler: forwarding 與 stall / flush
 *
 *   data hazard:       forwarding；lw 後接使用者時 stall
 *   structural hazard: register file write-first；cache miss 時 stall
 *   control hazard:    branch prediction；mispredict 時 flush
 *
 * 分類與優先順序的理由：doc/Report.md 3.2
 */

module pipeline_hazard_handler(
    // input singles
    input logic regw_m,
    input logic regw_w,
    input logic resSrc_e,
    input logic mispredict,
    input logic instr_memory_ready,
    input logic data_memory_ready,
    input logic [4:0] rs1_e,
    input logic [4:0] rs2_e,
    input logic [4:0] rd_e,
    input logic [4:0] rd_m,
    input logic [4:0] rd_w,
    input logic [4:0] rs1_d,
    input logic [4:0] rs2_d,

    // output singles
    output logic [1:0] forwardAE,
    output logic [1:0] forwardBE,
    output logic stall_f,
    output logic stall_d,
    output logic flush_d,
    output logic stall_e,
    output logic flush_e,
    output logic stall_m,
    output logic stall_w,

    // EX stalled -> the branch in EX is not resolved yet; gates Branch_prediction's `en`
    output logic branch_stall
    );

    // forwarding: 10 = 從 M，01 = 從 W，00 = register file 的值。
    // M 較新，優先於 W；x0 不 forward。
    always_comb begin
        if ((rs1_e == rd_m) && regw_m && (rs1_e != 5'b0))
            forwardAE = 2'b10;
        else if ((rs1_e == rd_w) && regw_w && (rs1_e != 5'b0))
            forwardAE = 2'b01;
        else
            forwardAE = 2'b00;
    end

    // -- ForwardBE (for rs2_e / SrcBE): identical logic, checks rs2_e instead -- //
    always_comb begin
        if ((rs2_e == rd_m) && regw_m && (rs2_e != 5'b0))
            forwardBE = 2'b10;
        else if ((rs2_e == rd_w) && regw_w && (rs2_e != 5'b0))
            forwardBE = 2'b01;
        else
            forwardBE = 2'b00;
    end

    // stall / flush 依優先順序三選一：
    //   1. D-cache miss：stall F/D/E/M，hold W (不 flush 的理由見 Cpu.sv)
    //   2. mispredict 或 lwStall：兩者分別要求 E 是 beq / lw，邏輯上不會同時發生
    //   3. I-cache miss：只停 fetch 並 flush IF/ID，後面的指令照常前進
    // NOTE: lwStall 不排除 x0，也不看 D 是否真的讀 rs1 / rs2，
    // 可能多 stall 一個 cycle (目前沒觀察到其他影響)。
    logic dcacheStall, icacheStall, lwStall, pcSrcE;
    assign dcacheStall = !data_memory_ready;
    assign icacheStall = !instr_memory_ready;
    assign lwStall = resSrc_e && ((rs1_d == rd_e) || (rs2_d == rd_e));
    assign pcSrcE = mispredict;
    assign branch_stall = stall_e;

    always_comb begin
        if (dcacheStall) begin
            stall_f = 1'b1;
            stall_d = 1'b1;
            flush_d = 1'b0;
            stall_e = 1'b1;
            flush_e = 1'b0;
            stall_m = 1'b1;
            stall_w = 1'b1;
        end
        else if (pcSrcE || lwStall) begin
            stall_f = lwStall;
            stall_d = lwStall;
            flush_d = pcSrcE;
            stall_e = 1'b0;
            flush_e = lwStall || pcSrcE;
            stall_m = 1'b0;
            stall_w = 1'b0;
        end
        else if (icacheStall) begin
            stall_f = 1'b1;
            stall_d = 1'b0;
            flush_d = 1'b1;
            stall_e = 1'b0;
            flush_e = 1'b0;
            stall_m = 1'b0;
            stall_w = 1'b0;
        end
        else begin
            stall_f = 1'b0;
            stall_d = 1'b0;
            flush_d = 1'b0;
            stall_e = 1'b0;
            flush_e = 1'b0;
            stall_m = 1'b0;
            stall_w = 1'b0;
        end
    end

endmodule
