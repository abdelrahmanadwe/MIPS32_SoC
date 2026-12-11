// =============================================================================
// EX_Result_Unit.v
// Execute (EX) Stage Result Multiplexing, HI/LO Input Routing &
// Destination Register Selection
// =============================================================================

module EX_Result_Unit (
    input  wire [31:0] InstrE,
    input  wire [63:0] ALUResult64E,
    input  wire [31:0] SrcAE_forwarded,
    input  wire [31:0] PCPlus4E,
    input  wire [31:0] HI,
    input  wire [31:0] LO,
    input  wire [31:0] cp0_read_dataE,

    input  wire [1:0]  HILOSrcE,
    input  wire [2:0]  MemToRegE,
    input  wire [1:0]  RegDstE,
    input  wire [4:0]  RtE,
    input  wire [4:0]  RdE,

    // Outputs to HILO_Regs, Coprocessor0, EX/MEM
    output wire [31:0] hi_in_E,
    output wire [31:0] lo_in_E,
    output wire        alt_cause_E,
    output reg  [31:0] ALUOutFinalE,
    output wire [4:0]  WriteRegE
);

    // HI / LO Data Input Selection (MUL, DIV, MTHI/MTLO)
    wire [31:0] hi_from_alu = ALUResult64E[63:32];
    wire [31:0] lo_from_alu = ALUResult64E[31:0];

    assign hi_in_E = (HILOSrcE == 2'b00 || HILOSrcE == 2'b01) ? hi_from_alu : SrcAE_forwarded;
    assign lo_in_E = (HILOSrcE == 2'b00 || HILOSrcE == 2'b01) ? lo_from_alu : SrcAE_forwarded;

    // Coprocessor0 alternate Cause encoding detect
    assign alt_cause_E = (InstrE[15:8] == 8'h0D);

    // Unified EX Result Multiplexer (ALU / JAL / MFHI / MFLO / MFC0)
    always @(*) begin
        case (MemToRegE)
            3'b010:  ALUOutFinalE = PCPlus4E;            // jal, jalr
            3'b011:  ALUOutFinalE = HI;                  // mfhi
            3'b100:  ALUOutFinalE = LO;                  // mflo
            3'b101:  ALUOutFinalE = cp0_read_dataE;      // mfc0
            default: ALUOutFinalE = ALUResult64E[31:0];  // Standard ALU / mul / shift
        endcase
    end

    // Destination Register Selection (Rt, Rd, or $ra=$31)
    assign WriteRegE = (RegDstE == 2'b10) ? 5'd31 :
                       (RegDstE == 2'b01) ? RdE :
                       RtE;

endmodule
