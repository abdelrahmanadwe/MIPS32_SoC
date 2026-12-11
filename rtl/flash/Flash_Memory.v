// =============================================================================
// Flash_Memory.v
// AHB-Lite Compliant Read-Only Instruction Flash Memory Slave
// Connects to the Processor's Instruction Bus (I-Bus) in a Harvard Architecture.
// Supports Text Section (START_ADDR - END_ADDR) and Exception Handler Section
// (EXCEP_START_ADDR, 4KB). Zero-wait-state synchronous read (Address Phase ->
// Data Phase) matching AHB-Lite protocol.
// =============================================================================

module Flash_Memory #(
    parameter START_ADDR       = 32'h0000_0000,
    parameter END_ADDR         = 32'h0000_0FFF,
    parameter EXCEP_MEM_FILE   = "Tests/test8/Test8_Exception.excep.mem",
    parameter EXCEP_START_ADDR = 32'h0000_8180
)(
    // AHB-Lite Slave Interface (Instruction Bus)
    input  wire        HCLK,
    input  wire        HRESETn,
    input  wire        HSEL,
    input  wire        HREADY,
    input  wire [1:0]  HTRANS,
    input  wire [2:0]  HSIZE,
    input  wire        HWRITE,
    input  wire [31:0] HADDR,

    output wire        HREADYOUT,
    output wire        HRESP,
    output wire [31:0] HRDATA
);

    localparam MEM_SIZE_BYTES = END_ADDR - START_ADDR + 1;
    localparam EXCEP_MEM_SIZE = 4096; // 4KB Reserved Memory for Exception Handler

    // Flash ROM arrays (byte-addressed to match $readmemh .mem format)
    reg [7:0] memory       [0:MEM_SIZE_BYTES-1];
    reg [7:0] excep_memory [0:EXCEP_MEM_SIZE-1];

    integer j;
    initial begin
        for (j = 0; j < EXCEP_MEM_SIZE; j = j + 1) begin
            excep_memory[j] = 8'b0;
        end
        $readmemh(EXCEP_MEM_FILE, excep_memory);
    end

    // =========================================================================
    // Address Phase Decoding
    // During reset (!HRESETn), pre-fetch START_ADDR (0x0000_0000) so the first
    // instruction is available immediately when reset is deasserted.
    // =========================================================================
    wire [31:0] eff_addr = (!HRESETn) ? START_ADDR : HADDR;

    wire is_rsvd_in       = eff_addr[15];
    wire in_range_in      = (eff_addr >= START_ADDR && eff_addr <= END_ADDR);
    wire [31:0] byte_addr = in_range_in ? (eff_addr - START_ADDR) : 32'b0;

    wire in_excep_in            = (eff_addr >= EXCEP_START_ADDR);
    wire [31:0] excep_byte_addr = in_excep_in ? (eff_addr - EXCEP_START_ADDR) : 32'b0;
    wire in_excep_valid         = in_excep_in && ((excep_byte_addr + 3) < EXCEP_MEM_SIZE);

    // =========================================================================
    // Synchronous Flash Read (Address Phase -> Data Phase)
    // =========================================================================
    reg [31:0] text_dout;
    reg [31:0] excep_dout;
    reg        is_rsvd_reg;
    reg        active_reg;

    always @(posedge HCLK) begin
        if (!HRESETn) begin
            active_reg  <= 1'b1;
            is_rsvd_reg <= 1'b0;
            text_dout   <= {memory[3], memory[2], memory[1], memory[0]};
            excep_dout  <= 32'b0;
        end else if (HREADY) begin
            active_reg <= HSEL && HTRANS[1];
            if (HSEL && HTRANS[1]) begin
                is_rsvd_reg <= is_rsvd_in;
                text_dout   <= in_range_in ?
                               {memory[byte_addr+3], memory[byte_addr+2], memory[byte_addr+1], memory[byte_addr]} :
                               32'b0;
                excep_dout  <= in_excep_valid ?
                               {excep_memory[excep_byte_addr+3], excep_memory[excep_byte_addr+2], excep_memory[excep_byte_addr+1], excep_memory[excep_byte_addr]} :
                               32'b0;
            end
        end
    end

    // =========================================================================
    // Data Phase Outputs
    // =========================================================================
    assign HRDATA    = active_reg ? (is_rsvd_reg ? excep_dout : text_dout) : 32'b0;
    assign HREADYOUT = 1'b1;
    assign HRESP     = 1'b0; // OKAY

endmodule
