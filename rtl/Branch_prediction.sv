/**
 * Branch_prediction: top-level branch/jump target + mispredict logic
 *
 * - jump (jal): always taken. The target is computed in F, so it is
 *   always correct. This module does not gate `mispredict` by `jump`:
 *   jal never mispredicts because branchE = 0 makes the caller's `en` 0.
 * - branch: consults the FSM's predict_taken to decide next_PC, and
 *   forwards the FSM's mispredict signal only for the currently
 *   resolving branch.
 *
 * `en` is an input computed by the caller from EX-stage signals
 * (branchE && !branch_stall), not from the F-stage `branch` below:
 * the branch being resolved in EX is a different instruction from the
 * one being fetched in F.
 */
module Branch_prediction(
    input logic clk,
    input logic taken,
    input logic en,
    input logic branch,
    input logic jump,
    input logic [31:0] pc_target,       // PC + sext
    input logic [31:0] pc_plus4,        // PC + 4
    output logic mispredict,
    output logic [31:0] next_PC
    );

    logic predict_taken;
    Branch_prediction_FSM fsm(
        .clk(clk),
        .taken(taken),
        .en(en),
        .predict_taken(predict_taken),
        .mispredict(mispredict)
    );

    // selection_line = 1 means "take the branch/jump" (go to
    // branch_target); 0 means "fall through" (pc_plus4)
    logic selection_line;
    assign selection_line = (predict_taken && branch) || jump;
    assign next_PC = selection_line ? pc_target : pc_plus4;

endmodule


/**
 * Branch_prediction_FSM: 2-bit dynamic branch predictor
 *
 * States:
 *   0 = Strongly Taken     (predict taken)
 *   1 = Weakly Taken        (predict taken)
 *   2 = Weakly Not Taken    (predict not taken)
 *   3 = Strongly Not Taken  (predict not taken)
 *
 * `taken` is the JUST-ARRIVED actual result for the branch being
 * resolved this cycle. `mispredict` compares this fresh `taken` against
 * `predict_taken` (the prediction that was in effect BEFORE this
 * cycle's update, i.e. based on the state going INTO this cycle).
 *
 * `en` gates all updates: state only transitions, and mispredict is
 * only meaningful, when a branch is actually being resolved this cycle
 * (en = branch && !pipeline_stall, decided by the caller).
 */
module Branch_prediction_FSM(
    input logic clk,
    input logic taken,
    input logic en,
    output logic predict_taken,
    output logic mispredict
    );

    logic [1:0] state;
    initial state = 2'd3; // start Strongly Not Taken

    // predict_taken reflects the CURRENT state (before this cycle's
    // potential update), i.e. "what would we have predicted this branch"
    assign predict_taken = !state[1]; // state 0,1 -> taken; state 2,3 -> not taken
    assign mispredict = en && (predict_taken != taken);

    always_ff @(posedge clk) begin
        if (en) begin
            if (taken)
                state <= (state == 2'd0) ? 2'd0 : state - 2'd1; // move toward 0, floor at 0
            else
                state <= (state == 2'd3) ? 2'd3 : state + 2'd1; // move toward 3, ceil at 3
        end
    end

endmodule
