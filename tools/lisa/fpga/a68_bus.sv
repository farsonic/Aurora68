// SPDX-License-Identifier: MPL-2.0
//
// a68_bus.sv - Aurora68's probe and information call for an FPGA Lisa, on the 68000's bus: the CPU is not changed.
//
// Backstory (15 December 2026). The owner asked for a colour patch for LisaFPGA, the Lisa 2 in an Artix-7 whose
// 68000 is fx68k. This module sits between the board's data bus and the CPU's data input (fx68k's iEdb). It
// answers the probe (MOVE.L #'A68?',D0 is given 'A68!'), and when the CPU has taken the illegal-instruction
// exception for the word $71A6 it answers the fetches of the handler with nine words of its own that make the call
// and return past the $71A6 (tools/lisa/fpga/a68fpga.py says why, and is the reference: this module follows its
// class Bus state for state). It keeps the colour pair and the palette's changes for a68_plane.sv, and tells it
// when the CPU is serving an interrupt. Written from the model and reviewed by reading; it has not been simulated
// or synthesised (no HDL tools here). Clock: the board's DOTCK, in which fx68k's bus signals change.

module a68_bus (
    input  logic        clk,            // DOTCK
    input  logic        reset_n,
    input  logic [2:0]  fc,             // fx68k FC2..FC0
    input  logic [23:1] addr,           // fx68k eab: the logical word address
    input  logic        as_n,           // fx68k ASn
    input  logic        read,           // fx68k eRWn: 1 for a read
    input  logic [15:0] mem_word,       // what the board puts on the CPU's data input
    input  logic [15:0] cpu_word,       // what the CPU writes (fx68k oEdb)
    output logic [15:0] cpu_in,         // what the CPU is given: to fx68k iEdb in place of mem_word
    input  logic        retrace,        // high during vertical blanking (the board's VA_overflow)
    input  logic        page_changed,   // a68_plane: the screen moved, the plane starts again
    output logic [15:0] pair,           // the pair: foreground colour in the low byte, background in the high
    output logic        plane_on,       // a pair other than the default was set since the plane started
    output logic        in_int,         // the CPU is serving an interrupt
    output logic        pal_we,         // one clock: palette colour pal_index is pal_rgb
    output logic [7:0]  pal_index,
    output logic [23:0] pal_rgb
);

    localparam logic [15:0] PLAIN = 16'h0001;
    localparam logic [15:0] OP_CALL = 16'h71A6;
    localparam logic [15:0] OP_RTE = 16'h4E73;
    localparam logic [23:1] VECTOR4 = 23'h000008;     // byte address $000010
    localparam int LEASE_FRAMES = 120;
    localparam int INT_LIMIT = 40750;                 // 2 ms at 20.375 MHz
    localparam int CALL_LIMIT = 10187520;             // half a second
    localparam int LEVEL = 10;
    localparam int HOST_FPGA = 3;
    localparam logic [8*8-1:0] NAME = "LisaFPGA";
    localparam logic [17*8-1:0] VERSION = "Aurora68 colour 1";

    typedef enum logic [1:0] {IDLE, SEEN, VECTOR, CODE} call_state_t;

    // the call's code (a68fpga.py, CALL_CODE)
    function automatic logic [15:0] call_code(input logic [3:0] i);
        case (i)
            4'd0: call_code = 16'h2F01;     // MOVE.L D1,-(SP)
            4'd1: call_code = 16'h2F00;     // MOVE.L D0,-(SP)
            4'd2: call_code = 16'h201F;     // MOVE.L (SP)+,D0
            4'd3: call_code = 16'h588F;     // ADDQ.L #4,SP
            4'd4: call_code = 16'h54AF;     // ADDQ.L #2,2(SP)
            4'd5: call_code = 16'h0002;
            4'd6: call_code = 16'h4E73;     // RTE
            default: call_code = 16'h4E71;  // NOP
        endcase
    endfunction

    function automatic logic [15:0] text_word(input logic [14:0] word, input int which);
        logic [7:0] hi, lo;
        int i;
        i = word * 2;
        if (which == 0) begin
            hi = (i < 8) ? NAME[8*(7 - i) +: 8] : 8'd0;
            lo = (i + 1 < 8) ? NAME[8*(6 - i) +: 8] : 8'd0;
        end else begin
            hi = (i < 17) ? VERSION[8*(16 - i) +: 8] : 8'd0;
            lo = (i + 1 < 17) ? VERSION[8*(15 - i) +: 8] : 8'd0;
        end
        text_word = {hi, lo};
    endfunction

    function automatic logic [31:0] read_register(input logic [14:0] r);
        if (r == 15'd0)
            read_register = LEVEL;
        else if (r == 15'd6)
            read_register = HOST_FPGA;
        else if (r == 15'd25 || r == 15'd28)
            read_register = 1;
        else if (r == 15'd26)
            read_register = 256;
        else if (r >= 15'd32 && r < 15'd64)
            read_register = {16'd0, text_word(r - 15'd32, 0)};
        else if (r >= 15'd64 && r < 15'd96)
            read_register = {16'd0, text_word(r - 15'd64, 1)};
        else
            read_register = 0;
    endfunction

    // ---------------- state ----------------
    call_state_t state;
    logic [1:0]  probe_n;
    logic [23:1] probe_next;
    logic [23:1] b;
    logic        frame_hi_ok, frame_lo_ok;
    logic [23:1] frame_hi, frame_lo;
    logic [23:1] s0;                    // the exception frame's SR
    logic [31:0] v;                     // the handler's address, from vector 4
    logic        served_rte;
    logic [31:0] d0, d1;
    logic        answered;
    logic [31:0] answer;
    logic [23:0] call_age;
    logic        int_frame_ok;
    logic [23:1] int_frame;
    logic [1:0]  int_writes;
    logic [15:0] int_age;
    logic        rte_seen;
    logic [2:0]  rte_reads;
    logic        hidden;
    logic [6:0]  lease;
    logic        retrace_q;

    // ---------------- this cycle ----------------
    logic prog, sdata, data, iack;
    assign prog = fc[1:0] == 2'b10;
    assign sdata = fc == 3'b101;
    assign data = fc[1:0] == 2'b01;
    assign iack = fc == 3'b111;

    logic [22:0] code_i;
    logic        in_code;
    logic        probe_hit;
    logic        ans_hi, ans_lo;
    assign code_i = addr - v[23:1];      // in words
    assign in_code = state == CODE && !in_int && prog && read && addr >= v[23:1] && code_i < 23'd9;
    assign probe_hit = !in_code && prog && read && probe_n == 2'd2 && addr == probe_next && mem_word == 16'h383F;
    assign ans_hi = state == CODE && !in_int && data && read && addr == s0 - 23'd4;
    assign ans_lo = state == CODE && !in_int && data && read && addr == s0 - 23'd3 && answered;

    // the call made with the D0 and D1 pushed (a68fpga.py, Bus.call)
    logic [31:0] call_value;
    logic        set_pair_en, hidden_set, hidden_clear, palette_en;
    logic [15:0] new_pair;
    always_comb begin
        logic [14:0] r;
        logic [15:0] val;
        r = d0[14:0];
        val = d1[15:0];
        call_value = read_register(r);
        set_pair_en = 1'b0;
        hidden_set = 1'b0;
        hidden_clear = 1'b0;
        palette_en = 1'b0;
        new_pair = PLAIN;
        if (d0[15]) begin
            if (r == 15'd25) begin
                call_value = (val > 16'hFF) ? 0 : 1;
                set_pair_en = val <= 16'hFF;
                new_pair = {4'd0, val[7:4], 4'd0, val[3:0]};
            end else if (r == 15'd26) begin
                call_value = 1;
                set_pair_en = 1'b1;
                new_pair = val;
            end else if (r == 15'd27) begin
                call_value = (d1[31:24] < 8) ? 0 : 1;
                palette_en = d1[31:24] >= 8;
            end else if (r == 15'd28) begin
                if (val > 1) begin
                    call_value = 0;
                end else if (val == 0) begin
                    call_value = 1;
                    hidden_clear = 1'b1;
                end else if (pair == PLAIN) begin
                    call_value = 0;
                end else begin
                    call_value = 1;
                    hidden_set = 1'b1;
                end
            end
        end
    end

    always_comb begin
        if (in_code)
            cpu_in = call_code(code_i[3:0]);
        else if (probe_hit)
            cpu_in = 16'h3821;
        else if (ans_hi)
            cpu_in = answered ? answer[31:16] : call_value[31:16];
        else if (ans_lo)
            cpu_in = answer[15:0];
        else
            cpu_in = mem_word;
    end

    // ---------------- the end of each bus cycle ----------------
    logic        as_q;
    logic [2:0]  l_fc;
    logic [23:1] l_addr;
    logic        l_read;
    logic [15:0] l_mem, l_cpu, l_seen;
    logic        l_in_code, l_probe_hit, l_ans_hi;
    logic [3:0]  l_code_i;

    always_ff @(posedge clk) begin
        as_q <= as_n;
        if (!as_n) begin
            l_fc <= fc;
            l_addr <= addr;
            l_read <= read;
            l_mem <= mem_word;
            l_cpu <= cpu_word;
            l_seen <= cpu_in;
            l_in_code <= in_code;
            l_probe_hit <= probe_hit;
            l_ans_hi <= ans_hi;
            l_code_i <= code_i[3:0];
        end
    end

    wire cycle_end = !as_q && as_n;
    wire l_prog = l_fc[1:0] == 2'b10;
    wire l_sdata = l_fc == 3'b101;
    wire l_data = l_fc[1:0] == 2'b01;
    wire [22:0] l_rte_i = l_addr - int_frame;

    always_ff @(posedge clk) begin
        pal_we <= 1'b0;
        retrace_q <= retrace;
        if (!reset_n) begin
            state <= IDLE;
            probe_n <= 2'd0;
            in_int <= 1'b0;
            rte_seen <= 1'b0;
            pair <= PLAIN;
            hidden <= 1'b0;
            lease <= 7'd0;
            plane_on <= 1'b0;
            answered <= 1'b0;
            served_rte <= 1'b0;
        end else begin
            // time
            if (in_int) begin
                int_age <= int_age + 16'd1;
                if (int_age > INT_LIMIT)
                    in_int <= 1'b0;
            end
            if (state != IDLE) begin
                call_age <= call_age + 24'd1;
                if (call_age > CALL_LIMIT)
                    state <= IDLE;
            end
            if (retrace && !retrace_q && pair != PLAIN) begin
                if (lease <= 7'd1) begin
                    pair <= PLAIN;
                    hidden <= 1'b0;
                    lease <= 7'd0;
                end else begin
                    lease <= lease - 7'd1;
                end
            end
            if (page_changed)
                plane_on <= 1'b0;

            if (cycle_end) begin
                if (l_fc == 3'b111) begin
                    // an interrupt acknowledged: the outermost is tracked
                    if (!in_int) begin
                        in_int <= 1'b1;
                        int_frame_ok <= 1'b0;
                        int_writes <= 2'd0;
                        int_age <= 16'd0;
                        rte_seen <= 1'b0;
                        rte_reads <= 3'd0;
                    end
                end else if (l_prog && l_read) begin
                    // a fetch: the call's code, the opcode noted, the probe (a68fpga.py, Bus._fetch)
                    logic exit_code;
                    exit_code = state == CODE && !in_int && !l_in_code && served_rte;
                    if (l_in_code && l_code_i == 4'd6)
                        served_rte <= 1'b1;
                    if (exit_code)
                        state <= IDLE;
                    if (!l_in_code && l_mem == OP_CALL && (state == IDLE || state == SEEN || exit_code)) begin
                        state <= SEEN;
                        b <= l_addr;
                        frame_hi_ok <= 1'b0;
                        frame_lo_ok <= 1'b0;
                        call_age <= 24'd0;
                    end
                    if (!l_in_code) begin
                        logic [1:0] n;
                        n = (probe_n != 2'd0 && l_addr != probe_next) ? 2'd0 : probe_n;
                        if ((n == 2'd0 && l_mem == 16'h203C) || (n == 2'd1 && l_mem == 16'h4136) ||
                            (n == 2'd2 && l_mem == 16'h383F)) begin
                            probe_n <= (n == 2'd2) ? 2'd0 : n + 2'd1;
                        end else begin
                            probe_n <= (l_mem == 16'h203C) ? 2'd1 : 2'd0;
                        end
                        probe_next <= l_addr + 23'd1;
                    end
                    if (in_int && l_seen == l_mem && l_mem == OP_RTE && l_fc == 3'b110) begin
                        rte_seen <= 1'b1;
                        rte_reads <= 3'd0;
                    end
                end else begin
                    // data: the end of an interrupt, its frame, the call's frame and pushes
                    logic rte_done;
                    rte_done = 1'b0;
                    if (l_sdata && in_int && rte_seen && int_frame_ok) begin
                        if (l_read && l_addr >= int_frame && l_rte_i < 3) begin
                            if ((rte_reads | (3'b001 << l_rte_i[1:0])) == 3'b111) begin
                                in_int <= 1'b0;
                                rte_seen <= 1'b0;
                                rte_done = 1'b1;
                            end
                            rte_reads <= rte_reads | (3'b001 << l_rte_i[1:0]);
                        end else begin
                            rte_reads <= 3'd0;
                        end
                    end
                    if (!l_read && l_sdata && in_int && int_writes != 2'd3) begin
                        int_writes <= int_writes + 2'd1;
                        if (!int_frame_ok || l_addr < int_frame)
                            int_frame <= l_addr;
                        int_frame_ok <= 1'b1;
                    end
                    if (!rte_done && !(in_int && rte_seen && int_frame_ok && l_sdata && l_read && l_addr >= int_frame &&
                                       l_rte_i < 3)) begin
                        if (state == SEEN && !l_read && l_sdata && !in_int) begin
                            if (l_cpu == {8'd0, b[23:16]}) begin             // the PC pushed: B's high word
                                frame_hi <= l_addr;
                                frame_hi_ok <= 1'b1;
                            end
                            if (l_cpu == {b[15:1], 1'b0}) begin              // and its low word
                                frame_lo <= l_addr;
                                frame_lo_ok <= 1'b1;
                            end
                        end else if (state == SEEN && l_read && l_sdata && l_addr == VECTOR4 && !in_int) begin
                            if (frame_hi_ok && frame_lo_ok && frame_lo == frame_hi + 23'd1) begin
                                s0 <= frame_hi - 23'd1;
                                v[31:16] <= l_mem;
                                state <= VECTOR;
                            end else begin
                                state <= IDLE;
                            end
                        end else if (state == VECTOR && l_read && l_sdata && l_addr == VECTOR4 + 23'd1) begin
                            v[15:0] <= l_mem;
                            state <= CODE;
                            served_rte <= 1'b0;
                            answered <= 1'b0;
                            call_age <= 24'd0;
                        end else if (state == CODE && !in_int && l_data) begin
                            if (!l_read && l_addr == s0 - 23'd2)
                                d1[31:16] <= l_cpu;
                            else if (!l_read && l_addr == s0 - 23'd1)
                                d1[15:0] <= l_cpu;
                            else if (!l_read && l_addr == s0 - 23'd4)
                                d0[31:16] <= l_cpu;
                            else if (!l_read && l_addr == s0 - 23'd3)
                                d0[15:0] <= l_cpu;
                            else if (l_ans_hi && !answered) begin
                                answered <= 1'b1;
                                answer <= call_value;
                                if (set_pair_en) begin
                                    pair <= new_pair;
                                    if (new_pair != PLAIN) begin
                                        plane_on <= 1'b1;
                                        lease <= LEASE_FRAMES;
                                    end else begin
                                        hidden <= 1'b0;
                                    end
                                    in_int <= 1'b0;
                                end
                                if (hidden_set)
                                    hidden <= 1'b1;
                                if (hidden_clear)
                                    hidden <= 1'b0;
                                if (palette_en) begin
                                    pal_we <= 1'b1;
                                    pal_index <= d1[31:24];
                                    pal_rgb <= d1[23:0];
                                end
                            end
                        end
                    end
                end
            end
        end
    end

endmodule
