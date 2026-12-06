`default_nettype none

module cache (
    // Global clock.
    input  wire        i_clk,
    // Synchronous active-high reset.
    input  wire        i_rst,
    // External memory interface. See hart interface for details. This
    // interface is nearly identical to the phase 5 memory interface, with the
    // exception that the byte mask (`o_mem_mask`) has been removed. This is
    // no longer needed as the cache will only access the memory at word
    // granularity, and implement masking internally.
    input  wire        i_mem_ready,
    output wire [31:0] o_mem_addr,
    output wire        o_mem_ren,
    output wire        o_mem_wen,
    output wire [31:0] o_mem_wdata,
    input  wire [31:0] i_mem_rdata,
    input  wire        i_mem_valid,
    // Interface to CPU hart. This is nearly identical to the phase 5 hart memory
    // interface, but includes a stall signal (`o_busy`), and the input/output
    // polarities are swapped for obvious reasons.
    //
    // The CPU should use this as a stall signal for both instruction fetch
    // (IF) and memory (MEM) stages, from the instruction or data cache
    // respectively. If a memory request is made (`i_req_ren` for instruction
    // cache, or either `i_req_ren` or `i_req_wen` for data cache), this
    // should be asserted *combinationally* if the request results in a cache
    // miss.
    //
    // In case of a cache miss, the CPU must stall the respective pipeline
    // stage and deassert ren/wen on subsequent cycles, until the cache
    // deasserts `o_busy` to indicate it has serviced the cache miss. However,
    // the CPU must keep the other request lines constant. For example, the
    // CPU should not change the request address while stalling.
    output wire        o_busy,
    // 32-bit read/write address to access from the cache. This should be
    // 32-bit aligned (i.e. the two LSBs should be zero). See `i_req_mask` for
    // how to perform half-word and byte accesses to unaligned addresses.
    input  wire [31:0] i_req_addr,
    // When asserted, the cache should perform a read at the aligned address
    // specified by `i_req_addr` and return the 32-bit word at that address,
    // either immediately (i.e. combinationally) on a cache hit, or
    // synchronously on a cache miss. It is illegal to assert this and
    // `i_dmem_wen` on the same cycle.
    input  wire        i_req_ren,
    // When asserted, the cache should perform a write at the aligned address
    // specified by `i_req_addr` with the 32-bit word provided in
    // `o_req_wdata` (specified by the mask). This is necessarily synchronous,
    // but may either happen on the next clock edge (on a cache hit) or after
    // multiple cycles of latency (cache miss). As the cache is write-through
    // and write-allocate, writes must be applied to both the cache and
    // underlying memory.
    // It is illegal to assert this and `i_dmem_ren` on the same cycle.
    input  wire        i_req_wen,
    // The memory interface expects word (32 bit) aligned addresses. However,
    // the processor supports byte and half-word loads and stores at unaligned and
    // 16-bit aligned addresses, respectively. To support this, the access
    // mask specifies which bytes within the 32-bit word are actually read
    // from or written to memory.
    input  wire [ 3:0] i_req_mask,
    // The 32-bit word to write to memory, if the request is a write
    // (i_req_wen is asserted). Only the bytes corresponding to set bits in
    // the mask should be written into the cache (and to backing memory).
    input  wire [31:0] i_req_wdata,
    // THe 32-bit data word read from memory on a read request.
    output wire [31:0] o_res_rdata
);
    // These parameters are equivalent to those provided in the project
    // 6 specification. Feel free to use them, but hardcoding these numbers
    // rather than using the localparams is also permitted, as long as the
    // same values are used (and consistent with the project specification).
    //
    // 32 sets * 2 ways per set * 16 bytes per way = 1K cache
    // ** and / are course-rules-banned; use shift-based constant expressions.
    localparam O = 4;             // 4 bit offset => 16 byte cache line
    localparam S = 5;             // 5 bit set index => 32 sets
    localparam DEPTH = 1 << S;    // 32 sets
    localparam W = 2;             // 2 way set associative, NMRU
    localparam T = 32 - O - S;    // 23 bit tag
    localparam D = (1 << O) >> 2; // 4 words per line
    localparam IDLE=3'd0, REFILL_REQ=3'd1,
               WRITE_UPDATE=3'd3, WAIT_DRAIN=3'd4, WAIT_QUEUE=3'd5,
               PF_INSTALL=3'd6;
    reg [2:0] state;
    // The following memory arrays model the cache structure. As this is
    // an internal implementation detail, you are *free* to modify these
    // arrays as you please.
    // Backing memory, modeled as two separate ways.
    reg [31:0] datas0 [DEPTH-1:0][D-1:0];
    reg [31:0] datas1 [DEPTH-1:0][D-1:0];
    reg [T-1:0] tags0 [DEPTH-1:0];
    reg [T-1:0] tags1 [DEPTH-1:0];
    reg [1:0] valid [DEPTH-1:0];
    reg lru [DEPTH-1:0]; // stores the least-recently-used way

    // check there's a request
    // tag, set, word breakdown:
    // TTT..(23)..TTTTSSSSSWW__
    wire [S-1:0] req_set = i_req_addr[O+S-1:O];
    wire [T-1:0] req_tag = i_req_addr[31:O+S];
    wire [1:0] req_word = i_req_addr[3:2];
    // valid and tags match => Hit.
    wire hit0 = valid[req_set][0] && tags0[req_set] == req_tag;
    wire hit1 = valid[req_set][1] && tags1[req_set] == req_tag;
    wire hit = hit0 || hit1;
    wire request = i_req_ren || i_req_wen;
    // choose invalid if available; otherwise kick out NMRU way
    wire victim = !valid[req_set][0] ? 1'b0 :
                  !valid[req_set][1] ? 1'b1 : lru[req_set];
    wire [31:0] hit_word = hit1 ? datas1[req_set][req_word] : datas0[req_set][req_word];

    // ------------------------------------------------------------------
    // OPT (victim cache): 4-line fully associative buffer holding the
    // lines most recently evicted from the cache. When a miss finds its
    // line here, the line is swapped back into the cache in one cycle
    // (and the line it displaces takes its place in the buffer) instead
    // of a ~10-cycle refill from memory. This removes the cost of a few
    // addresses that keep fighting over the same 2-way set.
    // The cache is write-through, so every line here matches memory (after
    // the write queue drains) and can be dropped at any time. Stores never
    // modify a buffered line directly: a store miss first swaps it in.
    // Capacity: 4 lines (64 B) + 1 prefetch line = 5 of the 16 allowed.
    // ------------------------------------------------------------------
    reg [ 3:0] vc_valid;
    reg [27:0] vc_line [0:3];          // line address = addr[31:4]
    reg [31:0] vc_data [0:3][0:3];     // [entry][word]
    reg [ 1:0] vc_ptr;                 // round-robin replacement pointer

    wire [27:0] req_line = i_req_addr[31:4];
    wire vc_h0 = vc_valid[0] && (vc_line[0] == req_line);
    wire vc_h1 = vc_valid[1] && (vc_line[1] == req_line);
    wire vc_h2 = vc_valid[2] && (vc_line[2] == req_line);
    wire vc_h3 = vc_valid[3] && (vc_line[3] == req_line);
    wire vc_hit = vc_h0 || vc_h1 || vc_h2 || vc_h3;
    wire [1:0] vc_hidx = vc_h0 ? 2'd0 : vc_h1 ? 2'd1 : vc_h2 ? 2'd2 : 2'd3;

    // The line a miss is about to evict from the cache.
    wire        ev_valid = valid[req_set][victim];
    wire [27:0] ev_line  = {(victim ? tags1[req_set] : tags0[req_set]), req_set};
    wire [31:0] ev_w0 = victim ? datas1[req_set][0] : datas0[req_set][0];
    wire [31:0] ev_w1 = victim ? datas1[req_set][1] : datas0[req_set][1];
    wire [31:0] ev_w2 = victim ? datas1[req_set][2] : datas0[req_set][2];
    wire [31:0] ev_w3 = victim ? datas1[req_set][3] : datas0[req_set][3];
    // Where the evicted line goes: into the slot being swapped out on a
    // victim hit, otherwise the round-robin slot.
    wire [1:0] vc_slot = vc_hit ? vc_hidx : vc_ptr;
    // read/write manipulation mask
    // for read:  (1 = take from cache,   0 = leave blank)
    // for write: (1 = take from request, 0 = take from cache)
    wire [31:0] req_mask32 = {{8{i_req_mask[3]}}, {8{i_req_mask[2]}},
                              {8{i_req_mask[1]}}, {8{i_req_mask[0]}}};

    // FSM shenanigans since fetching cache line can't be done in one swoop
    // At its core cache semantics consist of 3 primary steps:
    // 1) check whether hit/miss (and which way) combinationally
    // 2) if miss, fetch the cache line from memory, and track what was
    //    the allocated cache line (WA behavior, same in both R/W cases)
    // 3) take either hit line, or the line that was populated after a miss:
    //    a) if read: return the requested mem (masked word)
    //    b) if write: write the masked word to cache and memory (write-through)
    // Save request info so it stays stable while the CPU stalls.
    reg [31:0] saved_addr, saved_wdata;
    reg [3:0] saved_mask;
    reg saved_way, saved_write;
    reg [1:0] refill_word;   // next word to RECEIVE during a refill
    reg [2:0] issue_count;   // words REQUESTED so far during a refill (0..4)
    // Stream detection for the prefetcher: remember the previous miss so
    // we only prefetch once two consecutive lines have missed in a row.
    reg [27:0] last_miss_line;
    reg        seq_miss;      // current miss is to (previous miss line + 1)
    // Four-entry write-through queue: write hits finish in one cycle.
    // The queue is drained before a refill to preserve memory ordering.
    reg [31:0] write_addr [0:3];
    reg [31:0] write_data [0:3];
    reg [1:0] write_head, write_tail;
    reg [2:0] write_count;
    wire write_full = (write_count == 3'd4);
    wire write_pending = (write_count != 3'd0);
    wire draining = (state == IDLE || state == WAIT_DRAIN || state == WAIT_QUEUE);
    wire write_pop = !i_rst && draining && write_pending && i_mem_ready;
    wire write_hit_push = !i_rst && state == IDLE && i_req_wen && hit && !write_full;
    wire write_miss_push = !i_rst && (state == WRITE_UPDATE || state == WAIT_QUEUE) && !write_full;
    wire write_push = write_hit_push || write_miss_push;
    wire [31:0] push_addr = write_hit_push ? i_req_addr : saved_addr;
    wire [S-1:0] saved_set = saved_addr[O+S-1:O];
    wire [T-1:0] saved_tag = saved_addr[31:O+S];
    wire [1:0] saved_word = saved_addr[3:2];
    wire [31:0] saved_mask32 = {{8{saved_mask[3]}}, {8{saved_mask[2]}},
                                {8{saved_mask[1]}}, {8{saved_mask[0]}}};
    wire [31:0] selected_word = saved_way ? datas1[saved_set][saved_word] :
                                            datas0[saved_set][saved_word];
    wire [31:0] merged_word = (selected_word & ~saved_mask32) |
                               (saved_wdata & saved_mask32);
    wire [31:0] hit_merged_word = (hit_word & ~req_mask32) |
                                   (i_req_wdata & req_mask32);
    wire [31:0] push_data = write_hit_push ? hit_merged_word : merged_word;

    // On a read hit the response is combinational. During/after a miss,
    // the CPU holds the address and mask stable until o_busy falls.
    assign o_res_rdata = hit_word & req_mask32;
    assign o_busy = !i_rst && ((state == IDLE) ?
                    (request && (!hit || (i_req_wen && write_full))) : 1'b1);

    // Memory commands are held asserted until the ready handshake.
    // Pipelined refill: request the 4 words of the line back-to-back,
    // whenever memory is ready, instead of waiting for each word to return
    // before asking for the next. Responses come back in order and are
    // counted separately with refill_word. If memory only accepts one read
    // at a time it simply holds i_mem_ready low, and this degrades to the
    // old one-word-at-a-time behaviour.
    // ------------------------------------------------------------------
    // OPT (prefetcher): next-line prefetch into a 1-line stream buffer.
    // After a miss brings in line L, the cache fetches line L+1 in the
    // background (while it keeps serving hits) into pf_data. If the CPU
    // then misses on L+1, the line is copied in from the buffer in one
    // cycle instead of a ~10-cycle memory refill, and L+2 is prefetched.
    // Buffer = 1 line (16 B), inside the 16-line extra-buffering budget.
    // Ordering rules that keep it correct:
    //  * prefetch reads are only issued when the write queue is empty, so
    //    memory already holds every earlier store;
    //  * any later store to the prefetched line marks the buffer stale;
    //  * a refill never starts while prefetch reads are in flight, so
    //    memory responses can't be mixed up.
    // ------------------------------------------------------------------
    reg        pf_active;          // prefetch reads in progress
    reg        pf_valid;           // buffer holds line pf_line
    reg        pf_stale;           // a store hit the line while in flight
    reg [27:0] pf_line;            // line address = addr[31:4]
    reg [ 2:0] pf_issued;          // reads issued (0..4)
    reg [ 2:0] pf_rcnt;            // reads received (0..4)
    reg [31:0] pf_data [0:3];

    wire [27:0] saved_line = saved_addr[31:4];
    // While a miss waits (WAIT_DRAIN), a prefetch that has already sent some
    // reads must be allowed to finish -- the miss is waiting for it, so
    // blocking it here would deadlock. One that sent nothing yet is only
    // continued if it is for the very line the miss wants (else cancelled).
    wire        pf_ren = !i_rst && pf_active && !pf_issued[2] && !write_pending &&
                         (state == IDLE ||
                          (state == WAIT_DRAIN &&
                           (pf_line == saved_line || pf_issued != 3'd0)));
    // Buffer hit for the request currently being looked up.
    wire        pf_hit_req = pf_valid && (pf_line == i_req_addr[31:4]);

    assign o_mem_ren = !i_rst && (((state == REFILL_REQ) && !issue_count[2]) || pf_ren);
    assign o_mem_wen = !i_rst && draining && write_pending;
    assign o_mem_addr = (state == REFILL_REQ) ?
                        {saved_addr[31:4], issue_count[1:0], 2'b00} :
                        write_pending ? write_addr[write_head] :
                        pf_ren ? {pf_line, pf_issued[1:0], 2'b00} :
                        saved_addr;
    assign o_mem_wdata = write_data[write_head];

    // Events that start the next prefetch: a refill finishing, or a line
    // being installed from the buffer. Skip it if L+1 is already cached.
    wire        refill_done = (state == REFILL_REQ) && i_mem_valid && (refill_word == 2'd3);
    // Prefetch only for a confirmed stream: a sequential miss (L right
    // after L-1), or a line just taken from the prefetch buffer. Random or
    // conflict misses never start one, so they never wait behind one.
    wire        pf_start = (refill_done && seq_miss) || (state == PF_INSTALL);
    wire [27:0] next_line = saved_line + 28'd1;
    wire [S-1:0] nx_set = next_line[S-1:0];
    wire [T-1:0] nx_tag = next_line[27:S];
    wire        nx_cached = (valid[nx_set][0] && tags0[nx_set] == nx_tag) ||
                            (valid[nx_set][1] && tags1[nx_set] == nx_tag) ||
                            // also skip lines already in the victim cache, so
                            // a line never has two buffered copies
                            (vc_valid[0] && vc_line[0] == next_line) ||
                            (vc_valid[1] && vc_line[1] == next_line) ||
                            (vc_valid[2] && vc_line[2] == next_line) ||
                            (vc_valid[3] && vc_line[3] == next_line);
    wire        pf_resp = pf_active && i_mem_valid && (state != REFILL_REQ);
    wire        pf_write_hit = write_push && (push_addr[31:4] == pf_line);

    always @(posedge i_clk) begin
        if (i_rst) begin
            pf_active <= 1'b0;
            pf_valid  <= 1'b0;
            pf_stale  <= 1'b0;
            pf_line   <= 28'b0;
            pf_issued <= 3'b0;
            pf_rcnt   <= 3'b0;
        end else begin
            if (pf_start) begin
                pf_valid <= 1'b0;   // old buffer was used up or is unneeded
                if (!nx_cached) begin
                    pf_active <= 1'b1;
                    pf_stale  <= 1'b0;
                    pf_line   <= next_line;
                    pf_issued <= 3'b0;
                    pf_rcnt   <= 3'b0;
                end
            end else begin
                if (pf_ren && i_mem_ready)
                    pf_issued <= pf_issued + 3'd1;
                if (pf_resp) begin
                    pf_data[pf_rcnt[1:0]] <= i_mem_rdata;
                    pf_rcnt <= pf_rcnt + 3'd1;
                    if (pf_rcnt == 3'd3) begin
                        pf_active <= 1'b0;
                        pf_valid  <= !pf_stale && !pf_write_hit;
                    end
                end
                // A miss to some other line: drop a prefetch that has not
                // sent anything yet rather than make the miss wait for it.
                if (state == WAIT_DRAIN && pf_active && pf_issued == 3'd0 &&
                    pf_line != saved_line)
                    pf_active <= 1'b0;
                // Stores to the prefetched line make its copy out of date.
                if (pf_write_hit) begin
                    pf_valid <= 1'b0;
                    if (pf_active) pf_stale <= 1'b1;
                end
            end
        end
    end

    always @(posedge i_clk) begin
        if (i_rst) begin
            write_head <= 2'b0;
            write_tail <= 2'b0;
            write_count <= 3'b0;
        end else begin
            if (write_push) begin
                write_addr[write_tail] <= push_addr;
                write_data[write_tail] <= push_data;
                write_tail <= write_tail + 2'd1;
            end
            if (write_pop) write_head <= write_head + 2'd1;
            if (write_push && !write_pop) write_count <= write_count + 3'd1;
            else if (!write_push && write_pop) write_count <= write_count - 3'd1;
        end
    end

    always @(posedge i_clk) begin
        if (i_rst) begin
            state <= IDLE;
            saved_addr <= 32'b0;
            saved_wdata <= 32'b0;
            saved_mask <= 4'b0;
            saved_way <= 1'b0;
            saved_write <= 1'b0;
            refill_word <= 2'b0;
            issue_count <= 3'b0;
            last_miss_line <= 28'b0;
            seq_miss <= 1'b0;
            vc_valid <= 4'b0;
            vc_ptr <= 2'b0;

            // Reset the valid and NMRU bits for all 32 sets.
            valid[0] <= 2'b00; lru[0] <= 1'b0;
            valid[1] <= 2'b00; lru[1] <= 1'b0;
            valid[2] <= 2'b00; lru[2] <= 1'b0;
            valid[3] <= 2'b00; lru[3] <= 1'b0;
            valid[4] <= 2'b00; lru[4] <= 1'b0;
            valid[5] <= 2'b00; lru[5] <= 1'b0;
            valid[6] <= 2'b00; lru[6] <= 1'b0;
            valid[7] <= 2'b00; lru[7] <= 1'b0;
            valid[8] <= 2'b00; lru[8] <= 1'b0;
            valid[9] <= 2'b00; lru[9] <= 1'b0;
            valid[10] <= 2'b00; lru[10] <= 1'b0;
            valid[11] <= 2'b00; lru[11] <= 1'b0;
            valid[12] <= 2'b00; lru[12] <= 1'b0;
            valid[13] <= 2'b00; lru[13] <= 1'b0;
            valid[14] <= 2'b00; lru[14] <= 1'b0;
            valid[15] <= 2'b00; lru[15] <= 1'b0;
            valid[16] <= 2'b00; lru[16] <= 1'b0;
            valid[17] <= 2'b00; lru[17] <= 1'b0;
            valid[18] <= 2'b00; lru[18] <= 1'b0;
            valid[19] <= 2'b00; lru[19] <= 1'b0;
            valid[20] <= 2'b00; lru[20] <= 1'b0;
            valid[21] <= 2'b00; lru[21] <= 1'b0;
            valid[22] <= 2'b00; lru[22] <= 1'b0;
            valid[23] <= 2'b00; lru[23] <= 1'b0;
            valid[24] <= 2'b00; lru[24] <= 1'b0;
            valid[25] <= 2'b00; lru[25] <= 1'b0;
            valid[26] <= 2'b00; lru[26] <= 1'b0;
            valid[27] <= 2'b00; lru[27] <= 1'b0;
            valid[28] <= 2'b00; lru[28] <= 1'b0;
            valid[29] <= 2'b00; lru[29] <= 1'b0;
            valid[30] <= 2'b00; lru[30] <= 1'b0;
            valid[31] <= 2'b00; lru[31] <= 1'b0;
        end else begin
            case (state)
                // if miss: start fetch and move to REFILL_REQ state
                // otherwise (hit): update NMRU and write through if store
                IDLE: begin
                    if (request) begin
                        if (hit) begin
                            if (i_req_wen && write_full) begin
                                saved_addr <= i_req_addr;
                                saved_wdata <= i_req_wdata;
                                saved_mask <= i_req_mask;
                                saved_way <= hit1;
                                state <= WAIT_QUEUE;
                            end else begin
                            lru[req_set] <= hit0 ? 1'b1 : 1'b0;
                            if (i_req_wen) begin
                                saved_addr <= i_req_addr;
                                saved_wdata <= i_req_wdata;
                                saved_mask <= i_req_mask;
                                saved_way <= hit1;
                                saved_write <= 1'b1;
                                if (hit1)
                                    datas1[req_set][req_word] <= hit_merged_word;
                                else
                                    datas0[req_set][req_word] <= hit_merged_word;

                            end
                            end
                        end else begin
                            saved_addr <= i_req_addr;
                            saved_wdata <= i_req_wdata;
                            saved_mask <= i_req_mask;
                            saved_write <= i_req_wen;
                            saved_way <= victim;
                            refill_word <= 2'b00;
                            issue_count <= 3'b000;
                            seq_miss <= (req_line == last_miss_line + 28'd1);
                            last_miss_line <= req_line;

                            // Victim cache: keep the line being evicted.
                            if (ev_valid) begin
                                vc_valid[vc_slot]   <= 1'b1;
                                vc_line[vc_slot]    <= ev_line;
                                vc_data[vc_slot][0] <= ev_w0;
                                vc_data[vc_slot][1] <= ev_w1;
                                vc_data[vc_slot][2] <= ev_w2;
                                vc_data[vc_slot][3] <= ev_w3;
                            end else if (vc_hit) begin
                                vc_valid[vc_hidx] <= 1'b0;
                            end
                            if (ev_valid && !vc_hit)
                                vc_ptr <= vc_ptr + 2'd1;

                            if (vc_hit) begin
                                // Swap: the wanted line comes back from the
                                // victim cache in this same cycle (no memory
                                // access, so nothing needs to drain first).
                                if (victim) begin
                                    datas1[req_set][0] <= vc_data[vc_hidx][0];
                                    datas1[req_set][1] <= vc_data[vc_hidx][1];
                                    datas1[req_set][2] <= vc_data[vc_hidx][2];
                                    datas1[req_set][3] <= vc_data[vc_hidx][3];
                                    tags1[req_set] <= req_tag;
                                end else begin
                                    datas0[req_set][0] <= vc_data[vc_hidx][0];
                                    datas0[req_set][1] <= vc_data[vc_hidx][1];
                                    datas0[req_set][2] <= vc_data[vc_hidx][2];
                                    datas0[req_set][3] <= vc_data[vc_hidx][3];
                                    tags0[req_set] <= req_tag;
                                end
                                valid[req_set][victim] <= 1'b1;
                                lru[req_set] <= !victim;
                                state <= i_req_wen ? WRITE_UPDATE : IDLE;
                            end else begin
                                valid[req_set][victim] <= 1'b0;
                                // Prefetch buffer has this line: install it.
                                // Otherwise refill from memory. Either way, wait
                                // first if stores or prefetch reads are pending.
                                state <= (write_pending || pf_active) ? WAIT_DRAIN :
                                         pf_hit_req ? PF_INSTALL : REFILL_REQ;
                            end
                        end
                    end
                end
                // Delayed hit write when the write queue was full.
                WAIT_QUEUE: if (!write_full) begin
                    if (saved_way)
                        datas1[saved_set][saved_word] <= merged_word;
                    else
                        datas0[saved_set][saved_word] <= merged_word;
                    lru[saved_set] <= !saved_way;
                    state <= IDLE;
                end
                // Wait until earlier write-throughs have reached memory.
                WAIT_DRAIN: if (!write_pending && !pf_active)
                    state <= (pf_valid && pf_line == saved_line) ? PF_INSTALL
                                                                 : REFILL_REQ;
                // Copy the prefetched line into the chosen way in one cycle.
                PF_INSTALL: begin
                    if (saved_way) begin
                        datas1[saved_set][0] <= pf_data[0];
                        datas1[saved_set][1] <= pf_data[1];
                        datas1[saved_set][2] <= pf_data[2];
                        datas1[saved_set][3] <= pf_data[3];
                        tags1[saved_set] <= saved_tag;
                    end else begin
                        datas0[saved_set][0] <= pf_data[0];
                        datas0[saved_set][1] <= pf_data[1];
                        datas0[saved_set][2] <= pf_data[2];
                        datas0[saved_set][3] <= pf_data[3];
                        tags0[saved_set] <= saved_tag;
                    end
                    valid[saved_set][saved_way] <= 1'b1;
                    lru[saved_set] <= !saved_way;
                    state <= saved_write ? WRITE_UPDATE : IDLE;
                end
                // Refill: issue word requests whenever memory accepts them,
                // and store responses as they arrive (in order).
                // Once all 4 are in, update line metadata and finish.
                REFILL_REQ: begin
                    if (o_mem_ren && i_mem_ready)
                        issue_count <= issue_count + 3'd1;
                    if (i_mem_valid) begin
                        if (saved_way)
                            datas1[saved_set][refill_word] <= i_mem_rdata;
                        else
                            datas0[saved_set][refill_word] <= i_mem_rdata;
                        if (refill_word == 2'd3) begin
                            if (saved_way) tags1[saved_set] <= saved_tag;
                            else tags0[saved_set] <= saved_tag;
                            valid[saved_set][saved_way] <= 1'b1;
                            lru[saved_set] <= !saved_way;
                            state <= saved_write ? WRITE_UPDATE : IDLE;
                        end else begin
                            refill_word <= refill_word + 2'd1;
                        end
                    end
                end
                // write to correct way at correct word, merging byte mask
                WRITE_UPDATE: if (!write_full) begin
                    if (saved_way)
                        datas1[saved_set][saved_word] <= merged_word;
                    else
                        datas0[saved_set][saved_word] <= merged_word;
                    state <= IDLE;
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule
`default_nettype wire
