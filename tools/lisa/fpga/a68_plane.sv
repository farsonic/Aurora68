// SPDX-License-Identifier: MPL-2.0
//
// a68_plane.sv - Aurora68's colour plane for an FPGA Lisa: a colour and a bit for each of the screen's pixels,
// stamped as the screen is written, and looked up as the HDMI output draws it.
//
// Backstory (15 December 2026). The owner asked for a colour patch for LisaFPGA. On the Pi the plane is compared
// with the screen at each retrace (lisa_board.c, colourScan); here every write to memory passes the memory board's
// SRAM pins, so the plane is stamped as each write happens, with the pair a68_bus.sv holds at that moment: exact,
// and nothing to scan. The rules are a68fpga.py's class Plane, which fpgatest.py tests; this module follows it.
// Written from the model and reviewed by reading; it has not been simulated or synthesised (no HDL tools here).
//
// Sizes, on an Artix-7 100T: the plane is 720 x 364 pixels of 9 bits (a colour and the pixel's bit when it was
// stamped), 262,144 entries: 64 of its 135 block RAMs of 36 Kb. The shadow of the screen (16,384 words) is 8 more,
// the palette (256 x 24 bits) one of 18 Kb. Only ROM H's screen (720 x 364) is coloured; with the 3A ROMs the
// output stays black and white.
//
// Clocks: clk is the board's DOTCK (the SRAM pins and a68_bus.sv change in it); clk_pixel is the HDMI pixel clock.
// The plane and the palette are written in the first and read in the second, as simple dual-port block RAMs.

