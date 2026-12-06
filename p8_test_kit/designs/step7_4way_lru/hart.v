`default_nettype none
module hart #(
    // After reset, the program counter (PC) should be initialized to this
    // address and start executing instructions from there.
    parameter RESET_ADDR = 32'h00000000
) (
    // Global clock.
    input  wire        i_clk,
    // Synchronous active-high reset.
    input  wire        i_rst,
    // Instruction fetch goes through a read only instruction memory (imem)
    // port. The port accepts a 32-bit address (e.g. from the program counter)
    // per cycle and combinationally returns a 32-bit instruction word. This
    // is not representative of a realistic memory interface; it has been
    // modeled as more similar to a DFF or SRAM to simplify phase 3. In
    // later phases, you will replace this with a more realistic memory.
    //
    // 32-bit read address for the instruction memory. This is expected to be
    // 4 byte aligned - that is, the two LSBs should be zero.
    output wire [31:0] o_imem_raddr,
    input wire i_imem_ready,
    output wire o_imem_ren,
    input wire i_imem_valid,
    // Instruction word fetched from memory, available on the same cycle.
    input  wire [31:0] i_imem_rdata,
    // Data memory accesses go through a separate read/write data memory (dmem)
    // that is shared between read (load) and write (stored). The port accepts
    // a 32-bit address, read or write enable, and mask (explained below) each
    // cycle. Reads are combinational - values are available immediately after
    // updating the address and asserting read enable. Writes occur on (and
    // are visible at) the next clock edge.
    //
    // Read/write address for the data memory. This should be 32-bit aligned
    // (i.e. the two LSB should be zero). See `o_dmem_mask` for how to perform
    // half-word and byte accesses at unaligned addresses.
    output wire [31:0] o_dmem_addr,
    // When asserted, the memory will perform a read at the aligned address
    // specified by `i_addr` and return the 32-bit word at that address
    // immediately (i.e. combinationally). It is illegal to assert this and
    // `o_dmem_wen` on the same cycle.
    output wire        o_dmem_ren,
    // When asserted, the memory will perform a write to the aligned address
    // `o_dmem_addr`. When asserted, the memory will write the bytes in
    // `o_dmem_wdata` (specified by the mask) to memory at the specified
    // address on the next rising clock edge. It is illegal to assert this and
    // `o_dmem_ren` on the same cycle.
    output wire        o_dmem_wen,
    // The 32-bit word to write to memory when `o_dmem_wen` is asserted. When
    // write enable is asserted, the byte lanes specified by the mask will be
    // written to the memory word at the aligned address at the next rising
    // clock edge. The other byte lanes of the word will be unaffected.
    output wire [31:0] o_dmem_wdata,
    // The dmem interface expects word (32 bit) aligned addresses. However,
    // the processor supports byte and half-word loads and stores at unaligned and
    // 16-bit aligned addresses, respectively. To support this, the access
    // mask specifies which bytes within the 32-bit word are actually read
    // from or written to memory.
    //
    // To perform a half-word read at address 0x00001002, align `o_dmem_addr`
    // to 0x00001000, assert `o_dmem_ren`, and set the mask to 0b1100 to
    // indicate that only the upper two bytes should be read. Only the upper
    // two bytes of `i_dmem_rdata` can be assumed to have valid data; to
    // calculate the final value of the `lh[u]` instruction, shift the rdata
    // word right by 16 bits and sign/zero extend as appropriate.
    //
    // To perform a byte write at address 0x00002003, align `o_dmem_addr` to
    // `0x00002000`, assert `o_dmem_wen`, and set the mask to 0b1000 to
    // indicate that only the upper byte should be written. On the next clock
    // cycle, the upper byte of `o_dmem_wdata` will be written to memory, with
    // the other three bytes of the aligned word unaffected. Remember to shift
    // the value of the `sb` instruction left by 24 bits to place it in the
    // appropriate byte lane.
    output wire [ 3:0] o_dmem_mask,
    // The 32-bit word read from data memory. When `o_dmem_ren` is asserted,
    // this will immediately reflect the contents of memory at the specified
    // address, for the bytes enabled by the mask. When read enable is not
    // asserted, or for bytes not set in the mask, the value is undefined.
    input  wire [31:0] i_dmem_rdata,
    input wire i_dmem_ready,
    input wire i_dmem_valid,
	// The output `retire` interface is used to signal to the testbench that
    // the CPU has completed and retired an instruction. A single cycle
    // implementation will assert this every cycle; however, a pipelined
    // implementation that needs to stall (due to internal hazards or waiting
    // on memory accesses) will not assert the signal on cycles where the
    // instruction in the writeback stage is not retiring.
    //
    // Asserted when an instruction is being retired this cycle. If this is
    // not asserted, the other retire signals are ignored and may be left invalid.
    output wire        o_retire_valid,
    // The 32 bit instruction word of the instrution being retired. This
    // should be the unmodified instruction word fetched from instruction
    // memory.
    output wire [31:0] o_retire_inst,
    // Asserted if the instruction produced a trap, due to an illegal
    // instruction, unaligned data memory access, or unaligned instruction
    // address on a taken branch or jump.
    output wire        o_retire_trap,
    // Asserted if the instruction is an `ebreak` instruction used to halt the
    // processor. This is used for debugging and testing purposes to end
    // a program.
    output wire        o_retire_halt,
    // The first register address read by the instruction being retired. If
    // the instruction does not read from a register (like `lui`), this is
    // don't-care -- the grading testbench doesn't look at it in that case.
    output wire [ 4:0] o_retire_rs1_raddr,
    // The second register address read by the instruction being retired. If
    // the instruction does not read from a second register (like `addi`),
    // this is don't-care -- the grading testbench doesn't look at it in that
    // case.
    output wire [ 4:0] o_retire_rs2_raddr,
    // The first source register data read from the register file (in the
    // decode stage) for the instruction being retired. If rs1 is 5'd0, this
    // should also be 32'd0.
    output wire [31:0] o_retire_rs1_rdata,
    // The second source register data read from the register file (in the
    // decode stage) for the instruction being retired. If rs2 is 5'd0, this
    // should also be 32'd0.
    output wire [31:0] o_retire_rs2_rdata,
    // The destination register address written by the instruction being
    // retired. If the instruction does not write to a register (like `sw`),
    // this should be 5'd0.
    output wire [ 4:0] o_retire_rd_waddr,
    // The destination register data written to the register file in the
    // writeback stage by this instruction. If rd is 5'd0, this field is
    // ignored and can be treated as a don't care.
    output wire [31:0] o_retire_rd_wdata,
    // The current program counter of the instruction being retired - i.e.
    // the instruction memory address that the instruction was fetched from.
    output wire [31:0] o_retire_dmem_addr,
    output wire [3:0] o_retire_dmem_mask,
    output wire o_retire_dmem_ren,
    output wire o_retire_dmem_wen,
    output wire [31:0] o_retire_dmem_rdata,
    output wire [31:0] o_retire_dmem_wdata,
    output wire [31:0] o_retire_pc,
    // the next program counter after the instruction is retired. For most
    // instructions, this is `o_retire_pc + 4`, but must be the branch or jump
    // target for *taken* branches and jumps.
    output wire [31:0] o_retire_next_pc

`ifdef RISCV_FORMAL
    ,`RVFI_OUTPUTS,
`endif
);

    // Project 7 instruction-cache integration.
    // Keep the existing multi-cycle processor core unchanged; translate its
    // ready/valid fetch protocol to the cache's request/busy protocol.
    wire [31:0] core_imem_addr;
    wire core_imem_ren;
    wire core_imem_ready;
    wire core_imem_valid;
    wire [31:0] core_imem_rdata;
    wire ic_busy;
    wire [31:0] ic_rdata;
    reg ic_pending;

    // The adapter accepts one fetch at a time. The serialized core already
    // tracks outstanding fetches using fetch_pending.
    assign core_imem_ready = 1'b1;
    wire ic_request = core_imem_ren && !ic_pending;

    cache u_icache (
        .i_clk(i_clk), .i_rst(i_rst),
        .i_mem_ready(i_imem_ready),
        .o_mem_addr(o_imem_raddr),
        .o_mem_ren(o_imem_ren),
        .o_mem_wen(),
        .o_mem_wdata(),
        .i_mem_rdata(i_imem_rdata),
        .i_mem_valid(i_imem_valid),
        .o_busy(ic_busy),
        .i_req_addr(core_imem_addr),
        .i_req_ren(ic_request),
        .i_req_wen(1'b0),
        .i_req_mask(4'b1111),
        .i_req_wdata(32'b0),
        .o_res_rdata(ic_rdata)
    );

    // Deliver cache hits without an extra registered adapter cycle.
    // A pending miss completes when the cache returns to its idle state.
    assign core_imem_valid = !i_rst && !ic_busy && (ic_request || ic_pending);
    assign core_imem_rdata = ic_rdata;

    always @(posedge i_clk) begin
        if (i_rst) begin
            ic_pending <= 1'b0;
        end else if (ic_request && ic_busy) begin
            ic_pending <= 1'b1;
        end else if (ic_pending && !ic_busy) begin
            ic_pending <= 1'b0;
        end
    end

    // Project 7 data-cache integration.
    // The core holds its MEM-stage request (address, mask, data, ren/wen)
    // until it sees core_dmem_valid. This adapter turns that into the cache's
    // single-cycle request + busy protocol, exactly like the I-cache adapter.
    wire [31:0] core_dmem_addr;
    wire [31:0] core_dmem_wdata;
    wire [ 3:0] core_dmem_mask;
    wire core_dmem_ren;
    wire core_dmem_wen;
    wire core_dmem_valid;
    wire dc_busy;
    wire [31:0] dc_rdata;
    reg dc_pending;

    wire dc_ren = core_dmem_ren && !dc_pending;
    wire dc_wen = core_dmem_wen && !dc_pending;

    cache u_dcache (
        .i_clk(i_clk), .i_rst(i_rst),
        .i_mem_ready(i_dmem_ready),
        .o_mem_addr(o_dmem_addr),
        .o_mem_ren(o_dmem_ren),
        .o_mem_wen(o_dmem_wen),
        .o_mem_wdata(o_dmem_wdata),
        .i_mem_rdata(i_dmem_rdata),
        .i_mem_valid(i_dmem_valid),
        .o_busy(dc_busy),
        .i_req_addr(core_dmem_addr),
        .i_req_ren(dc_ren),
        .i_req_wen(dc_wen),
        .i_req_mask(core_dmem_mask),
        .i_req_wdata(core_dmem_wdata),
        .o_res_rdata(dc_rdata)
    );

    // The cache always talks to memory in whole (already merged) words.
    assign o_dmem_mask = 4'b1111;

    // Hits complete in the same cycle; misses complete when busy falls.
    assign core_dmem_valid = !i_rst && !dc_busy &&
                             (dc_ren || dc_wen || dc_pending);

    always @(posedge i_clk) begin
        if (i_rst) begin
            dc_pending <= 1'b0;
        end else if ((dc_ren || dc_wen) && dc_busy) begin
            dc_pending <= 1'b1;
        end else if (dc_pending && !dc_busy) begin
            dc_pending <= 1'b0;
        end
    end

    hart_core #(.RESET_ADDR(RESET_ADDR)) u_core (
        .i_clk(i_clk),
        .i_rst(i_rst),
        .o_imem_raddr(core_imem_addr),
        .i_imem_ready(core_imem_ready),
        .o_imem_ren(core_imem_ren),
        .i_imem_valid(core_imem_valid),
        .i_imem_rdata(core_imem_rdata),
        .o_dmem_addr(core_dmem_addr),
        .o_dmem_ren(core_dmem_ren),
        .o_dmem_wen(core_dmem_wen),
        .o_dmem_wdata(core_dmem_wdata),
        .o_dmem_mask(core_dmem_mask),
        .i_dmem_rdata(dc_rdata),
        .i_dmem_ready(1'b1),
        .i_dmem_valid(core_dmem_valid),
        .o_retire_valid(o_retire_valid),
        .o_retire_inst(o_retire_inst),
        .o_retire_trap(o_retire_trap),
        .o_retire_halt(o_retire_halt),
        .o_retire_rs1_raddr(o_retire_rs1_raddr),
        .o_retire_rs2_raddr(o_retire_rs2_raddr),
        .o_retire_rs1_rdata(o_retire_rs1_rdata),
        .o_retire_rs2_rdata(o_retire_rs2_rdata),
        .o_retire_rd_waddr(o_retire_rd_waddr),
        .o_retire_rd_wdata(o_retire_rd_wdata),
        .o_retire_dmem_addr(o_retire_dmem_addr),
        .o_retire_dmem_mask(o_retire_dmem_mask),
        .o_retire_dmem_ren(o_retire_dmem_ren),
        .o_retire_dmem_wen(o_retire_dmem_wen),
        .o_retire_dmem_rdata(o_retire_dmem_rdata),
        .o_retire_dmem_wdata(o_retire_dmem_wdata),
        .o_retire_pc(o_retire_pc),
        .o_retire_next_pc(o_retire_next_pc)
    );
endmodule

module hart_core #(
    // After reset, the program counter (PC) should be initialized to this
    // address and start executing instructions from there.
    parameter RESET_ADDR = 32'h00000000
) (
    // Global clock.
    input  wire        i_clk,
    // Synchronous active-high reset.
    input  wire        i_rst,
    // Instruction fetch goes through a read only instruction memory (imem)
    // port. The port accepts a 32-bit address (e.g. from the program counter)
    // per cycle and combinationally returns a 32-bit instruction word. This
    // is not representative of a realistic memory interface; it has been
    // modeled as more similar to a DFF or SRAM to simplify phase 3. In
    // later phases, you will replace this with a more realistic memory.
    //
    // 32-bit read address for the instruction memory. This is expected to be
    // 4 byte aligned - that is, the two LSBs should be zero.
    output wire [31:0] o_imem_raddr,
    input wire i_imem_ready,
    output wire o_imem_ren,
    input wire i_imem_valid,
    // Instruction word fetched from memory, available on the same cycle.
    input  wire [31:0] i_imem_rdata,
    // Data memory accesses go through a separate read/write data memory (dmem)
    // that is shared between read (load) and write (stored). The port accepts
    // a 32-bit address, read or write enable, and mask (explained below) each
    // cycle. Reads are combinational - values are available immediately after
    // updating the address and asserting read enable. Writes occur on (and
    // are visible at) the next clock edge.
    //
    // Read/write address for the data memory. This should be 32-bit aligned
    // (i.e. the two LSB should be zero). See `o_dmem_mask` for how to perform
    // half-word and byte accesses at unaligned addresses.
    output wire [31:0] o_dmem_addr,
    // When asserted, the memory will perform a read at the aligned address
    // specified by `i_addr` and return the 32-bit word at that address
    // immediately (i.e. combinationally). It is illegal to assert this and
    // `o_dmem_wen` on the same cycle.
    output wire        o_dmem_ren,
    // When asserted, the memory will perform a write to the aligned address
    // `o_dmem_addr`. When asserted, the memory will write the bytes in
    // `o_dmem_wdata` (specified by the mask) to memory at the specified
    // address on the next rising clock edge. It is illegal to assert this and
    // `o_dmem_ren` on the same cycle.
    output wire        o_dmem_wen,
    // The 32-bit word to write to memory when `o_dmem_wen` is asserted. When
    // write enable is asserted, the byte lanes specified by the mask will be
    // written to the memory word at the aligned address at the next rising
    // clock edge. The other byte lanes of the word will be unaffected.
    output wire [31:0] o_dmem_wdata,
    // The dmem interface expects word (32 bit) aligned addresses. However,
    // the processor supports byte and half-word loads and stores at unaligned and
    // 16-bit aligned addresses, respectively. To support this, the access
    // mask specifies which bytes within the 32-bit word are actually read
    // from or written to memory.
    //
    // To perform a half-word read at address 0x00001002, align `o_dmem_addr`
    // to 0x00001000, assert `o_dmem_ren`, and set the mask to 0b1100 to
    // indicate that only the upper two bytes should be read. Only the upper
    // two bytes of `i_dmem_rdata` can be assumed to have valid data; to
    // calculate the final value of the `lh[u]` instruction, shift the rdata
    // word right by 16 bits and sign/zero extend as appropriate.
    //
    // To perform a byte write at address 0x00002003, align `o_dmem_addr` to
    // `0x00002000`, assert `o_dmem_wen`, and set the mask to 0b1000 to
    // indicate that only the upper byte should be written. On the next clock
    // cycle, the upper byte of `o_dmem_wdata` will be written to memory, with
    // the other three bytes of the aligned word unaffected. Remember to shift
    // the value of the `sb` instruction left by 24 bits to place it in the
    // appropriate byte lane.
    output wire [ 3:0] o_dmem_mask,
    // The 32-bit word read from data memory. When `o_dmem_ren` is asserted,
    // this will immediately reflect the contents of memory at the specified
    // address, for the bytes enabled by the mask. When read enable is not
    // asserted, or for bytes not set in the mask, the value is undefined.
    input  wire [31:0] i_dmem_rdata,
    input wire i_dmem_ready,
    input wire i_dmem_valid,
	// The output `retire` interface is used to signal to the testbench that
    // the CPU has completed and retired an instruction. A single cycle
    // implementation will assert this every cycle; however, a pipelined
    // implementation that needs to stall (due to internal hazards or waiting
    // on memory accesses) will not assert the signal on cycles where the
    // instruction in the writeback stage is not retiring.
    //
    // Asserted when an instruction is being retired this cycle. If this is
    // not asserted, the other retire signals are ignored and may be left invalid.
    output wire        o_retire_valid,
    // The 32 bit instruction word of the instrution being retired. This
    // should be the unmodified instruction word fetched from instruction
    // memory.
    output wire [31:0] o_retire_inst,
    // Asserted if the instruction produced a trap, due to an illegal
    // instruction, unaligned data memory access, or unaligned instruction
    // address on a taken branch or jump.
    output wire        o_retire_trap,
    // Asserted if the instruction is an `ebreak` instruction used to halt the
    // processor. This is used for debugging and testing purposes to end
    // a program.
    output wire        o_retire_halt,
    // The first register address read by the instruction being retired. If
    // the instruction does not read from a register (like `lui`), this is
    // don't-care -- the grading testbench doesn't look at it in that case.
    output wire [ 4:0] o_retire_rs1_raddr,
    // The second register address read by the instruction being retired. If
    // the instruction does not read from a second register (like `addi`),
    // this is don't-care -- the grading testbench doesn't look at it in that
    // case.
    output wire [ 4:0] o_retire_rs2_raddr,
    // The first source register data read from the register file (in the
    // decode stage) for the instruction being retired. If rs1 is 5'd0, this
    // should also be 32'd0.
    output wire [31:0] o_retire_rs1_rdata,
    // The second source register data read from the register file (in the
    // decode stage) for the instruction being retired. If rs2 is 5'd0, this
    // should also be 32'd0.
    output wire [31:0] o_retire_rs2_rdata,
    // The destination register address written by the instruction being
    // retired. If the instruction does not write to a register (like `sw`),
    // this should be 5'd0.
    output wire [ 4:0] o_retire_rd_waddr,
    // The destination register data written to the register file in the
    // writeback stage by this instruction. If rd is 5'd0, this field is
    // ignored and can be treated as a don't care.
    output wire [31:0] o_retire_rd_wdata,
    // The current program counter of the instruction being retired - i.e.
    // the instruction memory address that the instruction was fetched from.
    output wire [31:0] o_retire_dmem_addr,
    output wire [3:0] o_retire_dmem_mask,
    output wire o_retire_dmem_ren,
    output wire o_retire_dmem_wen,
    output wire [31:0] o_retire_dmem_rdata,
    output wire [31:0] o_retire_dmem_wdata,
    output wire [31:0] o_retire_pc,
    // the next program counter after the instruction is retired. For most
    // instructions, this is `o_retire_pc + 4`, but must be the branch or jump
    // target for *taken* branches and jumps.
    output wire [31:0] o_retire_next_pc

`ifdef RISCV_FORMAL
    ,`RVFI_OUTPUTS,
`endif
);

    localparam [31:0] NOP = 32'h00000013;
    reg [31:0] pc;
    wire [31:0] pc_plus4 = pc + 32'd4;
    reg fetch_pending;
    // Conservative one-instruction-at-a-time pipeline. No outstanding
    // instruction request can be invalidated by a branch redirect.
    wire pipeline_empty;
    reg if_valid;
    // One outstanding fetch; the IF slot must be free before issuing.
    // A branch redirect may leave an obsolete response outstanding.
    reg [31:0] fetch_pc;
    reg [31:0] fetch_pred;      // predicted next PC of the pending fetch
    reg [ 7:0] fetch_pidx;      // gshare index used for the pending fetch
    reg fetch_discard;
    wire redirect;
    wire [31:0] redirect_pc;    // correct next PC after a misprediction
    wire mem_can_accept;
    wire id_can_advance;
    wire fetch_slot_free = !if_valid || id_can_advance;

    // OPT (redirect fetch): on a misprediction, fetch the correct target in
    // the same cycle instead of waiting a cycle (the IF/ID slot is flushed,
    // so it is free).
    wire [31:0] fetch_addr = redirect ? redirect_pc : pc;
    assign o_imem_ren = !i_rst && !fetch_pending &&
                        (fetch_slot_free || redirect) && i_imem_ready;
    assign o_imem_raddr = fetch_pending ? fetch_pc : fetch_addr;
    wire fetch_response = (fetch_pending || o_imem_ren) && i_imem_valid;
    // A response to an older, pending fetch is wrong-path if we are
    // redirecting now or were told to discard it. A fetch issued this very
    // cycle is always on the correct path.
    wire keep_response = fetch_pending ? (!fetch_discard && !redirect) : 1'b1;

    // ------------------------------------------------------------------
    // OPT (branch prediction): 64-entry direct-mapped branch target buffer
    // with a 2-bit saturating counter per entry. Looked up with the fetch
    // address; predicts the next PC. Every prediction is checked in EX, so
    // a wrong or stale entry only costs cycles, never correctness.
    // ------------------------------------------------------------------
    reg [63:0] btb_valid;
    reg [ 7:0] btb_tag  [0:63];
    reg [31:0] btb_tgt  [0:63];
    reg [ 1:0] btb_ctr  [0:63];
    reg        btb_jump [0:63];   // JAL/JALR: always taken
    reg        btb_ret  [0:63];   // entry is a function return (jalr x0, 0(ra))
    reg        btb_call [0:63];   // entry is a function call (jal/jalr writing ra)

    // ------------------------------------------------------------------
    // OPT (return address stack): 8-entry stack of return addresses.
    // A call (jal/jalr writing ra) pushes PC+4; a return (jalr x0, ra)
    // pops. The BTB only remembers one target per instruction, which is
    // wrong whenever a function is called from more than one place (or
    // recursively); the RAS predicts the right return address instead.
    // Pushes/pops happen at FETCH (when the BTB says the instruction being
    // fetched is a call/return), so even a very short function's `ret`
    // sees its call's return address. Wrong-path fetches may push/pop too,
    // so a second, committed pointer (ras_csp) moves only when calls and
    // returns really execute, and every misprediction restores the fetch
    // pointer from it. Overflow overwrites the oldest entry; a wrong guess
    // is still caught in EX.
    // ------------------------------------------------------------------
    reg [31:0] ras [0:7];
    reg [ 2:0] ras_sp;            // fetch-side (speculative) next free slot
    reg [ 2:0] ras_csp;           // committed next free slot
    wire [2:0] ras_base;          // pointer to use this cycle (assigned in EX section)
    wire [31:0] ras_top = ras[ras_base - 3'd1];

    wire [5:0] f_idx = fetch_addr[7:2];
    wire       f_hit = btb_valid[f_idx] && (btb_tag[f_idx] == fetch_addr[15:8]);
    // ------------------------------------------------------------------
    // OPT (gshare direction predictor): taken/not-taken for conditional
    // branches now comes from a 256-entry table of 2-bit counters indexed
    // by (PC bits XOR global history). The global history register holds
    // the outcomes of the last 8 branches, so the same branch can get a
    // different guess depending on the path that led to it (e.g. a short
    // inner loop learns exactly when it exits). The BTB still supplies the
    // target address. The table index used at fetch travels with the
    // instruction so EX trains exactly the entry that made the guess.
    // Stored as one flat vector so it can be reset without a loop.
    // ------------------------------------------------------------------
    reg [  7:0] ghr;                  // last 8 branch outcomes, newest in bit 0
    reg [511:0] pht;                  // 256 x 2-bit counters; entry i = bits {i,1}:{i,0}
    wire [7:0] f_pidx = fetch_addr[9:2] ^ ghr;
    wire       f_pht_taken = pht[{f_pidx, 1'b1}];   // counter MSB
    wire       f_taken = f_hit && (btb_jump[f_idx] || f_pht_taken);
    wire       f_is_ret = f_hit && btb_ret[f_idx];
    wire       f_is_call = f_hit && btb_call[f_idx];
    wire [31:0] pred_next = !f_taken ? (fetch_addr + 32'd4) :
                            f_is_ret ? ras_top : btb_tgt[f_idx];

    // PC & INSTRUCTION FETCH
    // IF/ID holds the fetched instruction until the next stage can accept it.
    reg [31:0] if_instr, if_pc, if_pred;
    reg [ 7:0] if_pidx;
    wire [31:0] if_pc4 = if_pc + 32'd4;

    // INSTRUCTION DECODE FIELDS
    // It should decode the instruction currently held in the IF/ID pipeline register.
    wire [31:0] instr = if_instr;

    wire [6:0] opcode = instr[6:0];
    wire [4:0] rs1 = instr[19:15], rs2 = instr[24:20], rd = instr[11:7];
    wire [2:0] funct3 = instr[14:12];
    wire [6:0] funct7 = instr[31:25];

    // Extracts the immediate value based on the instruction format.
    wire [5:0] format;
    wire [31:0] immediate;

    imm_format u_fmt (.opcode(opcode), .imm_format(format));
    imm u_imm (.i_inst(instr), .i_format(format), .o_immediate(immediate));

    // Should decode the control signals needed by later pipeline stages.
    wire dec_branch, dec_jal, dec_jalr, dec_m2r, dec_mread, dec_mwrite;
    wire dec_asrc, dec_rewrite, dec_uns, dec_sub, dec_arith;
    wire [2:0] dec_alu_sel;
    instruction_decoder u_dec (
        .opcode(opcode), .funct3(funct3), .funct7(funct7),
        .branch(dec_branch), .jal(dec_jal), .jalr(dec_jalr),
        .MemToReg(dec_m2r), .MemRead(dec_mread), .MemWrite(dec_mwrite),
        .alu_src(dec_asrc), .RegWrite(dec_rewrite),
        .alu_unsigned(dec_uns), .alu_sub(dec_sub), .alu_arith(dec_arith),
        .alu_sel(dec_alu_sel)
    );

    // This part detects unsupported or illegal instructions.
    wire dec_illegal;
    instruction_checker u_chk (.instr(instr), .illegal_instr(dec_illegal));

    // REGISTER FILE READ AND WRITE SIGNALS
    // This is so that the WB stage stores the final instruction results and retirement information.
    wire [31:0] wb_value;
    wire wb_wen;
    reg wb_valid, wb_rewrite, wb_m2r, wb_jlink, wb_trap, wb_halt;
    reg [31:0] wb_pc, wb_nextpc, wb_inst, wb_alu, wb_load, wb_pc4;
    reg [31:0] wb_rs1data, wb_rs2data;
    reg [4:0] wb_rs1, wb_rs2, wb_rd;
    reg [31:0] wb_daddr, wb_dwdata, wb_drdata;
    reg [3:0] wb_dmask;
    reg wb_dren, wb_dwen;

    // Select the value to write back: PC+4, loaded data, or ALU result.
    assign wb_value = wb_jlink ? wb_pc4 : (wb_m2r ? wb_load : wb_alu);

    // Makes sure that only valid instructions can write to a nonzero register without a trap.
    assign wb_wen = wb_valid && wb_rewrite && !wb_trap && (wb_rd != 0);

    // Reads source registers in ID and write completed results in WB.
    // Bypassing is disabled, so register dependencies are handled using stalls.
    wire [31:0] rs1_data, rs2_data;
    rf #(.BYPASS_EN(0)) u_rf (
        .i_clk(i_clk), .i_rst(i_rst),
        .i_rs1_raddr(rs1), .o_rs1_rdata(rs1_data),
        .i_rs2_raddr(rs2), .o_rs2_rdata(rs2_data),
        .i_rd_wen(wb_wen), .i_rd_waddr(wb_rd), .i_rd_wdata(wb_value)
    );

    // ID/EX PIPELINE REGISTERS
    // Hold decoded operands, instruction fields, and controls for EX.
    reg ex_valid, ex_branch, ex_jal, ex_jalr, ex_m2r, ex_mread, ex_mwrite;
    reg ex_asrc, ex_rewrite, ex_uns, ex_sub, ex_arith, ex_illegal, ex_halt;
    reg [2:0] ex_alu_sel, ex_funct3;
    reg [6:0] ex_opcode;
    reg [4:0] ex_rs1, ex_rs2, ex_rd;
    reg [31:0] ex_pc, ex_pc4, ex_inst, ex_imm, ex_rs1data, ex_rs2data;
    reg [31:0] ex_pred;   // next PC that fetch predicted for this instruction
    reg [ 7:0] ex_pidx;   // gshare entry that made this instruction's guess

    // EX/MEM PIPELINE REGISTERS
    // Hold execution results and controls needed by MEM and WB.
    reg mem_valid, mem_m2r, mem_mread, mem_mwrite, mem_rewrite, mem_jlink;
    reg mem_trap, mem_halt;
    reg [2:0] mem_funct3;
    reg [4:0] mem_rs1, mem_rs2, mem_rd;
    reg [31:0] mem_pc, mem_pc4, mem_nextpc, mem_inst, mem_alu;
    reg [31:0] mem_rs1data, mem_rs2data;

    assign pipeline_empty = !if_valid && !ex_valid && !mem_valid && !wb_valid;

    /// RAW hazard detection with forwarding support.
    wire stall;
    hazard_detector u_hazard (
        .if_valid(if_valid),
        .opcode(opcode),
        .rs1(rs1),
        .rs2(rs2),
        .ex_valid(ex_valid),
        .ex_rewrite(ex_rewrite),
        .ex_rd(ex_rd),
        .ex_mread(ex_mread),
        .stall(stall)
    );

    // FORWARDING LOGIC
    wire [31:0] ex_rs1_forwarded;
    wire [31:0] ex_rs2_forwarded;

    // ALU results are available in EX/MEM.
    // JAL and JALR write PC+4 instead of the ALU result.
    // Loads cannot use this path because their data comes from memory.
    wire [31:0] mem_forward_value = mem_jlink ? mem_pc4 : mem_alu;

    forwarding u_fwd (
        .ex_rs1(ex_rs1),
        .ex_rs2(ex_rs2),
        .ex_rs1data(ex_rs1data),
        .ex_rs2data(ex_rs2data),
        .mem_valid(mem_valid),
        .mem_rewrite(mem_rewrite),
        .mem_trap(mem_trap),
        .mem_mread(mem_mread),
        .mem_rd(mem_rd),
        .mem_forward_value(mem_forward_value),
        .wb_valid(wb_valid),
        .wb_wen(wb_wen),
        .wb_rd(wb_rd),
        .wb_forward_value(wb_value),
        .rs1_out(ex_rs1_forwarded),
        .rs2_out(ex_rs2_forwarded)
    );

    // EXECUTION STAGE (EX)
    // Use the registered operands and controls from ID/EX.
    wire [31:0] ex_op1, ex_op2, ex_alu_result;
    wire ex_eq, ex_slt;

    // Select the first ALU operand (register value or PC).
    // Use forwarded register operands when available.
    op1_selector u_op1 (
        .opcode(ex_opcode),
        .pc(ex_pc),
        .r1_data(ex_rs1_forwarded),
        .op1(ex_op1)
    );

    // Select the second ALU operand (immediate or register value).
    assign ex_op2 = ex_asrc ? ex_imm : ex_rs2_forwarded;

    // Perform arithmetic/logic operations and comparisons.
    alu u_alu (
        .i_opsel(ex_alu_sel), .i_sub(ex_sub),
        .i_unsigned(ex_uns), .i_arith(ex_arith),
        .i_op1(ex_op1), .i_op2(ex_op2),
        .o_result(ex_alu_result), .o_eq(ex_eq), .o_slt(ex_slt)
    );

    // Branch control selects whether to hop and which target to use.
    wire is_hop, is_jalr_target;

    brancher u_branch (
        .branch(ex_branch), .jal(ex_jal), .jalr(ex_jalr),
        .slt(ex_slt), .eq(ex_eq), .funct3(ex_funct3),
        .is_hop(is_hop), .is_jalr_target(is_jalr_target)
    );

    // hop target choice between JALR's reg and B/J's pc+imm
    wire [31:0] hop_pc = is_jalr_target
        ? {ex_alu_result[31:1], 1'b0}
        : ex_pc + ex_imm;

    // pass thru next pc choice to MEM (for bookkeeping it should be stored PC+4 not new one).
    wire [31:0] ex_nextpc = is_hop ? hop_pc : ex_pc4;

    // Misprediction: the real next PC differs from what fetch guessed.
    // Covers taken-but-predicted-not-taken, not-taken-but-predicted-taken,
    // wrong targets, and stale BTB entries on non-branch instructions.
    assign redirect = ex_valid && mem_can_accept && (ex_nextpc != ex_pred);
    assign redirect_pc = ex_nextpc;

    // BTB training, done when a control-flow instruction leaves EX.
    wire       ex_is_ctrl = ex_branch || ex_jal || ex_jalr;
    wire [5:0] ex_idx = ex_pc[7:2];
    wire       ex_btb_hit = btb_valid[ex_idx] && (btb_tag[ex_idx] == ex_pc[15:8]);
    wire [1:0] ex_ctr = btb_ctr[ex_idx];
    wire [1:0] ex_ctr_next = is_hop ? ((ex_ctr == 2'b11) ? 2'b11 : ex_ctr + 2'b01)
                                    : ((ex_ctr == 2'b00) ? 2'b00 : ex_ctr - 2'b01);
    wire       btb_train = ex_valid && mem_can_accept && ex_is_ctrl;

    // RAS update. ra = x1, with x5 as the alternate link register (RISC-V
    // calling convention).
    wire ex_rd_link  = (ex_rd == 5'd1)  || (ex_rd == 5'd5);
    wire ex_rs1_link = (ex_rs1 == 5'd1) || (ex_rs1 == 5'd5);
    wire ex_is_call  = (ex_jal || ex_jalr) && ex_rd_link;
    wire ex_is_ret   = ex_jalr && (ex_rd == 5'd0) && ex_rs1_link;


    always @(posedge i_clk) begin
        if (i_rst) begin
            btb_valid <= 64'b0;
        end else if (btb_train) begin
            if (ex_btb_hit) begin
                // Known instruction: update direction and latest target.
                btb_ctr[ex_idx] <= ex_ctr_next;
                if (is_hop) btb_tgt[ex_idx] <= hop_pc;
            end else if (is_hop) begin
                // Allocate only taken control flow (not-taken needs no entry).
                btb_valid[ex_idx] <= 1'b1;
                btb_tag[ex_idx]   <= ex_pc[15:8];
                btb_tgt[ex_idx]   <= hop_pc;
                btb_ctr[ex_idx]   <= 2'b10;   // weakly taken
                btb_jump[ex_idx]  <= ex_jal || ex_jalr;
                btb_ret[ex_idx]   <= ex_is_ret;
                btb_call[ex_idx]  <= ex_is_call;
            end
        end
    end

    // RAS update (call/return classification is defined above).
    // Committed pointer: follows calls/returns as they leave EX.
    wire [2:0] ras_cnext = !btb_train ? ras_csp :
                           ex_is_call ? ras_csp + 3'd1 :
                           ex_is_ret  ? ras_csp - 3'd1 : ras_csp;
    // On a misprediction, wrong-path pushes/pops are discarded by restarting
    // from the committed pointer.
    assign ras_base = redirect ? ras_cnext : ras_sp;
    // Fetch-side push/pop, only when a fetch is actually issued.
    wire ras_fpush = o_imem_ren && f_is_call;
    wire ras_fpop  = o_imem_ren && f_is_ret && !f_is_call;

    always @(posedge i_clk) begin
        if (i_rst) begin
            ras_sp  <= 3'd0;
            ras_csp <= 3'd0;
            // Clear entries so an empty-stack guess is a defined value (0),
            // not X, in simulation.
            ras[0] <= 32'd0;
            ras[1] <= 32'd0;
            ras[2] <= 32'd0;
            ras[3] <= 32'd0;
            ras[4] <= 32'd0;
            ras[5] <= 32'd0;
            ras[6] <= 32'd0;
            ras[7] <= 32'd0;
        end else begin
            ras_csp <= ras_cnext;
            // A mispredicted call (e.g. first time seen, BTB had no entry)
            // never pushed at fetch: write its return address now.
            if (redirect && btb_train && ex_is_call)
                ras[ras_csp] <= ex_pc4;
            if (ras_fpush) begin
                ras[ras_base] <= fetch_addr + 32'd4;
                ras_sp <= ras_base + 3'd1;
            end else if (ras_fpop) begin
                ras_sp <= ras_base - 3'd1;
            end else begin
                ras_sp <= ras_base;
            end
        end
    end

    // gshare training: when a conditional branch leaves EX, nudge its
    // counter toward the real outcome and shift the outcome into history.
    wire [1:0] ex_pht_ctr  = {pht[{ex_pidx, 1'b1}], pht[{ex_pidx, 1'b0}]};
    wire [1:0] ex_pht_next = is_hop ? ((ex_pht_ctr == 2'b11) ? 2'b11 : ex_pht_ctr + 2'b01)
                                    : ((ex_pht_ctr == 2'b00) ? 2'b00 : ex_pht_ctr - 2'b01);
    always @(posedge i_clk) begin
        if (i_rst) begin
            ghr <= 8'd0;
            pht <= {256{2'b10}};      // weakly taken
        end else if (btb_train && ex_branch) begin
            pht[{ex_pidx, 1'b1}] <= ex_pht_next[1];
            pht[{ex_pidx, 1'b0}] <= ex_pht_next[0];
            ghr <= {ghr[6:0], is_hop};
        end
    end

    // Check for misaligned memory accesses.
    wire ex_badalign;

    alignment_checker u_align (
        .opcode(ex_opcode), .funct3(ex_funct3),
        .i_addr(ex_alu_result), .misaligned_access(ex_badalign)
    );

    // Generate a trap for illegal instructions, misaligned accesses,
    // or misaligned branch/jump targets.
    wire ex_trap = ex_illegal || ex_badalign ||
        ((ex_branch || ex_jal || ex_jalr) && ex_nextpc[1:0] != 2'b00);

    // MEMORY INTERFACE: only valid instructions may read or write memory.
    wire [31:0] mem_addr, mem_wdata, mem_load;
    wire [3:0] mem_mask;
    dmem_adapter u_adapter (
        .funct3(mem_funct3), .i_addr(mem_alu), .i_data(mem_rs2data),
        .dmem_mask(mem_mask), .o_addr(mem_addr), .o_data(mem_wdata)
    );
    assign o_dmem_addr = mem_addr;
    assign o_dmem_mask = mem_mask;
    assign o_dmem_wdata = mem_wdata;
    // Memory protocol (data cache): hold ren/wen and the request fields for
    // as long as the access sits in MEM. i_dmem_valid means "this access is
    // done this cycle" for both loads and stores (same cycle on a hit, when
    // the cache drops busy on a miss). No store fence: the write-through
    // cache keeps loads and stores in order.
    wire mem_access = mem_valid && !mem_trap && (mem_mread || mem_mwrite);
    assign o_dmem_ren = mem_access && mem_mread;
    assign o_dmem_wen = mem_access && mem_mwrite;
    wire mem_done = mem_valid && (!mem_access || i_dmem_valid);
    wire [31:0] completed_read_word = i_dmem_rdata;
    load_formatter u_load (
        .funct3(mem_funct3), .i_data(completed_read_word),
        .dmem_mask(mem_mask), .o_data(mem_load)
    );

    // Stage backpressure and conservative RAW interlocks.
    // Forwarding is already implemented in EX, but stalling until a pending
    // producer reaches WB also handles loads without speculative operands.
    wire id_uses_rs1 = (opcode == 7'b0110011 || opcode == 7'b0010011 ||
                        opcode == 7'b0000011 || opcode == 7'b0100011 ||
                        opcode == 7'b1100011 || opcode == 7'b1100111);
    wire id_uses_rs2 = (opcode == 7'b0110011 || opcode == 7'b0100011 ||
                        opcode == 7'b1100011);
    wire raw_ex = ex_valid && ex_rewrite && (ex_rd != 0) &&
                  ((id_uses_rs1 && rs1 == ex_rd) ||
                   (id_uses_rs2 && rs2 == ex_rd));
    wire raw_mem = mem_valid && mem_rewrite && (mem_rd != 0) &&
                   ((id_uses_rs1 && rs1 == mem_rd) ||
                    (id_uses_rs2 && rs2 == mem_rd));
    // ALU dependencies are forwarded from MEM/WB. Loads still require
    // interlocks because their value is unavailable in MEM forwarding.
    // OPT (load-use): a consumer may enter EX in the same cycle its load
    // completes MEM; next cycle the load is in WB and WB->EX forwarding
    // supplies the loaded value. It must not enter EX while the load is
    // still in EX, or while the load is in MEM and not yet finishing.
    wire id_blocked = (raw_ex && ex_mread) ||
                      (raw_mem && mem_mread && !mem_done);
    assign mem_can_accept = !mem_valid || mem_done;
    wire ex_can_advance = ex_valid && mem_can_accept;
    wire ex_can_accept = !ex_valid || ex_can_advance;
    assign id_can_advance = if_valid && ex_can_accept && !id_blocked && !redirect;

    // Overlapped pipeline controller: each instruction moves through IF,
    // EX, MEM and WB; memory operations hold MEM until completion.
    always @(posedge i_clk) begin
        if (i_rst) begin
            pc <= RESET_ADDR;
            fetch_pending <= 1'b0;
            fetch_pc <= RESET_ADDR;
            fetch_discard <= 1'b0;
            if_valid <= 1'b0;
            if_instr <= NOP;
            if_pc <= 32'd0;
            if_pred <= 32'd0;
            fetch_pred <= RESET_ADDR;
            fetch_pidx <= 8'd0;
            if_pidx <= 8'd0;
            ex_valid <= 1'b0;
            mem_valid <= 1'b0;
            wb_valid <= 1'b0;
        end else begin
            wb_valid <= 1'b0; // retirement is a one-cycle pulse

            // Fetch: follow the BTB's predicted next PC.
            if (o_imem_ren) begin
                fetch_pending <= 1'b1;
                fetch_pc <= fetch_addr;
                fetch_pred <= pred_next;
                fetch_pidx <= f_pidx;
                pc <= pred_next;
            end else if (redirect) begin
                // Could not fetch the target this cycle (a stale fetch is
                // still outstanding); fetch it once that one returns.
                pc <= redirect_pc;
            end
            if (fetch_response) begin
                fetch_pending <= 1'b0;
                fetch_discard <= 1'b0;
                if (keep_response) begin
                    if_pc <= fetch_pending ? fetch_pc : fetch_addr;
                    if_pred <= fetch_pending ? fetch_pred : pred_next;
                    if_pidx <= fetch_pending ? fetch_pidx : f_pidx;
                    if_instr <= i_imem_rdata;
                end
            end
            if (redirect && fetch_pending && !fetch_response)
                fetch_discard <= 1'b1;

            if (id_can_advance) begin
               // if_valid <= 1'b0;
                ex_valid <= 1'b1;
                // Instruction address and immediate.
                ex_pc <= if_pc;
                ex_pc4 <= if_pc4;
                ex_pred <= if_pred;
                ex_pidx <= if_pidx;
                ex_inst <= instr;
                ex_imm <= immediate;

                // Register operands and instruction fields.
                // Write-through for a simultaneous WB write and ID read.
                ex_rs1data <= (wb_wen && (rs1 == wb_rd)) ? wb_value : rs1_data;
                ex_rs2data <= (wb_wen && (rs2 == wb_rd)) ? wb_value : rs2_data;
                ex_rs1 <= rs1;
                ex_rs2 <= rs2;
                ex_rd <= rd;
                ex_funct3 <= funct3;
                ex_opcode <= opcode;

                // Branch, jump, and memory control signals.
                ex_branch <= dec_branch;
                ex_jal <= dec_jal;
                ex_jalr <= dec_jalr;
                ex_m2r <= dec_m2r;
                ex_mread <= dec_mread; 
                ex_mwrite <= dec_mwrite;

                // ALU and register writeback controls.
                ex_asrc <= dec_asrc;
                ex_rewrite <= dec_rewrite;
                ex_uns <= dec_uns;
                ex_sub <= dec_sub;
                ex_arith <= dec_arith;
                ex_alu_sel <= dec_alu_sel;

                // Track illegal instructions and EBREAK.
                ex_illegal <= dec_illegal;
                ex_halt <= instr == 32'h00100073;
            end

            // FIX (factorial): while EX is stalled behind a slow MEM access,
            // keep capturing forwarded operands. A producer in WB is only
            // visible for one cycle, so without this EX falls back to the
            // stale register value it read in ID.
            if (ex_valid && !ex_can_advance) begin
                ex_rs1data <= ex_rs1_forwarded;
                ex_rs2data <= ex_rs2_forwarded;
            end

            if (ex_can_advance) begin
                ex_valid <= 1'b0;
                mem_valid <= 1'b1;
            mem_pc <= ex_pc; 
            mem_pc4 <= ex_pc4;
            mem_inst <= ex_inst;
            mem_nextpc <= ex_nextpc;
            mem_alu <= ex_alu_result;

            // Preserve register values and instruction fields.
            mem_rs1data <= ex_rs1_forwarded;
            // Preserve forwarded store data for the MEM stage.
            mem_rs2data <= ex_rs2_forwarded;
            mem_rs1 <= ex_rs1;
            mem_rs2 <= ex_rs2;
            mem_rd <= ex_rd;
            mem_funct3 <= ex_funct3;

            // Pass memory and writeback controls to MEM.
            mem_m2r <= ex_m2r;
            mem_mread <= ex_mread;
            mem_mwrite <= ex_mwrite;
            mem_rewrite <= ex_rewrite;
            mem_jlink <= ex_jal || ex_jalr;

            // Carry trap and halt status forward.
            mem_trap <= ex_trap;
            mem_halt <= ex_halt;

            end

            if (mem_valid) begin
                if (mem_done) begin
                    mem_valid <= 1'b0;
                    wb_valid <= 1'b1;
            wb_pc <= mem_pc;
            wb_pc4 <= mem_pc4;
            wb_inst <= mem_inst;
            wb_nextpc <= mem_nextpc;
            wb_alu <= mem_alu;
            wb_load <= mem_load;

            // Preserve register information for retirement.
            wb_rs1data <= mem_rs1data;
            wb_rs2data <= mem_rs2data;
            wb_rs1 <= mem_rs1;
            wb_rs2 <= mem_rs2;
            wb_rd <= mem_rd;

            // Pass writeback controls.
            wb_m2r <= mem_m2r;
            wb_rewrite <= mem_rewrite;
            wb_jlink <= mem_jlink;
            wb_trap <= mem_trap;
            wb_halt <= mem_halt;

            // Save memory access information for retirement.
            wb_daddr <= mem_addr;
            wb_dmask <= mem_mask;
            wb_dren <= mem_mread && !mem_trap;
            wb_dwen <= mem_mwrite && !mem_trap;
            wb_drdata <= mem_mread ? completed_read_word : 32'd0;
            wb_dwdata <= mem_wdata;
                end
            end
            // A newly decoded instruction replaces an advancing EX instruction.
            if (id_can_advance) if_valid <= 1'b0;

            // A misprediction flushes the (wrong-path) IF/ID instruction...
            if (redirect) if_valid <= 1'b0;
            // ...unless the correct target was fetched this very cycle.
            if (fetch_response && keep_response) if_valid <= 1'b1;

            if (id_can_advance) ex_valid <= 1'b1;
            
            // A newly executed instruction replaces a retiring MEM instruction.
            if (ex_can_advance) mem_valid <= 1'b1;
        end
    end

    // retirement handling (take verbatim from WB; no write addr if not w_en)
    assign o_retire_valid = wb_valid;
    assign o_retire_inst = wb_inst;
    assign o_retire_trap = wb_trap;
    assign o_retire_halt = wb_halt;
    assign o_retire_rs1_raddr = wb_rs1;
    assign o_retire_rs2_raddr = wb_rs2;
    assign o_retire_rs1_rdata = wb_rs1data;
    assign o_retire_rs2_rdata = wb_rs2data;
    assign o_retire_rd_waddr = wb_wen ? wb_rd : 5'd0;
    assign o_retire_rd_wdata = wb_value;
    assign o_retire_pc = wb_pc;
    assign o_retire_next_pc = wb_nextpc;
    assign o_retire_dmem_addr = wb_daddr;
    assign o_retire_dmem_mask = wb_dmask;
    assign o_retire_dmem_ren = wb_dren;
    assign o_retire_dmem_wen = wb_dwen;
    assign o_retire_dmem_rdata = wb_drdata;
    assign o_retire_dmem_wdata = wb_dwdata;
endmodule

`default_nettype wire
