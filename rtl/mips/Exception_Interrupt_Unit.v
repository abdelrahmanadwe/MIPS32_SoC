// =============================================================================
// Exception_Interrupt_Unit.v
// Centralized Exception Detection, Hardware Interrupt Synchronization &
// Pipeline Drain/Flush Arbitration Unit
// Handles:
//   - External hardware_interrupt 2-FF synchronizer & 4-cycle pipeline drain FSM
//   - ID-stage exceptions (syscall, break, undefined instruction)
//   - EX-stage exceptions (arithmetic overflow, divide-by-zero)
//   - Priority arbitration (EX > ID > Hardware Interrupt) -> CP0 interface
//   - Faulting instruction write suppression & IF/ID, ID/EX flush generation
// =============================================================================

module Exception_Interrupt_Unit (
    input  wire        clock,
    input  wire        reset,
    input  wire        hardware_interrupt,

    // IF stage PC (for hw interrupt return address)
    input  wire [31:0] PCF,

    // ID stage exception inputs
    input  wire [31:0] InstrD,
    input  wire [31:0] PCPlus4D,
    input  wire        StallD,
    input  wire        FlushD,
    input  wire        mispred_sel,
    input  wire        is_syscallD,
    input  wire        is_breakD,
    input  wire        is_undefinedD,

    // EX stage exception inputs
    input  wire [31:0] InstrE,
    input  wire [31:0] PCPlus4E,
    input  wire        overflowE,
    input  wire        divide_by_zeroE,

    // Hazard flush inputs
    input  wire        FlushE,

    // Control write enables from ID/EX (to be suppressed on EX fault)
    input  wire        RegWriteE,
    input  wire        MemWriteE,
    input  wire        hi_writeE,
    input  wire        lo_writeE,
    input  wire        cp0_writeE,

    // Outputs to IF / Pipeline Registers
    output reg         hw_int_pending,
    output wire        if_id_flush,
    output wire        id_ex_flush,

    // Outputs to Coprocessor0 & IF_NextPC_Unit
    output wire        exception_active,
    output wire [31:0] exception_cause,
    output wire [31:0] exception_epc,

    // Fault-suppressed EX write enables
    output wire        RegWriteE_eff,
    output wire        MemWriteE_eff,
    output wire        hi_writeE_eff,
    output wire        lo_writeE_eff,
    output wire        cp0_writeE_eff
);

    // =========================================================================
    // 1. Hardware Interrupt Synchronizer & Pipeline Drain FSM
    // =========================================================================
    reg        hw_int_sync_0, hw_int_sync_1;
    reg [2:0]  hw_int_drain_timer;
    reg [31:0] hw_int_return_pc;
    reg        hw_int_trigger;

    always @(posedge clock or negedge reset) begin
        if (!reset) begin
            hw_int_sync_0      <= 1'b0;
            hw_int_sync_1      <= 1'b0;
            hw_int_pending     <= 1'b0;
            hw_int_drain_timer <= 3'd0;
            hw_int_return_pc   <= 32'b0;
            hw_int_trigger     <= 1'b0;
        end else begin
            hw_int_sync_0 <= hardware_interrupt;
            hw_int_sync_1 <= hw_int_sync_0;

            if (hw_int_sync_0 && !hw_int_sync_1 && !hw_int_pending && !hw_int_trigger) begin
                hw_int_pending     <= 1'b1;
                hw_int_drain_timer <= 3'd4;
                hw_int_return_pc   <= PCF;
            end else if (hw_int_pending) begin
                if (hw_int_drain_timer > 3'd1) begin
                    hw_int_drain_timer <= hw_int_drain_timer - 3'd1;
                end else begin
                    hw_int_pending <= 1'b0;
                    hw_int_trigger <= 1'b1;
                end
            end else begin
                hw_int_trigger <= 1'b0;
            end
        end
    end

    // =========================================================================
    // 2. ID Stage Exception Detection
    // =========================================================================
    wire id_exception = (is_syscallD || is_breakD || is_undefinedD) &&
                        (InstrD != 32'b0) && !StallD && !FlushD && !mispred_sel;

    wire [31:0] id_cause = is_syscallD ? 32'h0000_0020 :
                           is_breakD   ? 32'h0000_0024 :
                                         32'h0000_0028; // is_undefinedD
    wire [31:0] id_epc   = PCPlus4D;

    // =========================================================================
    // 3. EX Stage Exception Detection
    // =========================================================================
    wire is_overflow_instruction = (InstrE[31:26] == 6'b001000) || // addi
                                   (InstrE[31:26] == 6'b000000 && (InstrE[5:0] == 6'b100000 || InstrE[5:0] == 6'b100010)); // add, sub
    wire overflow_exception      = overflowE && is_overflow_instruction;

    wire is_div_instruction       = (InstrE[31:26] == 6'b000000) && (InstrE[5:0] == 6'b011010 || InstrE[5:0] == 6'b011011); // div, divu
    wire divide_by_zero_exception = divide_by_zeroE && is_div_instruction;

    wire ex_exception  = (divide_by_zero_exception || overflow_exception) && (InstrE != 32'b0);
    wire [31:0] ex_cause = divide_by_zero_exception ? 32'h0000_0024 : 32'h0000_0030;
    wire [31:0] ex_epc   = PCPlus4E;

    // =========================================================================
    // 4. Combined Exception Arbitration & Control Outputs
    // =========================================================================
    assign exception_active = ex_exception || id_exception || hw_int_trigger;

    assign exception_cause  = ex_exception ? ex_cause :
                              id_exception ? id_cause :
                                             32'h0000_0000;

    assign exception_epc    = ex_exception ? ex_epc :
                              id_exception ? id_epc :
                                             hw_int_return_pc;

    // Suppress side effects of faulting EX instruction
    assign RegWriteE_eff  = RegWriteE  && !ex_exception;
    assign MemWriteE_eff  = MemWriteE  && !ex_exception;
    assign hi_writeE_eff  = hi_writeE  && !ex_exception;
    assign lo_writeE_eff  = lo_writeE  && !ex_exception;
    assign cp0_writeE_eff = cp0_writeE && !ex_exception;

    // Pipeline Register Flushes
    assign if_id_flush = FlushD || exception_active || hw_int_pending;
    assign id_ex_flush = FlushE || exception_active;

endmodule