module a68_plane (
    input  logic        clk,            // DOTCK
    input  logic        reset_n,
    // the memory board's SRAM pins: every write to memory
    input  logic        sram_ce_n,
    input  logic        sram_we_n,
    input  logic        sram_uds_n,
    input  logic        sram_lds_n,
    input  logic [20:1] sram_a,
    input  logic [15:0] sram_d,
    // the screen's 32 KB page (the video address latch, A20..A15)
    input  logic [5:0]  page,
    // from a68_bus.sv
    input  logic [15:0] pair,
    input  logic        plane_on,
    input  logic        in_int,
    output logic        page_changed,
    input  logic        pal_we,
    input  logic [7:0]  pal_index,
    input  logic [23:0] pal_rgb,
    // the HDMI output: the pixel's number (y * 720 + x) in, three clk_pixel later whether to show it in colour
    input  logic        clk_pixel,
    input  logic [17:0] px,
    input  logic        px_membit,      // three clocks later: the pixel's bit in memory (1 black)
    output logic        px_show,        // combinational from px_membit: show px_rgb rather than black or white
    output logic [23:0] px_rgb
);

    localparam logic [15:0] PLAIN = 16'h0001;

    function automatic logic [23:0] default_colour(input logic [7:0] i);
        int c, r, g, b;
        case (i)
            8'd0: default_colour = 24'hffffff;  8'd1: default_colour = 24'h000000;
            8'd2: default_colour = 24'hfcf305;  8'd3: default_colour = 24'hf20884;
            8'd4: default_colour = 24'hdd0806;  8'd5: default_colour = 24'h02abea;
            8'd6: default_colour = 24'h1fb714;  8'd7: default_colour = 24'h0000d4;
            8'd8: default_colour = 24'hff6403;  8'd9: default_colour = 24'h4600a5;
            8'd10: default_colour = 24'h006411; 8'd11: default_colour = 24'h562c05;
            8'd12: default_colour = 24'h90713a; 8'd13: default_colour = 24'hc0c0c0;
            8'd14: default_colour = 24'h808080; 8'd15: default_colour = 24'h404040;
            default: begin
                if (i < 8'd232) begin
                    c = i - 16;
                    r = c / 36;
                    g = (c / 6) % 6;
                    b = c % 6;
                    default_colour = {8'(r * 8'h33), 8'(g * 8'h33), 8'(b * 8'h33)};
                end else begin
                    c = 8 + 10 * (i - 232);
                    default_colour = {8'(c), 8'(c), 8'(c)};
                end
            end
        endcase
    endfunction

    // ---------------- memories ----------------
    (* ram_style = "block" *) logic [8:0]  plane [0:262143];     // {bit, colour}
    (* ram_style = "block" *) logic [15:0] shadow [0:16383];
    (* ram_style = "block" *) logic [23:0] palette [0:255];

    initial begin
        for (int i = 0; i < 256; i++)
            palette[i] = default_colour(8'(i));
    end

    // ---------------- writes to the screen, as they happen ----------------
    logic        wr_act, wr_act_q;
    logic [20:1] wr_a;
    logic [15:0] wr_d;
    logic [1:0]  wr_lanes;
    assign wr_act = !sram_ce_n && !sram_we_n;

    // a queue of writes, with the state they were made in: {offset, data, lanes, stamp, pair}
    localparam int QBITS = 14 + 16 + 2 + 1 + 16;
    logic [QBITS-1:0] queue [0:15];
    logic [3:0]  q_head, q_tail;
    wire         q_empty = q_head == q_tail;

    logic        sweeping;
    logic [17:0] sweep_at;
    logic [8:0]  pal_sweep;
    logic        pal_sweeping;
    logic [5:0]  page_q;

    always_ff @(posedge clk) begin
        wr_act_q <= wr_act;
        page_changed <= 1'b0;
        if (wr_act) begin
            wr_a <= sram_a;
            wr_d <= sram_d;
            wr_lanes <= {!sram_uds_n, !sram_lds_n};
        end
        if (!reset_n) begin
            q_tail <= 4'd0;
            page_q <= page;
        end else begin
            if (page != page_q) begin
                page_q <= page;
                page_changed <= 1'b1;
            end
            if (wr_act_q && !wr_act && wr_a[20:15] == page_q)
                begin
                    queue[q_tail] <= {wr_a[14:1], wr_d, wr_lanes, plane_on && !in_int && !sweeping, pair};
                    q_tail <= q_tail + 4'd1;
                end
        end
    end

    // one write at a time: the shadow read, then sixteen pixels
    typedef enum logic [1:0] {S_IDLE, S_READ, S_STAMP} stamp_state_t;
    stamp_state_t st;
    logic [13:0] o;
    logic [15:0] o_data, o_mask, o_new, o_changed;
    logic        o_stamp;
    logic [15:0] o_pair;
    logic [15:0] shadow_q;
    logic [3:0]  k;
    logic        plane_we;
    logic [17:0] plane_wa;
    logic [8:0]  plane_wd;

    always_ff @(posedge clk) begin
        shadow_q <= shadow[o];
        if (!reset_n) begin
            st <= S_IDLE;
            q_head <= 4'd0;
        end else begin
            case (st)
                S_IDLE: if (!q_empty) begin
                    {o, o_data, o_mask[1:0], o_stamp, o_pair} <= queue[q_head];
                    q_head <= q_head + 4'd1;
                    st <= S_READ;
                end
                S_READ: begin
                    // shadow_q is the word as it was (read with o last clock)
                    logic [15:0] mask, nw;
                    mask = {{8{o_mask[1]}}, {8{o_mask[0]}}};
                    nw = (shadow_q & ~mask) | (o_data & mask);
                    shadow[o] <= nw;
                    o_new <= nw;
                    o_changed <= (shadow_q ^ nw) & mask;
                    o_mask <= mask;
                    k <= 4'd0;
                    st <= o_stamp ? S_STAMP : S_IDLE;
                end
                S_STAMP: begin
                    k <= k + 4'd1;
                    if (k == 4'd15)
                        st <= S_IDLE;
                end
                default: st <= S_IDLE;
            endcase
        end
    end

    // the pixel k of the word being stamped (a68fpga.py, Plane.write)
    always_comb begin
        logic bit_now, changed, in_mask;
        bit_now = o_new[15 - k];
        changed = o_changed[15 - k];
        in_mask = o_mask[15 - k];
        plane_wa = {o, k};
        if (o_pair != PLAIN) begin
            plane_we = st == S_STAMP && changed;
            plane_wd = {bit_now, bit_now ? o_pair[7:0] : o_pair[15:8]};
        end else begin
            plane_we = st == S_STAMP && in_mask && (changed || bit_now);
            plane_wd = {bit_now, 7'd0, bit_now};
        end
    end

    // the plane's write port: the stamps, or the sweep that starts it again (every pixel plain)
    always_ff @(posedge clk) begin
        if (!reset_n || page_changed) begin
            sweeping <= 1'b1;
            sweep_at <= 18'd0;
        end else if (plane_we) begin
            plane[plane_wa] <= plane_wd;
        end else if (sweeping) begin
            plane[sweep_at] <= 9'd0;
            sweep_at <= sweep_at + 18'd1;
            if (sweep_at == 18'h3FFFF)
                sweeping <= 1'b0;
        end
    end

    // the palette: a reset puts it back as lisa_board.c's colourPaletteDefault leaves it
    always_ff @(posedge clk) begin
        if (!reset_n) begin
            pal_sweeping <= 1'b1;
            pal_sweep <= 9'd0;
        end else if (pal_we) begin
            palette[pal_index] <= pal_rgb;
        end else if (pal_sweeping) begin
            palette[pal_sweep[7:0]] <= default_colour(pal_sweep[7:0]);
            pal_sweep <= pal_sweep + 9'd1;
            if (pal_sweep == 9'd255)
                pal_sweeping <= 1'b0;
        end
    end

    // ---------------- what is shown ----------------
    (* ASYNC_REG = "TRUE" *) logic on_1, on_2;
    logic [8:0]  e1, e2, e3;
    logic [23:0] rgb2, rgb3;
    always_ff @(posedge clk_pixel) begin
        on_1 <= plane_on && !sweeping;
        on_2 <= on_1;
        e1 <= plane[px];
        e2 <= e1;
        rgb2 <= palette[e1[7:0]];
        e3 <= e2;
        rgb3 <= rgb2;
    end
    assign px_show = on_2 && e3[8] == px_membit && e3[7:0] != {7'd0, px_membit};
    assign px_rgb = rgb3;

endmodule
