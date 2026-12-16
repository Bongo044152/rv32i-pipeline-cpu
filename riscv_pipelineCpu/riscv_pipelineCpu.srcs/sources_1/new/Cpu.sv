
module Cpu #(
    // Keep the FPGA build on the Ram.xci IP by default.  The CPU
    // integration test overrides this parameter to use Ram_sim.
    parameter bit USE_SIM_RAM = 1'b0
    )(
    input logic clk,

    // -- MMIO -- //
    output logic [15:0] leds
    );

    // -- shared BRAM (Ram.xci IP), instantiated directly inside Cpu --
    // Port A: I-cache (read-only, wea tied to 0)
    // Port B: D-cache (read/write)
    logic [63:0] douta, doutb;
    logic [31:0] addra, addrb;
    logic [7:0]  web;
    logic [63:0] dinb;

    generate
        if (USE_SIM_RAM) begin : gen_sim_ram
            Ram_sim ram_inst (
                .clka(clk),
                .wea(8'h0),
                .addra(addra),
                .dina(64'h0),
                .douta(douta),
                .clkb(clk),
                .web(web),
                .addrb(addrb),
                .dinb(dinb),
                .doutb(doutb)
            );
        end else begin : gen_fpga_ram
            Ram ram_inst (
                .clka(clk),
                .wea(8'h0),
                .addra(addra),
                .dina(64'h0),
                .douta(douta),
                .clkb(clk),
                .web(web),
                .addrb(addrb),
                .dinb(dinb),
                .doutb(doutb)
            );
        end
    endgenerate

    // ================= Fetch (F) ================= //

    logic [31:0] pcF, pc_next;
    logic [31:0] pc_plus4F, pc_plusSextF;
    logic [31:0] instrF;
    logic imReadyF;

    // -- PLACEHOLDER: EX-stage signals Branch_prediction needs, not
    // wired yet since EX hasn't been written. Currently UNDRIVEN (will
    // read as 'x' in simulation) -- connect these once EX exists:
    //   takenE  <- actual branch comparison result in EX
    //
    // pcTargetE_recovery does NOT need a redo adder in EX -- the
    // target address is PC-relative and was already computed ONCE
    // here in F as pc_plusSextF. It just needs to be carried forward
    // through the pipeline registers (as pc_plusSextD -> pc_plusSextE)
    // alongside pc_plus4F/D/E, so that EX can simply MUX between the
    // two carried-forward sums based on the actual branch outcome
    // (zero/takenE) once it resolves -- no new arithmetic needed.
    logic takenE;
    logic [31:0] pcTargetE_recovery;

    logic mispredictE;      // driven by Branch_prediction below

    // -- PC mux: mispredict (resolved in EX) overrides the predicted next_PC -- //
    logic [31:0] branch_pred_next_PC;
    assign pc_next = mispredictE ? pcTargetE_recovery : branch_pred_next_PC;

    // -- PC register -- //
    // enable: Register's enable is ACTIVE-LOW (enable=0 loads, enable=1
    // holds). stall_f uses the SAME polarity we want here (stall_f=1
    // should hold, stall_f=0 should load) -- so stall_f connects
    // DIRECTLY to enable, no inversion needed.
    logic stall_f, flush_f;
    assign flush_f = 1'b0; // hazard unit has no flush_f output -- PC
                            // redirects go through the mux above
                            // (mispredictE), not through flushing this
                            // register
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
    // NOTE: jal's return-address write-back (rd = PC+4) reuses this
    // SAME pc_plus4F value -- no separate "ra" signal needed. It gets
    // carried forward through the IF/ID register below (and onward)
    // so it's available at the WB-stage mux.

    // -- Control Unit (moved to FETCH, not Decode) -- //
    // Per design decision: Branch_prediction needs branch/jump before
    // a normal Decode stage would produce them, so the WHOLE Controller
    // was moved forward into F rather than just decoding branch/jump
    // in isolation here. Trade-off (acknowledged): the IF/ID register
    // now has to carry every one of these control signals forward, not
    // just the raw instruction -- see the packed register below.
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

    // -- Branch prediction -- //
    // NOTE: this single module instance straddles two pipeline stages
    // in time: branchF/jumpF/pc_plusSextF/pc_plus4F (used for
    // next_PC prediction) are THIS cycle's F-stage values, while
    // en/takenE (used to update the FSM state and compute mispredictE)
    // are about whichever branch is CURRENTLY resolving in EX -- a
    // DIFFERENT instruction, several cycles ahead in the pipeline. `en`
    // is computed below from EX-stage signals (declared/driven further
    // down once Execute is written).
    //
    // TODO: stall_e should come from pipeline_hazard_handler once it's
    // wired in (D-cache miss stalls EX too). Hardcoded to 0 for now.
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
    // Single wide Register packing everything Decode (and beyond) needs:
    //   instrF (32)       -- Decode extracts rs1/rs2/rd from this
    //   pc_plusSextF (32) -- carried forward so EX can pick this as the
    //                        mispredict-recovery target (via a mux on
    //                        the actual branch outcome, NOT a redo
    //                        adder -- see NOTE above pcTargetE_recovery)
    //   pc_plus4F (32)    -- carried forward for jal's WB write-back
    //                        value AND as the other mux input for
    //                        mispredict recovery
    //   immExtF (32)      -- carried forward for EX's ALU B-source
    //   RegFileWenF (1), WBSrcF (2), MemWenF (1), branchF (1),
    //   ALUCtrlF (5), ALUSrcF (1)  -- Controller outputs (moved to F,
    //                       see note above). jumpF is NOT carried
    //                       forward -- it's only needed locally in F
    //                       (Branch_prediction already resolves jal's
    //                       target here; nothing downstream reads it).
    //   NOTE: raw pcF itself is NOT carried -- nothing downstream needs
    //   the bare PC once pc_plus4F/pc_plusSextF are both already
    //   computed (this ISA subset has no auipc/lui).
    // Total width: 32*4 + 1+2+1+1+5+1 = 139 bits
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

    // -- Register file -- //
    // NOTE: write-side (wenW/rdW/wdataW) comes from WB, not written yet
    // -- placeholders, UNDRIVEN until WB exists.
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
    // Packs everything EX needs:
    //   RegFileWenD(1), WBSrcD(2), MemWenD(1), branchD(1), ALUCtrlD(5),
    //     ALUSrcD(1)  -- control signals, straight through from D
    //   rd1D(32), rd2D(32)      -- register file read data (rs1/rs2)
    //   pc_plusSextD(32)        -- carried forward as one of the two
    //                              mispredict-recovery mux inputs (see
    //                              NOTE near pcTargetE_recovery above)
    //   immExtD(32)             -- for ALU B-source
    //   pc_plus4D(32)           -- carried forward for jal's WB value
    //                              AND the other recovery mux input
    //   rs1D(5), rs2D(5), rdD(5) -- register addresses, needed in EX
    //     for the hazard unit's forwarding comparisons (rs1_e/rs2_e/
    //     rd_e) and carried further for rd_m/rd_w
    //   NOTE: raw pcD is NOT carried -- same reasoning as IF/ID (see
    //   above): nothing downstream needs bare PC once both sums exist.
    // Total width: 11 + 32*5 + 15 = 186 bits
    localparam ID_EX_WIDTH = 11 + 32*5 + 15;

    logic [ID_EX_WIDTH-1:0] id_ex_data, id_ex_out;
    assign id_ex_data = {
        RegFileWenD, WBSrcD, MemWenD, branchD, ALUCtrlD, ALUSrcD,
        rd1D, rd2D, pc_plusSextD, immExtD, pc_plus4D,
        rs1D, rs2D, rdD
    };

    // NOTE: unlike IF/ID (stall_d/flush_d), ID/EX does not stall in the
    // classic design -- it always advances; hazards insert a bubble via
    // flush_e instead. stall_e only exists in this extended hazard unit
    // for the D-cache-miss case (propagating the stall back through
    // every stage). enable=stall_e follows the same active-low pattern
    // as pc_reg/if_id_reg above.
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

    // -- forwarding (RAW hazard) -- //
    // NOTE: forwardAE/forwardBE come from pipeline_hazard_handler, not
    // instantiated yet -- placeholders, UNDRIVEN until it's wired in.
    // ALUResultM/ResultW are the two forwarding sources (from M and W
    // respectively) -- ALUResultM will come from the EX/MEM register
    // built below (once M exists to consume/re-export it); ResultW
    // comes from the WB-stage mux (not written yet). Both UNDRIVEN
    // placeholders for now.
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
    logic [31:0] ALUResultE;
    logic zeroE;
    ALU alu_inst (
        .ALUOp(ALUCtrlE),
        .A(SrcAE),
        .B(SrcBE),
        .Out(ALUResultE),
        .Zero(zeroE)
    );

    // -- actual branch resolution (only beq is supported: taken means
    // rs1E == rs2E, i.e. the ALU's sub result is zero) -- //
    assign takenE = zeroE;

    // -- mispredict recovery target: mux between the two ALREADY
    // carried-forward sums based on the ACTUAL outcome, per the
    // earlier-confirmed design (no redo adder needed) -- //
    assign pcTargetE_recovery = takenE ? pc_plusSextE : pc_plus4E;

    // ================= EX/MEM pipeline register ================= //
    // Packs everything M (and beyond) needs:
    //   RegFileWenE(1), WBSrcE(2), MemWenE(1) -- control, straight through
    //   ALUResultE(32)  -- becomes the M-stage memory address, AND the
    //                       value forwarded back as ALUResultM above
    //   SrcBE_reg(32)   -- store data (sw uses the RAW forwarded rs2
    //                       value, NOT the ALUSrc-muxed SrcBE -- a
    //                       store's address calc may use the immediate,
    //                       but the data written is always rs2)
    //   rdE(5)          -- destination register, carried for hazard
    //                       unit's rd_m and eventually the WB write addr
    //   pc_plus4E(32)   -- carried forward for jal's WB write-back value
    // Total width: 1+2+1 + 32+32+5+32 = 105 bits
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

    // -- unpack EX/MEM (order must exactly match the packing above) -- //
    // NOTE: this DRIVES the `ALUResultM` wire already declared up in
    // EX (used there for forwarding) -- not a re-declaration.
    logic RegFileWenM, MemWenM;
    logic [1:0] WBSrcM;
    logic [31:0] WriteDataM, pc_plus4M;
    logic [4:0] rdM;
    assign {
        RegFileWenM, WBSrcM, MemWenM, ALUResultM, WriteDataM, rdM, pc_plus4M
    } = ex_mem_out;

    // -- Data memory access -- //
    // req_valid: only issue a real memory request for actual loads/
    // stores (MemWenM=1 for sw, WBSrcM==01 for lw) -- avoids
    // unnecessary cache/BRAM traffic for ALU-only instructions.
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
    // Packs everything W needs:
    //   RegFileWenM(1), WBSrcM(2)  -- control, straight through
    //   ALUResultM(32)  -- one of W's mux inputs (ResultSrc==00)
    //   dataM(32)       -- the other mux input for loads (ResultSrc==01)
    //   rdM(5)          -- destination register (becomes the actual
    //                       Register_file write address in W)
    //   pc_plus4M(32)   -- jal's write-back value (ResultSrc==10)
    // Total width: 1+2 + 32*3 + 5 = 104 bits
    localparam MEM_WB_WIDTH = 3 + 32*3 + 5;

    logic [MEM_WB_WIDTH-1:0] mem_wb_data, mem_wb_out;
    assign mem_wb_data = {
        RegFileWenM, WBSrcM, ALUResultM, dataM, rdM, pc_plus4M
    };

    // NOTE: W never stalls (it's the final stage, nothing behind it to
    // protect from overrun) -- enable is tied permanently to 0 (always
    // load, per Register's active-low convention). Only flush_w exists
    // in pipeline_hazard_handler's output list; there is no stall_w.
    logic flush_w;
    Register #(.Size(MEM_WB_WIDTH)) mem_wb_reg (
        .clk(clk),
        .flush(flush_w),
        .enable(1'b0),
        .data(mem_wb_data),
        .out(mem_wb_out)
    );

    // ================= Writeback (W) ================= //

    // -- unpack MEM/WB (order must exactly match the packing above) -- //
    // NOTE: this DRIVES `rdW` (already declared back in Decode, as
    // Register_file's write-address input) -- not a re-declaration.
    logic RegFileWenW;
    logic [1:0] WBSrcW;
    logic [31:0] ALUResultW, dataW, pc_plus4W;
    assign {
        RegFileWenW, WBSrcW, ALUResultW, dataW, rdW, pc_plus4W
    } = mem_wb_out;

    // -- 3-way write-back mux -- //
    // NOTE: this DRIVES `ResultW` (already declared back in EX, as one
    // of the forwarding sources) -- not a re-declaration.
    always_comb begin
        case (WBSrcW)
            2'b01:   ResultW = dataW;      // lw
            2'b10:   ResultW = pc_plus4W;  // jal
            default: ResultW = ALUResultW; // everything else
        endcase
    end

    // -- drive Register_file's write side (wenW/wdataW already
    // declared back in Decode) -- //
    assign wenW   = RegFileWenW;
    assign wdataW = ResultW;

    // ================= Hazard Unit ================= //
    // Wired last since it needs signals from every stage. Connects to
    // all the stall/flush/forward placeholders declared throughout
    // (stall_f/stall_d/flush_d/stall_e/flush_e/forwardAE/forwardBE/
    // stall_m/branch_stall) plus flush_w (new declaration below, since
    // W's Register no longer needs a stall_w -- see NOTE above
    // mem_wb_reg).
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
        .flush_w(flush_w),
        .branch_stall(branch_stall)
    );

endmodule
