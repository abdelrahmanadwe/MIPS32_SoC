// =============================================================================
// Pipelined_MIPS_Microprocessor.v
// Structural Top-Level 5-Stage Pipelined MIPS Processor Core
// Stages: IF -> ID -> EX -> MEM -> WB
// Features:
//   - Dual Harvard Bus Interfaces (AHB-Lite I-Bus & MEM-stage System Bus)
//   - 2-Bit Dynamic Branch Predictor with Early ID-Stage Resolution
//   - Hazard Detection & Full Data Forwarding (EX/MEM/WB)
//   - Coprocessor 0 (CP0) Exception & Hardware Interrupt Support
// =============================================================================

module Pipelined_MIPS_Microprocessor (
    input  wire        reset,
    input  wire        clock,
    input  wire        hardware_interrupt,

    // Instruction Bus (I-Bus / AHB-Lite Master Interface from IF stage)
    output wire [31:0] IBus_HADDR,
    output wire [1:0]  IBus_HTRANS,
    output wire [2:0]  IBus_HSIZE,
    output wire        IBus_HWRITE,
    input  wire [31:0] IBus_HRDATA,
    input  wire        IBus_HREADY,
    input  wire        IBus_HRESP,

    // System Bus (D-Bus / MEM stage outputs to AHB Decoder)
    output wire [31:0] MemAddrM,
    output wire [31:0] MemWriteDataM,
    output wire        MemWriteM_out,
    output wire        MemReadM_out,
    output wire [1:0]  MemSizeM_out,
    output wire        MemUnsignedM_out,

    // System Bus read data from Slave MUX (into WB stage)
    input  wire [31:0] MemReadDataW
);

    // =========================================================================
    // Inter-Stage & Control Wires
    // =========================================================================
    // IF Stage Wires
    wire [31:0] PCInput, PCF, PCPlus4F;
    wire [31:0] InstrF = IBus_HRDATA;

    // ID Stage Wires
    wire [31:0] PCD, PCPlus4D, InstrD;
    wire [31:0] ReadData1D_raw, ReadData2D_raw, ReadData1D, ReadData2D, SignImmD;
    wire [1:0]  RegDstD, JumpD, MemSizeD, ExtOpD, HILOSrcD;
    wire [2:0]  MemToRegD;
    wire [3:0]  ALUControlD;
    wire        ALUSrcD, RegWriteD, MemWriteD, BranchD, BneD;
    wire        is_signedD, MemUnsignedD, hi_writeD, lo_writeD;
    wire        cp0_writeD, is_syscallD, is_breakD, is_undefinedD;
    wire [31:0] rs_for_branch, branch_write_target, jump_write_target;
    wire        branch_zero, branch_taken_D, branch_write_enable, jump_write_enable, jr_sel;
    wire        uses_rsD, uses_rtD, is_mfc0_W;

    // EX Stage Wires
    wire        RegWriteE, MemWriteE, BranchE, ALUSrcE, is_signedE, MemUnsignedE;
    wire        hi_writeE, lo_writeE, cp0_writeE;
    wire        RegWriteE_eff, MemWriteE_eff, hi_writeE_eff, lo_writeE_eff, cp0_writeE_eff;
    wire [1:0]  RegDstE, JumpE, MemSizeE, HILOSrcE;
    wire [2:0]  MemToRegE;
    wire [3:0]  ALUControlE;
    wire [31:0] ReadData1E, ReadData2E, SignImmE, PCPlus4E, PCE, InstrE;
    wire [4:0]  RsE, RtE, RdE, shamtE, WriteRegE;
    wire [31:0] SrcAE_forwarded, WriteDataE_forwarded, SrcBE_final;
    wire [63:0] ALUResult64E;
    wire        zeroE, overflowE, divide_by_zeroE, alt_cause_E;
    wire [31:0] hi_in_E, lo_in_E, HI, LO, cp0_read_dataE, Cause_out, EPC_out;
    wire [31:0] ALUOutFinalE;

    // MEM Stage Wires
    wire        RegWriteM, MemWriteM, MemUnsignedM;
    wire [2:0]  MemToRegM;
    wire [1:0]  MemSizeM;
    wire [31:0] ALUOutM, WriteDataM, PCPlus4M, PCM;
    wire [4:0]  WriteRegM;

    // WB Stage Wires
    wire        RegWriteW;
    wire [2:0]  MemToRegW;
    wire [31:0] ALUOutW, ReadDataW_unused, PCPlus4W, PCW, ResultW;
    wire [4:0]  WriteRegW;

    // Hazard, Branch Predictor & Exception Wires
    wire [1:0]  ForwardAE, ForwardBE;
    wire        ForwardAD, ForwardBD;
    wire        StallF, StallD, FlushE, FlushD;
    wire        branch_pred_sel, mispred_sel;
    wire [31:0] branch_pred_target, mispred_correct_target;
    wire        hw_int_pending, if_id_flush, id_ex_flush;
    wire        exception_active;
    wire [31:0] exception_cause, exception_epc;

    // =========================================================================
    // Stage 1: Instruction Fetch (IF)
    // =========================================================================
    IF_NextPC_Unit next_pc_unit (
        .reset(reset),
        .PCF(PCF),
        .PCPlus4F(PCPlus4F),
        .branch_pred_sel(branch_pred_sel),
        .branch_pred_target(branch_pred_target),
        .mispred_sel(mispred_sel),
        .mispred_correct_target(mispred_correct_target),
        .jr_sel(jr_sel),
        .rs_for_branch(rs_for_branch),
        .exception_active(exception_active),
        .StallF(StallF),
        .hw_int_pending(hw_int_pending),
        .PCInput(PCInput),
        .IBus_HADDR(IBus_HADDR),
        .IBus_HTRANS(IBus_HTRANS),
        .IBus_HSIZE(IBus_HSIZE),
        .IBus_HWRITE(IBus_HWRITE)
    );

    ProgramCounter pc (
        .ProgramCounterOut(PCF),
        .ProgramCounterIn(PCInput),
        .clock(clock),
        .reset(reset)
    );

    Adder_32_bits add4_inst (
        .out(PCPlus4F),
        .in1(PCF),
        .in2(32'd4)
    );

    // -------------------------------------------------------------------------
    // IF / ID Pipeline Register
    // -------------------------------------------------------------------------
    IF_ID_reg if_id_inst (
        .clock(clock),
        .reset(reset),
        .en(!StallD),
        .flush(if_id_flush),
        .PCF(PCF),
        .PCPlus4F(PCPlus4F),
        .InstrF(InstrF),
        .PCD(PCD),
        .PCPlus4D(PCPlus4D),
        .InstrD(InstrD)
    );

    // =========================================================================
    // Stage 2: Instruction Decode (ID)
    // =========================================================================
    ControlUnit controlunit (
        .RegDst(RegDstD),
        .ALUSrc(ALUSrcD),
        .MemToReg(MemToRegD),
        .RegWrite(RegWriteD),
        .MemWrite(MemWriteD),
        .Branch(BranchD),
        .Jump(JumpD),
        .ALUControl(ALUControlD),
        .is_signed(is_signedD),
        .MemSize(MemSizeD),
        .MemUnsigned(MemUnsignedD),
        .ExtOp(ExtOpD),
        .Bne(BneD),
        .hi_write(hi_writeD),
        .lo_write(lo_writeD),
        .HILOSrc(HILOSrcD),
        .cp0_write(cp0_writeD),
        .is_syscall(is_syscallD),
        .is_break(is_breakD),
        .is_undefined(is_undefinedD),
        .opcode(InstrD[31:26]),
        .funct(InstrD[5:0]),
        .rs(InstrD[25:21])
    );

    RegisterFile registers (
        .ReadData1(ReadData1D_raw),
        .ReadData2(ReadData2D_raw),
        .Clock(clock),
        .reset(reset),
        .RegWrite(RegWriteW),
        .Address1Read(InstrD[25:21]),
        .Address2Read(InstrD[20:16]),
        .Address3Write(WriteRegW),
        .WriteData(ResultW),
        .is_mfc0(is_mfc0_W)
    );

    Sign_Extand sign_extand (
        .out(SignImmD),
        .in(InstrD[15:0]),
        .ExtOp(ExtOpD)
    );

    ID_Bypass_Branch_Unit id_bypass_branch (
        .InstrD(InstrD),
        .PCPlus4D(PCPlus4D),
        .SignImmD(SignImmD),
        .ReadData1D_raw(ReadData1D_raw),
        .ReadData2D_raw(ReadData2D_raw),
        .RegWriteW(RegWriteW),
        .WriteRegW(WriteRegW),
        .MemToRegW(MemToRegW),
        .ResultW(ResultW),
        .ALUOutM(ALUOutM),
        .WriteRegM(WriteRegM),
        .MemToRegM(MemToRegM),
        .ForwardAD(ForwardAD),
        .ForwardBD(ForwardBD),
        .BranchD(BranchD),
        .JumpD(JumpD),
        .StallD(StallD),
        .ReadData1D(ReadData1D),
        .ReadData2D(ReadData2D),
        .rs_for_branch(rs_for_branch),
        .branch_zero(branch_zero),
        .branch_write_target(branch_write_target),
        .jump_write_target(jump_write_target),
        .branch_write_enable(branch_write_enable),
        .jump_write_enable(jump_write_enable),
        .jr_sel(jr_sel),
        .is_mfc0_W(is_mfc0_W),
        .uses_rsD(uses_rsD),
        .uses_rtD(uses_rtD)
    );

    Branch_Unit branch_comparison_inst (
        .opcode(InstrD[31:26]),
        .rt(InstrD[20:16]),
        .rs_value(rs_for_branch),
        .zero(branch_zero),
        .Branch(BranchD),
        .branch_taken(branch_taken_D)
    );

    Branch_Predictor #(
        .TABLE_ENTRIES(1024)
    ) bp_inst (
        .clk(clock),
        .reset(reset),
        .stall(StallD),
        .read_addr(PCF),
        .branch_pred_target(branch_pred_target),
        .branch_pred_sel(branch_pred_sel),
        .write_address(PCPlus4D),
        .branch_write_enable(branch_write_enable),
        .branch_taken(branch_taken_D),
        .branch_write_target(branch_write_target),
        .jump_write_enable(jump_write_enable),
        .jump_write_target(jump_write_target),
        .mispred_correct_target(mispred_correct_target),
        .mispred_sel(mispred_sel)
    );

    // -------------------------------------------------------------------------
    // ID / EX Pipeline Register
    // -------------------------------------------------------------------------
    ID_EX_reg id_ex_inst (
        .clock(clock),
        .reset(reset),
        .flush(id_ex_flush),

        .RegWriteD(RegWriteD),
        .MemToRegD(MemToRegD),
        .MemWriteD(MemWriteD),
        .BranchD(BranchD),
        .ALUSrcD(ALUSrcD),
        .RegDstD(RegDstD),
        .JumpD(JumpD),
        .ALUControlD(ALUControlD),
        .is_signedD(is_signedD),
        .MemSizeD(MemSizeD),
        .MemUnsignedD(MemUnsignedD),
        .hi_writeD(hi_writeD),
        .lo_writeD(lo_writeD),
        .HILOSrcD(HILOSrcD),
        .cp0_writeD(cp0_writeD),

        .ReadData1D(ReadData1D),
        .ReadData2D(ReadData2D),
        .SignImmD(SignImmD),
        .RsD(InstrD[25:21]),
        .RtD(InstrD[20:16]),
        .RdD(InstrD[15:11]),
        .shamtD(InstrD[10:6]),
        .PCPlus4D(PCPlus4D),
        .PCD(PCD),
        .InstrD(InstrD),

        .RegWriteE(RegWriteE),
        .MemToRegE(MemToRegE),
        .MemWriteE(MemWriteE),
        .BranchE(BranchE),
        .ALUSrcE(ALUSrcE),
        .RegDstE(RegDstE),
        .JumpE(JumpE),
        .ALUControlE(ALUControlE),
        .is_signedE(is_signedE),
        .MemSizeE(MemSizeE),
        .MemUnsignedE(MemUnsignedE),
        .hi_writeE(hi_writeE),
        .lo_writeE(lo_writeE),
        .HILOSrcE(HILOSrcE),
        .cp0_writeE(cp0_writeE),

        .ReadData1E(ReadData1E),
        .ReadData2E(ReadData2E),
        .SignImmE(SignImmE),
        .RsE(RsE),
        .RtE(RtE),
        .RdE(RdE),
        .shamtE(shamtE),
        .PCPlus4E(PCPlus4E),
        .PCE(PCE),
        .InstrE(InstrE)
    );

    // =========================================================================
    // Stage 3: Execute (EX)
    // =========================================================================
    mux_3x1 #(.N(32)) forward_a_mux (
        .MuxOut(SrcAE_forwarded),
        .MuxIn1(ReadData1E),
        .MuxIn2(ResultW),
        .MuxIn3(ALUOutM),
        .sel(ForwardAE)
    );

    mux_3x1 #(.N(32)) forward_b_mux (
        .MuxOut(WriteDataE_forwarded),
        .MuxIn1(ReadData2E),
        .MuxIn2(ResultW),
        .MuxIn3(ALUOutM),
        .sel(ForwardBE)
    );

    mux_2x1 #(.N(32)) alu_src_b_mux (
        .MuxOut(SrcBE_final),
        .MuxIn1(WriteDataE_forwarded),
        .MuxIn2(SignImmE),
        .sel(ALUSrcE)
    );

    ALU_32_bits ALU (
        .ALUResult(ALUResult64E),
        .Zero(zeroE),
        .Overflow(overflowE),
        .divide_by_zero(divide_by_zeroE),
        .SrcA(SrcAE_forwarded),
        .SrcB(SrcBE_final),
        .ALUControl(ALUControlE),
        .is_signed(is_signedE),
        .shamt(shamtE)
    );

    HILO_Regs hilo_regs_inst (
        .HI(HI),
        .LO(LO),
        .hi_in(hi_in_E),
        .lo_in(lo_in_E),
        .hi_write(hi_writeE_eff),
        .lo_write(lo_writeE_eff),
        .clock(clock),
        .reset(reset)
    );

    Coprocessor0 cp0_inst (
        .clock(clock),
        .reset(reset),
        .reg_addr(RdE),
        .alt_cause(alt_cause_E),
        .cp0_write_en(cp0_writeE_eff),
        .cp0_write_data(WriteDataE_forwarded),
        .cp0_read_data(cp0_read_dataE),
        .exception_trigger(exception_active),
        .exception_cause(exception_cause),
        .exception_epc(exception_epc),
        .Cause_out(Cause_out),
        .EPC_out(EPC_out)
    );

    EX_Result_Unit ex_result_unit (
        .InstrE(InstrE),
        .ALUResult64E(ALUResult64E),
        .SrcAE_forwarded(SrcAE_forwarded),
        .PCPlus4E(PCPlus4E),
        .HI(HI),
        .LO(LO),
        .cp0_read_dataE(cp0_read_dataE),
        .HILOSrcE(HILOSrcE),
        .MemToRegE(MemToRegE),
        .RegDstE(RegDstE),
        .RtE(RtE),
        .RdE(RdE),
        .hi_in_E(hi_in_E),
        .lo_in_E(lo_in_E),
        .alt_cause_E(alt_cause_E),
        .ALUOutFinalE(ALUOutFinalE),
        .WriteRegE(WriteRegE)
    );

    // -------------------------------------------------------------------------
    // EX / MEM Pipeline Register
    // -------------------------------------------------------------------------
    EX_MEM_reg ex_mem_inst (
        .clock(clock),
        .reset(reset),

        .RegWriteE(RegWriteE_eff),
        .MemToRegE(MemToRegE),
        .MemWriteE(MemWriteE_eff),
        .MemSizeE(MemSizeE),
        .MemUnsignedE(MemUnsignedE),

        .ALUOutE(ALUOutFinalE),
        .WriteDataE(WriteDataE_forwarded),
        .WriteRegE(WriteRegE),
        .PCPlus4E(PCPlus4E),
        .PCE(PCE),

        .RegWriteM(RegWriteM),
        .MemToRegM(MemToRegM),
        .MemWriteM(MemWriteM),
        .MemSizeM(MemSizeM),
        .MemUnsignedM(MemUnsignedM),

        .ALUOutM(ALUOutM),
        .WriteDataM(WriteDataM),
        .WriteRegM(WriteRegM),
        .PCPlus4M(PCPlus4M),
        .PCM(PCM)
    );

    // =========================================================================
    // Stage 4: Memory Access (MEM) -> System Bus Interface
    // =========================================================================
    assign MemAddrM         = ALUOutM;
    assign MemWriteDataM    = WriteDataM;
    assign MemWriteM_out    = MemWriteM;
    assign MemReadM_out     = (MemToRegM == 3'b001);
    assign MemSizeM_out     = MemSizeM;
    assign MemUnsignedM_out = MemUnsignedM;

    // -------------------------------------------------------------------------
    // MEM / WB Pipeline Register
    // -------------------------------------------------------------------------
    MEM_WB_reg mem_wb_inst (
        .clock(clock),
        .reset(reset),

        .RegWriteM(RegWriteM),
        .MemToRegM(MemToRegM),

        .ALUOutM(ALUOutM),
        .ReadDataM(32'b0),
        .WriteRegM(WriteRegM),
        .PCPlus4M(PCPlus4M),
        .PCM(PCM),

        .RegWriteW(RegWriteW),
        .MemToRegW(MemToRegW),

        .ALUOutW(ALUOutW),
        .ReadDataW(ReadDataW_unused),
        .WriteRegW(WriteRegW),
        .PCPlus4W(PCPlus4W),
        .PCW(PCW)
    );

    // =========================================================================
    // Stage 5: Writeback (WB)
    // =========================================================================
    mux_2x1 #(.N(32)) wb_result_mux (
        .MuxOut(ResultW),
        .MuxIn1(ALUOutW),
        .MuxIn2(MemReadDataW),
        .sel(MemToRegW == 3'b001)
    );

    // =========================================================================
    // Control Subsystems: Hazard Unit & Exception/Interrupt Unit
    // =========================================================================
    Hazard_Unit hazard_unit_inst (
        .RsE(RsE),
        .RtE(RtE),
        .WriteRegM(WriteRegM),
        .RegWriteM(RegWriteM),
        .WriteRegW(WriteRegW),
        .RegWriteW(RegWriteW),
        .RsD(InstrD[25:21]),
        .RtD(InstrD[20:16]),
        .WriteRegE(WriteRegE),
        .RegWriteE(RegWriteE),
        .MemToRegE(MemToRegE),
        .MemToRegM(MemToRegM),
        .BranchD(BranchD),
        .JumpD(JumpD),
        .uses_rsD(uses_rsD),
        .uses_rtD(uses_rtD),
        .mispred_sel(mispred_sel),
        .jr_sel(jr_sel),
        .ForwardAE(ForwardAE),
        .ForwardBE(ForwardBE),
        .ForwardAD(ForwardAD),
        .ForwardBD(ForwardBD),
        .StallF(StallF),
        .StallD(StallD),
        .FlushE(FlushE),
        .FlushD(FlushD)
    );

    Exception_Interrupt_Unit excep_int_unit (
        .clock(clock),
        .reset(reset),
        .hardware_interrupt(hardware_interrupt),
        .PCF(PCF),
        .InstrD(InstrD),
        .PCPlus4D(PCPlus4D),
        .StallD(StallD),
        .FlushD(FlushD),
        .mispred_sel(mispred_sel),
        .is_syscallD(is_syscallD),
        .is_breakD(is_breakD),
        .is_undefinedD(is_undefinedD),
        .InstrE(InstrE),
        .PCPlus4E(PCPlus4E),
        .overflowE(overflowE),
        .divide_by_zeroE(divide_by_zeroE),
        .FlushE(FlushE),
        .RegWriteE(RegWriteE),
        .MemWriteE(MemWriteE),
        .hi_writeE(hi_writeE),
        .lo_writeE(lo_writeE),
        .cp0_writeE(cp0_writeE),
        .hw_int_pending(hw_int_pending),
        .if_id_flush(if_id_flush),
        .id_ex_flush(id_ex_flush),
        .exception_active(exception_active),
        .exception_cause(exception_cause),
        .exception_epc(exception_epc),
        .RegWriteE_eff(RegWriteE_eff),
        .MemWriteE_eff(MemWriteE_eff),
        .hi_writeE_eff(hi_writeE_eff),
        .lo_writeE_eff(lo_writeE_eff),
        .cp0_writeE_eff(cp0_writeE_eff)
    );

endmodule
