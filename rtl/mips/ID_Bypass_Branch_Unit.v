// =============================================================================
// ID_Bypass_Branch_Unit.v
// Instruction Decode (ID) Stage Bypass, Branch/Jump Target & Pre-Decode Unit
// Handles:
//   - WB-to-ID Register File forwarding (including mfc0 $k0/$k1 EPC bypass)
//   - MEM-to-ID forwarding for early branch/JR resolution
//   - Branch & Jump target address calculation
//   - Register source usage pre-decoding (uses_rsD, uses_rtD) for Hazard_Unit
// =============================================================================

module ID_Bypass_Branch_Unit (
    input  wire [31:0] InstrD,
    input  wire [31:0] PCPlus4D,
    input  wire [31:0] SignImmD,

    // Raw Register File outputs
    input  wire [31:0] ReadData1D_raw,
    input  wire [31:0] ReadData2D_raw,

    // Forwarding from WB stage
    input  wire        RegWriteW,
    input  wire [4:0]  WriteRegW,
    input  wire [2:0]  MemToRegW,
    input  wire [31:0] ResultW,

    // Forwarding from MEM stage
    input  wire [31:0] ALUOutM,
    input  wire [4:0]  WriteRegM,
    input  wire [2:0]  MemToRegM,
    input  wire        ForwardAD,
    input  wire        ForwardBD,

    // Control & Stall signals
    input  wire        BranchD,
    input  wire [1:0]  JumpD,
    input  wire        StallD,

    // Bypassed Register Outputs (to ID/EX)
    output wire [31:0] ReadData1D,
    output wire [31:0] ReadData2D,

    // Branch / Jump Resolution Outputs
    output wire [31:0] rs_for_branch,
    output wire        branch_zero,
    output wire [31:0] branch_write_target,
    output wire [31:0] jump_write_target,
    output wire        branch_write_enable,
    output wire        jump_write_enable,
    output wire        jr_sel,

    // Pre-decoded Hazard & RegisterFile control flags
    output wire        is_mfc0_W,
    output wire        uses_rsD,
    output wire        uses_rtD
);

    wire [5:0] opD    = InstrD[31:26];
    wire [4:0] rsD    = InstrD[25:21];
    wire [4:0] rtD    = InstrD[20:16];
    wire [5:0] functD = InstrD[5:0];

    // -------------------------------------------------------------------------
    // 1. WB-to-ID Register File Bypass (including mfc0 EPC forwarding)
    // -------------------------------------------------------------------------
    assign is_mfc0_W = (MemToRegW == 3'b101);
    wire is_mfc0_epc_W     = is_mfc0_W && (WriteRegW == 5'd14);
    wire is_forward_mfc0_1 = RegWriteW && is_mfc0_epc_W && (rsD == 5'd30 || rsD == 5'd26);
    wire is_forward_mfc0_2 = RegWriteW && is_mfc0_epc_W && (rtD == 5'd30 || rtD == 5'd26);

    assign ReadData1D = (RegWriteW && (WriteRegW != 5'b0) && (WriteRegW == rsD)) ? ResultW :
                        (is_forward_mfc0_1 ? ResultW : ReadData1D_raw);
    assign ReadData2D = (RegWriteW && (WriteRegW != 5'b0) && (WriteRegW == rtD)) ? ResultW :
                        (is_forward_mfc0_2 ? ResultW : ReadData2D_raw);

    // -------------------------------------------------------------------------
    // 2. MEM-to-ID Forwarding for Early Branch & JR Comparison
    // -------------------------------------------------------------------------
    wire is_mfc0_epc_M   = (MemToRegM == 3'b101) && (WriteRegM == 5'd14);
    wire forward_mfc0_jr = is_mfc0_epc_M && (rsD == 5'd30 || rsD == 5'd26 || rsD == 5'd14);

    assign rs_for_branch      = (ForwardAD || forward_mfc0_jr) ? ALUOutM : ReadData1D;
    wire [31:0] rt_for_branch = ForwardBD ? ALUOutM : ReadData2D;
    assign branch_zero        = (rs_for_branch == rt_for_branch);

    // -------------------------------------------------------------------------
    // 3. Branch & Jump Target Calculations and Control Enables
    // -------------------------------------------------------------------------
    assign branch_write_target = PCPlus4D + (SignImmD << 2);
    assign jump_write_target   = {PCPlus4D[31:28], InstrD[25:0], 2'b00};
    assign branch_write_enable = BranchD && !StallD;
    assign jump_write_enable   = (JumpD == 2'b01) && !StallD;
    assign jr_sel              = (JumpD == 2'b10) && !StallD;

    // -------------------------------------------------------------------------
    // 4. Register Source Usage Decoder for Hazard Detection
    // -------------------------------------------------------------------------
    assign uses_rsD = !(
        (opD == 6'b000010) || // j
        (opD == 6'b000011) || // jal
        (opD == 6'b001111) || // lui
        (opD == 6'b000000 && (functD == 6'b000000 || functD == 6'b000010 || functD == 6'b000011)) || // sll, srl, sra
        (opD == 6'b000000 && (functD == 6'b010000 || functD == 6'b010010)) // mfhi, mflo
    );

    assign uses_rtD = (
        (opD == 6'b000000 && !(
            functD == 6'b001000 || // jr
            functD == 6'b001001 || // jalr
            functD == 6'b010000 || // mfhi
            functD == 6'b010001 || // mthi
            functD == 6'b010010 || // mflo
            functD == 6'b010011    // mtlo
        )) ||
        (opD == 6'b011100) || // mul
        (opD == 6'b101011) || // sw
        (opD == 6'b101000) || // sb
        (opD == 6'b101001) || // sh
        (opD == 6'b000100) || // beq
        (opD == 6'b000101)    // bne
    );

endmodule
