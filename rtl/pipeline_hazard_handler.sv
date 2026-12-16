// knowed hazard:
// 1. Data Hazard (RAW): forwording, lw (stall)
// 2. Structural Hazard: Regfile (write first), Cache Miss (stall)
// 3. Control Hazard: banch (stall)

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
    output logic flush_w,

    // -- branch_stall: exposed for Branch_prediction's `en` gating
    // (en = branchE && !branch_stall). When EX is stalled, whatever
    // branch instruction currently sits in EX hasn't actually finished
    // resolving this cycle -- so its outcome must not be treated as a
    // completed resolution (no FSM update, no mispredict check) until
    // it's no longer stalled. If EX doesn't hold a branch at all,
    // branch_stall's value is irrelevant (branchE=0 already gates `en`
    // to 0 regardless) -- so `branch_stall = stall_e` covers both cases
    // with no extra conditioning needed.
    output logic branch_stall
    );

    // -- forwarding (RAW hazard) -- //
    // ForwardAE (for rs1_e / SrcAE):
    //   10 -> forward from MEM stage (EX/MEM.ALUResult)
    //   01 -> forward from WB stage (MEM/WB result)
    //   00 -> no forwarding, use the register file's value directly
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

    // -- stall/flush: 3-tier PRIORITY logic (mutually exclusive, not OR'd) -- //
    //
    // Priority 1 (highest): D-cache miss -- overrides everything else,
    //   stalls the entire pipeline F/D/E/M and inserts a bubble into
    //   MEM/WB (flush_w) so the not-yet-valid memory result never
    //   appears to retire in WB while the miss is still being serviced.
    //
    // Priority 2: branch mispredict (PCSrcE) and lw stall -- both are
    //   detected in the EX stage but check DIFFERENT instruction
    //   combinations (PCSrcE checks the branch instruction itself in
    //   EX; lwStall checks EX's lw against D's dependent instruction),
    //   so they are mutually exclusive and never fire in the same
    //   cycle. Listed at the same priority tier for that reason.
    //
    // Priority 3 (lowest): I-cache miss -- only stalls fetch and
    //   inserts a bubble into IF/ID; the instruction already sitting in
    //   IF/ID (from before the miss) is still legitimate and continues
    //   flowing normally through the rest of the pipeline.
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
            flush_w = 1'b1;
        end
        else if (pcSrcE || lwStall) begin
            stall_f = lwStall;
            stall_d = lwStall;
            flush_d = pcSrcE;
            stall_e = 1'b0;
            flush_e = lwStall || pcSrcE;
            stall_m = 1'b0;
            flush_w = 1'b0;
        end
        else if (icacheStall) begin
            stall_f = 1'b1;
            stall_d = 1'b0;
            flush_d = 1'b1;
            stall_e = 1'b0;
            flush_e = 1'b0;
            stall_m = 1'b0;
            flush_w = 1'b0;
        end
        else begin
            stall_f = 1'b0;
            stall_d = 1'b0;
            flush_d = 1'b0;
            stall_e = 1'b0;
            flush_e = 1'b0;
            stall_m = 1'b0;
            flush_w = 1'b0;
        end
    end

endmodule
