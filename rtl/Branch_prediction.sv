/**
 * Branch_prediction: next PC 選擇與 mispredict 判斷
 *
 * 一個 instance 橫跨兩個 stage：
 *   - F：branch / jump / pc_target / pc_plus4 決定 next_PC。
 *   - E：en / taken 屬於正在 resolve 的 beq (另一道指令)，用來更新 FSM
 *        並產生 mispredict。en = branchE && !branch_stall。
 *
 * jal 一律 taken，target 在 F 算好。jal 的 branchE = 0，en 不成立，
 * 邏輯上應該不會 mispredict。
 *
 * 設計理由與正確性證明：doc/Report.md 3.1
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
 * Branch_prediction_FSM: 2-bit 動態預測
 *
 *   0 = Strongly Taken        1 = Weakly Taken
 *   2 = Weakly Not Taken      3 = Strongly Not Taken
 *
 * en = 1 (有 branch 在 resolve) 時才更新 state。
 *
 * NOTE: mispredict 比較的是 resolve 當下的 state，不是 fetch 時用的預測。
 * 兩者等價的前提：預測方向只在 mispredict 時翻轉，而 mispredict 會 flush
 * 後面的指令。換成其他預測器 (如 history-based) 要改成隨指令帶著預測值。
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
