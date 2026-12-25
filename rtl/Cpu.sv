/**
 * Cpu: RV32I 子集的 5-stage pipeline (F / D / E / M / W)
 *
 * Controller 與 branch 預測在 F，beq 在 E resolve。
 * pipeline register 的 enable 是 active-low，所以 stall_x 直接接 enable。
 */
module Cpu(
    input logic clk,

    // -- RAM port A (I-cache, read-only) -- //
    output logic [31:0] addra,
    input  logic [63:0] douta,

    // -- RAM port B (D-cache) -- //
    output logic [31:0] addrb,
    output logic [63:0] dinb,
    output logic [7:0]  web,
    input  logic [63:0] doutb,

    // -- MMIO -- //
    output logic [15:0] leds
    );

    // ================= Fetch (F) ================= //

    logic [31:0] pcF, pc_next;
    logic [31:0] pc_plus4F, pc_plusSextF;
    logic [31:0] instrF;
    logic imReadyF;

    // E stage 回饋給 F 的訊號。recovery target 不重算：
    // PC+imm 與 PC+4 在 F 算好後隨 pipeline 帶到 E，再依 takenE 二選一。
    logic takenE;
    logic [31:0] pcTargetE_recovery;

    logic mispredictE;      // driven by Branch_prediction below

    // -- PC mux: mispredict (resolved in EX) overrides the predicted next_PC -- //
    logic [31:0] branch_pred_next_PC;
    assign pc_next = mispredictE ? pcTargetE_recovery : branch_pred_next_PC;

    // PC
    logic stall_f, flush_f;
    assign flush_f = 1'b0; // PC 改向走上面的 mux，不需要 flush
    Register #(.Size(32), .InitVal(32'h800)) pc_reg (
        .clk(clk),
        .flush(flush_f),
        .enable(stall_f),
        .data(pc_next),
        .out(pcF)
    );

    // -- Instruction fetch -- //
    Instr_memory instr_mem (
        .clk(clk),
        .addr(pcF),
        .instr(instrF),
        .imReady(imReadyF),
        .douta(douta),
        .addra(addra)
    );

    // -- PC+4 / PC+Sext adders -- //
    logic [31:0] immExtF;
    Sext sextF (
        .op(instrF[6:0]),
        .immSrc(instrF[31:7]),
        .Out(immExtF)
    );

    assign pc_plus4F    = pcF + 32'd4;
    assign pc_plusSextF = pcF + immExtF;
    // pc_plus4F 同時是 jal 寫回 rd 的值

    // Control Unit (放在 F，理由見 controller.sv)
    logic RegFileWenF, MemWenF, branchF, jumpF, ALUSrcF;
    logic [1:0] WBSrcF;
    logic [4:0] ALUCtrlF;
    Controller controller_inst (
        .func3(instrF[14:12]),
        .func7(instrF[31:25]),
        .op(instrF[6:0]),
        .RegFileWen(RegFileWenF),
        .WBSrc(WBSrcF),
        .MemWen(MemWenF),
        .branch(branchF),
        .jump(jumpF),
        .ALUCtrl(ALUCtrlF),
        .ALUSrc(ALUSrcF)
    );

    // Branch prediction：next_PC 用 F 的訊號，FSM 更新用 E 的訊號
    logic enE;
    logic branch_stall; // driven by pipeline_hazard_handler, instantiated at the end
    logic branch;
    assign enE = branch && !branch_stall;

    Branch_prediction branch_pred (
        .clk(clk),
        .taken(takenE),
        .en(enE),
        .branch(branchF),
        .jump(jumpF),
        .pc_target(pc_plusSextF),
        .pc_plus4(pc_plus4F),
        .mispredict(mispredictE),
        .next_PC(branch_pred_next_PC)
    );

    // ================= IF/ID pipeline register ================= //
    // instr 與兩個 PC 和、immediate、控制訊號。jumpF 只在 F 使用，不往後傳；
    // 沒有 auipc / lui，所以 PC 本身也不用帶。
    // 寬度: 32*4 + (1+2+1+1+5+1) = 139
    localparam IF_ID_WIDTH = 32*4 + 11;

    logic [IF_ID_WIDTH-1:0] if_id_data, if_id_out;
    assign if_id_data = {
        instrF, pc_plusSextF, pc_plus4F, immExtF,
        RegFileWenF, WBSrcF, MemWenF, branchF, ALUCtrlF, ALUSrcF
    };

    logic stall_d, flush_d;
    Register #(.Size(IF_ID_WIDTH)) if_id_reg (
        .clk(clk),
        .flush(flush_d),
        .enable(stall_d),
        .data(if_id_data),
        .out(if_id_out)
    );

    // ================= Decode (D) ================= //

    // -- unpack IF/ID (order must exactly match the packing above) -- //
    logic [31:0] instrD, pc_plusSextD, pc_plus4D, immExtD;
    logic RegFileWenD, MemWenD, branchD, ALUSrcD;
    logic [1:0] WBSrcD;
    logic [4:0] ALUCtrlD;
    assign {
        instrD, pc_plusSextD, pc_plus4D, immExtD,
        RegFileWenD, WBSrcD, MemWenD, branchD, ALUCtrlD, ALUSrcD
    } = if_id_out;

    // -- register-address fields, straight out of the instruction -- //
    logic [4:0] rs1D, rs2D, rdD;
    assign rs1D = instrD[19:15];
    assign rs2D = instrD[24:20];
    assign rdD  = instrD[11:7];

    // Register file，寫入端由 W 驅動
    logic wenW;
    logic [4:0] rdW;
    logic [31:0] wdataW;

    logic [31:0] rd1D, rd2D;
    Register_file reg_file (
        .clk(clk),
        .wen(wenW),
        .rs1(rs1D),
        .rs2(rs2D),
        .rd(rdW),
        .wdata(wdataW),
        .rs1Out(rd1D),
        .rs2Out(rd2D)
    );

    // ================= ID/EX pipeline register ================= //
    // 控制訊號、rs1 / rs2 的值、兩個 PC 和、immediate，
    // 以及 forwarding / hazard 要用的 rs1、rs2、rd。
    // 寬度: 11 + 32*5 + 15 = 186
    localparam ID_EX_WIDTH = 11 + 32*5 + 15;

    logic [ID_EX_WIDTH-1:0] id_ex_data, id_ex_out;
    assign id_ex_data = {
        RegFileWenD, WBSrcD, MemWenD, branchD, ALUCtrlD, ALUSrcD,
        rd1D, rd2D, pc_plusSextD, immExtD, pc_plus4D,
        rs1D, rs2D, rdD
    };

    // stall_e 只在 D-cache miss 時為 1；其他 hazard 用 flush_e 插 bubble
    logic stall_e, flush_e;
    Register #(.Size(ID_EX_WIDTH)) id_ex_reg (
        .clk(clk),
        .flush(flush_e),
        .enable(stall_e),
        .data(id_ex_data),
        .out(id_ex_out)
    );

    // ================= Execute (E) ================= //

    // -- unpack ID/EX (order must exactly match the packing above) -- //
    logic RegFileWenE, MemWenE, branchE, ALUSrcE;
    logic [1:0] WBSrcE;
    logic [4:0] ALUCtrlE;
    logic [31:0] rd1E, rd2E, pc_plusSextE, immExtE, pc_plus4E;
    logic [4:0] rs1E, rs2E, rdE;
    
    assign branch = branchE;
    assign {
        RegFileWenE, WBSrcE, MemWenE, branchE, ALUCtrlE, ALUSrcE,
        rd1E, rd2E, pc_plusSextE, immExtE, pc_plus4E,
        rs1E, rs2E, rdE
    } = id_ex_out;

    // forwarding: 10 = 從 M，01 = 從 W，00 = register file 的值
    logic [1:0] forwardAE, forwardBE;
    logic [31:0] ALUResultM, ResultW;

    logic [31:0] SrcAE, SrcBE_reg; // SrcBE_reg = forwarded rs2 value,
                                    // BEFORE the ALUSrc (imm) mux below
    always_comb begin
        case (forwardAE)
            2'b01:   SrcAE = ResultW;
            2'b10:   SrcAE = ALUResultM;
            default: SrcAE = rd1E;
        endcase
    end
    always_comb begin
        case (forwardBE)
            2'b01:   SrcBE_reg = ResultW;
            2'b10:   SrcBE_reg = ALUResultM;
            default: SrcBE_reg = rd2E;
        endcase
    end

    // -- ALUSrc mux: forwarded register value vs immediate -- //
    logic [31:0] SrcBE;
    assign SrcBE = ALUSrcE ? immExtE : SrcBE_reg;

    // -- ALU -- //
    logic [31:0] ALUOutE, ALUResultE;
    logic zeroE;
    ALU alu_inst (
        .ALUOp(ALUCtrlE),
        .A(SrcAE),
        .B(SrcBE),
        .Out(ALUOutE),
        .Zero(zeroE)
    );

    // jal 的 rd (PC+4) 要能從 M forward，所以在 E 就換掉 ALU 輸出。
    // jal 不存取記憶體，當成位址的值應該用不到。
    // 見 doc/Report.md 4.4 第 3 項
    assign ALUResultE = (WBSrcE == 2'b10) ? pc_plus4E : ALUOutE;

    // -- actual branch resolution (only beq is supported: taken means
    // rs1E == rs2E, i.e. the ALU's sub result is zero) -- //
    assign takenE = zeroE;

    // mispredict 時的正確 PC
    assign pcTargetE_recovery = takenE ? pc_plusSextE : pc_plus4E;

    // ================= EX/MEM pipeline register ================= //
    // ALUResultE 是 M 的位址，也是 forwarding 來源；
    // sw 寫入的資料取 SrcBE_reg (ALUSrc mux 之前的 rs2)。
    // 寬度: 4 + 32*3 + 5 = 105
    localparam EX_MEM_WIDTH = 4 + 32*3 + 5;

    logic [EX_MEM_WIDTH-1:0] ex_mem_data, ex_mem_out;
    assign ex_mem_data = {
        RegFileWenE, WBSrcE, MemWenE,
        ALUResultE, SrcBE_reg, rdE, pc_plus4E
    };

    // NOTE: M has no flush signal in pipeline_hazard_handler's output
    // list (only stall_m) -- flush is tied permanently to 0.
    logic stall_m;
    Register #(.Size(EX_MEM_WIDTH)) ex_mem_reg (
        .clk(clk),
        .flush(1'b0),
        .enable(stall_m),
        .data(ex_mem_data),
        .out(ex_mem_out)
    );

    // ================= Memory (M) ================= //

    // ALUResultM 宣告在 E (forwarding 用)
    logic RegFileWenM, MemWenM;
    logic [1:0] WBSrcM;
    logic [31:0] WriteDataM, pc_plus4M;
    logic [4:0] rdM;
    assign {
        RegFileWenM, WBSrcM, MemWenM, ALUResultM, WriteDataM, rdM, pc_plus4M
    } = ex_mem_out;

    // 只有 lw / sw 才發出記憶體請求
    logic isMemOpM;
    assign isMemOpM = MemWenM || (WBSrcM == 2'b01);

    logic [31:0] dataM;
    logic dmReadyM;
    Data_memory data_mem (
        .clk(clk),
        .req_valid(isMemOpM),
        .addr(ALUResultM),
        .wen(MemWenM),
        .wdata(WriteDataM),
        .data(dataM),
        .dmReady(dmReadyM),
        .doutb(doutb),
        .addrb(addrb),
        .web(web),
        .dinb(dinb),
        .leds(leds)
    );

    // ================= MEM/WB pipeline register ================= //
    // 寬度: 3 + 32*3 + 5 = 104
    localparam MEM_WB_WIDTH = 3 + 32*3 + 5;

    logic [MEM_WB_WIDTH-1:0] mem_wb_data, mem_wb_out;
    assign mem_wb_data = {
        RegFileWenM, WBSrcM, ALUResultM, dataM, rdM, pc_plus4M
    };

    // D-cache miss 時 hold W 而不是 flush：E 停住時 rd1E / rd2E 不會更新，
    // 可能仍在 forward W 的值；flush 掉會在第 2 個 stall cycle 讀到舊值。
    // M 的結果尚未有效，hold 同時也擋住它進入 W。
    // 見 doc/Report.md 3.2、4.4 第 6 項
    logic stall_w;
    Register #(.Size(MEM_WB_WIDTH)) mem_wb_reg (
        .clk(clk),
        .flush(1'b0),
        .enable(stall_w),
        .data(mem_wb_data),
        .out(mem_wb_out)
    );

    // ================= Writeback (W) ================= //

    // rdW 宣告在 D (Register_file 寫入位址)
    logic RegFileWenW;
    logic [1:0] WBSrcW;
    logic [31:0] ALUResultW, dataW, pc_plus4W;
    assign {
        RegFileWenW, WBSrcW, ALUResultW, dataW, rdW, pc_plus4W
    } = mem_wb_out;

    // write-back mux。jal 的 ALUResultW 已經是 PC+4，2'b10 那路是多餘的。
    always_comb begin
        case (WBSrcW)
            2'b01:   ResultW = dataW;      // lw
            2'b10:   ResultW = pc_plus4W;  // jal
            default: ResultW = ALUResultW; // everything else
        endcase
    end

    // stall 期間不重複寫 register file (forwarding 仍看 RegFileWenW)
    assign wenW   = RegFileWenW && !stall_w;
    assign wdataW = ResultW;

    // ================= Hazard Unit ================= //
    // 接收各 stage 的訊號，產生 stall / flush / forward
    logic resSrcE_isLoad;
    assign resSrcE_isLoad = (WBSrcE == 2'b01);

    pipeline_hazard_handler hazard_unit (
        .regw_m(RegFileWenM),
        .regw_w(RegFileWenW),
        .resSrc_e(resSrcE_isLoad),
        .mispredict(mispredictE),
        .instr_memory_ready(imReadyF),
        .data_memory_ready(dmReadyM),
        .rs1_e(rs1E),
        .rs2_e(rs2E),
        .rd_e(rdE),
        .rd_m(rdM),
        .rd_w(rdW),
        .rs1_d(rs1D),
        .rs2_d(rs2D),
        .forwardAE(forwardAE),
        .forwardBE(forwardBE),
        .stall_f(stall_f),
        .stall_d(stall_d),
        .flush_d(flush_d),
        .stall_e(stall_e),
        .flush_e(flush_e),
        .stall_m(stall_m),
        .stall_w(stall_w),
        .branch_stall(branch_stall)
    );

endmodule
