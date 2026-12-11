// =============================================================================
// IF_NextPC_Unit.v
// Instruction Fetch Next-PC Selection & AHB-Lite Instruction Bus Master Adapter
// Selects the next PC from PC+4, Branch Predictor, Misprediction Recovery,
// JR target, Exception Vector, or Stall Hold, and drives I-Bus master signals.
// =============================================================================

module IF_NextPC_Unit (
    input  wire        reset,
    input  wire [31:0] PCF,
    input  wire [31:0] PCPlus4F,

    // Branch Predictor & Misprediction Recovery
    input  wire        branch_pred_sel,
    input  wire [31:0] branch_pred_target,
    input  wire        mispred_sel,
    input  wire [31:0] mispred_correct_target,

    // Jump Register (JR / JALR)
    input  wire        jr_sel,
    input  wire [31:0] rs_for_branch,

    // Exception & Stall Control
    input  wire        exception_active,
    input  wire        StallF,
    input  wire        hw_int_pending,

    // Next PC to ProgramCounter register
    output wire [31:0] PCInput,

    // AHB-Lite Instruction Bus (I-Bus) Master Interface
    output wire [31:0] IBus_HADDR,
    output wire [1:0]  IBus_HTRANS,
    output wire [2:0]  IBus_HSIZE,
    output wire        IBus_HWRITE
);

    localparam EXCEP_VECTOR_ADDR = 32'h0000_8180;

    wire [31:0] pred_or_seq_pc   = branch_pred_sel ? branch_pred_target : PCPlus4F;
    wire [31:0] resolved_pc      = mispred_sel     ? mispred_correct_target : pred_or_seq_pc;
    wire [31:0] pc_next          = jr_sel          ? rs_for_branch : resolved_pc;

    assign PCInput = exception_active            ? EXCEP_VECTOR_ADDR :
                     (StallF || hw_int_pending)  ? PCF : pc_next;

    // AHB-Lite I-Bus Address Phase driven by PCInput for zero-wait-state fetch
    assign IBus_HADDR  = reset ? PCInput : 32'h0000_0000;
    assign IBus_HTRANS = reset ? 2'b10 : 2'b00; // NONSEQ when active, IDLE on reset
    assign IBus_HSIZE  = 3'b010;               // 32-bit Word
    assign IBus_HWRITE = 1'b0;                 // Read-only Flash access

endmodule
