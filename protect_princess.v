// Top level: VGA output + PS/2 KEYBOARD.
//
// Controls
//   Arrow keys : move the cursor one grid square (hold to keep moving)
//   1 2 3 4    : pick a character (1 Giant, 2 Knight, 3 Wizard, 4 Archer)
//   Enter      : buy the picked character and place it on the cursor's square
//   Space      : start the next round
//   Delete     : sell the character on the cursor's square for 2/3 of its
//                price (Backspace works too)
//
// Castle health: 20, shown on LEDR9-LEDR0, 2 health points per LED:
// LED on = 2 points, LED blinking = 1 point, LED off = 0 points.
// (20 health = all 10 on; 15 health = 7 on, the 8th blinking, 2 off.)
// A balloon that reaches the castle takes away as many health points as it
// has layers left (red 1 ... black 6). At 0 health the game is over: the
// game freezes and the screen turns red. Press KEY0 to start again.
//
// Rounds: LAST_ROUND (15) rounds, shown on HEX5-HEX4. Between rounds the round
// number blinks: press Space to start it. The round's balloons then come out on
// their own; the round is over when every balloon has popped or reached the
// castle. Clear the last round and you win: the game freezes and the screen turns
// green. Edit the round table (wave_of / gap_of) to change the difficulty.
//
// Picked character: the cursor box is drawn in that character's color
// (brown Giant, grey Knight, purple Wizard, green Archer), and turns red
// where you can't place it or can't afford it.
//
// Money (shown on HEX3-HEX0, 0 to 9999)
// Start with START_MONEY. Every layer knocked off a balloon pays
// MONEY_PER_LAYER, even if the balloon later reaches the castle.
// (A black balloon popped all the way pays 6 x MONEY_PER_LAYER.)
//
// Characters cost: Giant $100, Knight $200, Wizard $300, Archer $250.
// Enter does nothing if you can't afford the picked character.
// Selling pays back 2/3 of the character's price (rounded down).
//
// Balloons: up to 16 on the road at once. Each one that pops pays its own reward.
//
// Screen = 640x480 = 20 x 15 squares of 32x32 pixels.


module protect_princess (
    input  wire        CLOCK_50,
    input  wire [8:0]  KEY,          // KEY[0] = reset (pressed = low)
    inout  wire        PS2_CLK,
    inout  wire        PS2_DAT,
    output reg  [9:0]  LEDR,         // castle health: 2 points per LED (20 max)
    output wire [6:0]  HEX0,         // money, ones
    output wire [6:0]  HEX1,         // money, tens
    output wire [6:0]  HEX2,         // money, hundreds
    output wire [6:0]  HEX3,         // money, thousands
    output wire [6:0]  HEX4,         // round, ones
    output wire [6:0]  HEX5,         // round, tens
    output wire        VGA_CLK,
    output wire        VGA_HS,
    output wire        VGA_VS,
    output wire        VGA_BLANK_N,
    output wire        VGA_SYNC_N,
    output wire [7:0]  VGA_R,
    output wire [7:0]  VGA_G,
    output wire [7:0]  VGA_B
);


    // ---------------- Testing hack ----------------
    // Hold KEY[3] (active low, like KEY[0]) to set money to MAX_MONEY.
    // See the money register further down. Remove before handing in.
	 
    wire cheat_max_money = !KEY[3];

    // ---------------- Tuning knobs ----------------
    localparam [13:0] START_MONEY = 14'd450;
    localparam [6:0]  MONEY_PER_LAYER = 7'd2;   // $ for each layer knocked off (0-127)
    localparam [13:0] MAX_MONEY   = 14'd9999;   // most the 4 displays can show
    localparam [4:0]  START_HEALTH = 5'd20;     // 2 points per LED
    localparam [3:0]  LAST_ROUND   = 4'd15;

    // ---- Round table ----
    // How many of each balloon a round sends, 0-15 of each, packed as
    //   {black, pink, yellow, green, blue, red}  (4 bits each).
    // They come out weakest first: all the reds, then blues, and so on.
	 
    function [23:0] wave_of(input [3:0] rnd);
        case (rnd)        //  black pink yellow green  blue   red
            4'd1:  wave_of = {4'd0, 4'd0, 4'd0, 4'd0, 4'd1,  4'd4};		 // 5
            4'd2:  wave_of = {4'd0, 4'd0, 4'd0, 4'd0, 4'd3,  4'd6};		 // 9
            4'd3:  wave_of = {4'd0, 4'd0, 4'd0, 4'd2, 4'd5,  4'd5};		 // 12
            4'd4:  wave_of = {4'd0, 4'd0, 4'd1, 4'd4, 4'd6,  4'd4};		 // 15
            4'd5:  wave_of = {4'd0, 4'd0, 4'd3, 4'd6, 4'd6,  4'd0};		 // 15
            4'd6:  wave_of = {4'd0, 4'd2, 4'd5, 4'd6, 4'd4,  4'd0};		 // 17
            4'd7:  wave_of = {4'd1, 4'd4, 4'd6, 4'd6, 4'd0,  4'd0};		 // 17
            4'd8:  wave_of = {4'd2, 4'd5, 4'd8, 4'd4, 4'd0,  4'd0};		 // 19
            4'd9:  wave_of = {4'd4, 4'd7, 4'd8, 4'd0, 4'd0,  4'd0};		 // 19
            4'd10: wave_of = {4'd8, 4'd8, 4'd6, 4'd0, 4'd0,  4'd0};		 // 24
				4'd11: wave_of = {4'd10, 4'd8,  4'd6,  4'd2,  4'd0,  4'd0};  // 26
            4'd12: wave_of = {4'd11, 4'd9,  4'd6,  4'd2,  4'd0,  4'd0};  // 28
            4'd13: wave_of = {4'd12, 4'd10, 4'd6,  4'd0,  4'd0,  4'd0};  // 28
            4'd14: wave_of = {4'd14, 4'd10, 4'd5,  4'd0,  4'd0,  4'd0};  // 29
            4'd15: wave_of = {4'd15, 4'd12, 4'd4,  4'd0,  4'd0,  4'd0};  // 31
            default: wave_of = 24'd0;
        endcase
    endfunction

    // Game ticks (120 per second) between balloons: shorter will be harder.
    function [6:0] gap_of(input [3:0] rnd);
        case (rnd)
            4'd1:    gap_of = 7'd90;    // 0.75 s
            4'd2:    gap_of = 7'd72;
            4'd3:    gap_of = 7'd66;
            4'd4:    gap_of = 7'd60;    // 0.5 s
            4'd5:    gap_of = 7'd54;
            4'd6:    gap_of = 7'd48;
            4'd7:    gap_of = 7'd45;
            4'd8:    gap_of = 7'd42;
            4'd9:    gap_of = 7'd38;
            default: gap_of = 7'd34;    // rounds 10-15: about 0.28 s
        endcase
    endfunction

    function [13:0] cost_of(input [2:0] t);
        case (t)
            3'd1:    cost_of = 14'd100;   // Giant
            3'd2:    cost_of = 14'd200;   // Knight
            3'd3:    cost_of = 14'd300;   // Wizard
            3'd4:    cost_of = 14'd250;   // Archer
            default: cost_of = 14'd0;
        endcase
    endfunction

    // Selling: 2/3 (rounded down) of the price.
    function [13:0] refund_of(input [2:0] t);
        case (t)
            3'd1:    refund_of = 14'd66;    // Giant  $100
            3'd2:    refund_of = 14'd133;   // Knight $200
            3'd3:    refund_of = 14'd200;   // Wizard $300
            3'd4:    refund_of = 14'd166;   // Archer $250
            default: refund_of = 14'd0;
        endcase
    endfunction

    // ---------------- VGA ----------------
    wire [9:0] x, y;
    wire       video_on;
    reg  [7:0] r, g, b;

    // Positional connection
    vga_controller u_vga (
        CLOCK_50,       // clk_sys
        KEY[0],         // reset_n
        r,              // r_in
        g,              // g_in
        b,              // b_in
        VGA_CLK,        // vga_clk
        VGA_HS,         // vga_hsync
        VGA_VS,         // vga_vsync
        VGA_BLANK_N,    // vga_blank_n
        VGA_SYNC_N,     // vga_sync_n
        VGA_R,          // r_out
        VGA_G,          // g_out
        VGA_B,          // b_out
        x,              // pixel_x
        y,              // pixel_y
        video_on        // video_on
    );

    // ---------------- Keyboard ----------------
    wire [7:0] scan_code;
    wire       scan_ready;

    ps2_receiver keyboard_rx (
        .clk(CLOCK_50),
        .reset_n(KEY[0]),
        .ps2_clk(PS2_CLK),
        .ps2_data(PS2_DAT),
        .scan_code(scan_code),
        .scan_ready(scan_ready)
    );

    // These stay HIGH for as long as the key is held down.
    wire up_held, down_held, left_held, right_held, enter_held;
    wire num1_held, num2_held, num3_held, num4_held, num5_held;
    wire space_held, del_held;

    keyboard_decoder keyboard (
        CLOCK_50,
        KEY[0],
        scan_code,
        scan_ready,
        up_held,
        down_held,
        left_held,
        right_held,
        enter_held,
        num1_held,
        num2_held,
        num3_held,
        num4_held,
        num5_held,
        space_held,
        del_held
    );

    // Turn each "held" signal into a one-clock pulse when the key goes down.
    reg  [11:0] keys_prev;
    wire [11:0] keys_now = {num5_held, del_held, space_held, num4_held, num3_held, num2_held, num1_held,
                            enter_held, right_held, left_held, down_held, up_held};
    always @(posedge CLOCK_50 or negedge KEY[0]) begin
        if (!KEY[0]) keys_prev <= 12'd0;
        else         keys_prev <= keys_now;
    end
    wire [11:0] key_tap = keys_now & ~keys_prev;

    wire up_tap    = key_tap[0];
    wire down_tap  = key_tap[1];
    wire left_tap  = key_tap[2];
    wire right_tap = key_tap[3];
    wire enter_tap = key_tap[4];
    wire num1_tap  = key_tap[5];
    wire num2_tap  = key_tap[6];
    wire num3_tap  = key_tap[7];
    wire num4_tap  = key_tap[8];
    wire space_tap = key_tap[9];
    wire del_tap   = key_tap[10];

    // Hold an arrow: wait 0.3 s, then repeat every 0.1 s
    wire any_arrow = up_held | down_held | left_held | right_held;
    reg [24:0] hold_cnt;
    reg        repeat_tick;
    always @(posedge CLOCK_50 or negedge KEY[0]) begin
        if (!KEY[0]) begin
            hold_cnt    <= 0;
            repeat_tick <= 0;
        end else begin
            repeat_tick <= 0;
            if (!any_arrow)
                hold_cnt <= 0;
            else if (hold_cnt == 25'd15_000_000) begin   // 0.3 s at 50 MHz
                hold_cnt    <= 25'd10_000_000;           // next step in 0.1 s
                repeat_tick <= 1;
            end else
                hold_cnt <= hold_cnt + 1'b1;
        end
    end

    wire up_move    = up_tap    | (up_held    & repeat_tick);
    wire down_move  = down_tap  | (down_held  & repeat_tick);
    wire left_move  = left_tap  | (left_held  & repeat_tick);
    wire right_move = right_tap | (right_held & repeat_tick);

    // ---------------- Track: which squares are road or castle (Map 1) ----------------
    // 1 = road or castle, nothing can be placed there. Bit 0 = column 0 (left edge),
    // so each row reads mirrored compared with the screen.
    // Castle = columns 17-19, rows 3-7; the road ends under its door (row 8).
	 
    reg [19:0] track_row [0:14];
    initial begin
        track_row[ 0] = 20'b00000000000000000000;
        track_row[ 1] = 20'b00000000000000000000;
        track_row[ 2] = 20'b00000000000000111111;
        track_row[ 3] = 20'b11100000000000100000;
        track_row[ 4] = 20'b11101111110000100000;
        track_row[ 5] = 20'b11101000010000100000;
        track_row[ 6] = 20'b11101000010000100000;
        track_row[ 7] = 20'b11101000010000100000;
        track_row[ 8] = 20'b01111000010000100000;
        track_row[ 9] = 20'b00000000010000100000;
        track_row[10] = 20'b00000000010000100000;
        track_row[11] = 20'b00000000011111100000;
        track_row[12] = 20'b00000000000000000000;
        track_row[13] = 20'b00000000000000000000;
        track_row[14] = 20'b00000000000000000000;
    end

    // ---------------- Cursor, character pick, and the board ----------------
    reg [4:0] cursor_x;     // column 0-19
    reg [3:0] cursor_y;     // row 0-14
    reg [2:0] selected;     // 1 Giant, 2 Knight, 3 Wizard, 4 Archer

    // Where characters stand comes from characters.v
    wire       cursor_taken;
    wire       cursor_on_track   = track_row[cursor_y][cursor_x];
    wire       cursor_cell_empty = !cursor_taken;

    always @(posedge CLOCK_50 or negedge KEY[0]) begin
        if (!KEY[0]) begin
            cursor_x <= 5'd10;
            cursor_y <= 4'd7;
            selected <= 3'd1;
        end else begin
            if (up_move    && cursor_y > 0)  cursor_y <= cursor_y - 1'b1;
            if (down_move  && cursor_y < 14) cursor_y <= cursor_y + 1'b1;
            if (left_move  && cursor_x > 0)  cursor_x <= cursor_x - 1'b1;
            if (right_move && cursor_x < 19) cursor_x <= cursor_x + 1'b1;

            if (num1_tap) selected <= 3'd1;
            if (num2_tap) selected <= 3'd2;
            if (num3_tap) selected <= 3'd3;
            if (num4_tap) selected <= 3'd4;
        end
    end

    // ---------------- Money ----------------
    reg  [13:0] money;
    wire [13:0] sel_cost   = cost_of(selected);
    wire        can_afford = (money >= sel_cost);
    wire        chars_full;

    // A character is bought and placed only if the square is free grass,
    // there is a free character slot, and there is enough money.
    wire game_over;                 // castle health is 0
    wire game_won;                  // last round cleared 
    wire frozen = game_over | game_won;

    wire place_ok = enter_tap && !cursor_on_track && cursor_cell_empty &&
                    !chars_full && can_afford && !frozen;

    // Selling: Delete on a square with a character on it.
    wire [2:0] cursor_type;         // character on the cursor's square (0 = none)
    wire sell_ok = del_tap && cursor_taken && !frozen;

    // ---------------- Game tick: 120 per second ----------------
    // Stops when the game is lost or won, which freezes balloons and characters.
    reg [18:0] tick_cnt;
    reg        game_tick;
    always @(posedge CLOCK_50 or negedge KEY[0]) begin
        if (!KEY[0]) begin
            tick_cnt  <= 0;
            game_tick <= 0;
        end else if (tick_cnt == 19'd416_666) begin
            tick_cnt  <= 0;
            game_tick <= !frozen;
        end else begin
            tick_cnt  <= tick_cnt + 1'b1;
            game_tick <= 0;
        end
    end

    // ---------------- Balloons ----------------
    // Up to NB balloons can be on the road at once. The round controller
    // below sends them, using the first free balloon, and only once the last
    // one has moved away from the entrance.
    localparam NB = 16;

    reg  [2:0]       next_type;
    wire [NB-1:0]    b_active, b_end, b_popped;
    wire [NB*10-1:0] b_x, b_y;
    wire [NB*11-1:0] b_prog;
    wire [NB*7-1:0]  b_reward;
    wire [NB*12-1:0] b_rgb;
    wire [NB-1:0]    b_flash;
    wire [NB*6-1:0]  b_hp;            // layers left on each balloon
    wire [NB*4-1:0]  b_layers_off;    // layers knocked off this clock, per balloon
    wire             char_hit;
    wire [3:0]       char_hit_id;
    wire [3:0]       char_dmg;

    // first free balloon, and is the entrance clear
    reg  [3:0] free_id;
    reg        free_found;
    reg        entrance_clear;
    integer    n;
    always @(*) begin
        free_id        = 3'd0;
        free_found     = 1'b0;
        entrance_clear = 1'b1;
        for (n = NB - 1; n >= 0; n = n - 1) begin
            if (!b_active[n]) begin
                free_id    = n;            // lowest free number wins (loop runs downward)
                free_found = 1'b1;
            end
            if (b_active[n] && (b_prog[n*11 +: 11] < 11'd32))
                entrance_clear = 1'b0;
        end
    end

    // ---------------- Round controller ----------------
    //   READY : between rounds, waiting for Space
    //   SEND  : sending this round's balloons, weakest type first
    //   CLEAR : all sent, waiting for the last ones to pop or reach the castle
    //   WON   : the last round cleared
	 
    localparam [1:0] S_READY = 2'd0, S_SEND = 2'd1, S_CLEAR = 2'd2, S_WON = 2'd3;

    reg [1:0]  rstate;
    reg [3:0]  round;          // 1-15: the round being played, or the next one
    reg [23:0] wave;           // counts left, {black,pink,yellow,green,blue,red}
    reg [6:0]  gap_cnt;        // ticks until the next balloon may go

    // the weakest type that still has balloons left in this round
    always @(*) begin
        if      (wave[3:0]   != 4'd0) next_type = 3'd0;   // red
        else if (wave[7:4]   != 4'd0) next_type = 3'd1;   // blue
        else if (wave[11:8]  != 4'd0) next_type = 3'd2;   // green
        else if (wave[15:12] != 4'd0) next_type = 3'd3;   // yellow
        else if (wave[19:16] != 4'd0) next_type = 3'd4;   // pink
        else                          next_type = 3'd5;   // black
    end

    wire wave_empty = (wave == 24'd0);
    wire send = (rstate == S_SEND) && !wave_empty && (gap_cnt == 7'd0) &&
                free_found && entrance_clear && !frozen;

    always @(posedge CLOCK_50 or negedge KEY[0]) begin
        if (!KEY[0]) begin
            rstate  <= S_READY;
            round   <= 4'd1;
            wave    <= 24'd0;
            gap_cnt <= 7'd0;
        end else if (!game_over) begin
            if (game_tick && gap_cnt != 7'd0)
                gap_cnt <= gap_cnt - 1'b1;

            case (rstate)
                S_READY:
                    if (space_tap) begin
                        wave    <= wave_of(round);
                        gap_cnt <= 7'd0;
                        rstate  <= S_SEND;
                    end
                S_SEND:
                    if (send) begin
                        wave[next_type*4 +: 4] <= wave[next_type*4 +: 4] - 1'b1;
                        gap_cnt <= gap_of(round);
                    end else if (wave_empty)
                        rstate <= S_CLEAR;
                S_CLEAR:
                    if (b_active == {NB{1'b0}}) begin
                        if (round == LAST_ROUND)
                            rstate <= S_WON;
                        else begin
                            round  <= round + 1'b1;
                            rstate <= S_READY;
                        end
                    end
                default: ;   // S_WON: stay until reset
            endcase
        end
    end

    assign game_won = (rstate == S_WON);

    genvar gb;
    generate
        for (gb = 0; gb < NB; gb = gb + 1) begin : balloons
            wire [2:0] type_unused;
            // Positional connection:
            balloon u_balloon (
                CLOCK_50,                           // clk
                KEY[0],                             // reset_n
                game_tick,                          // game_tick
                send && (free_id == gb),            // start
                next_type,                          // start_balloon_type
                char_hit && (char_hit_id == gb),    // hit
                char_dmg,                           // hit_damage
                b_x[gb*10 +: 10],                   // balloon_x
                b_y[gb*10 +: 10],                   // balloon_y
                b_active[gb],                       // on_road
                b_end[gb],                          // reached_castle
                b_hp[gb*6 +: 6],                    // layers_left
                b_popped[gb],                       // popped
                b_reward[gb*7 +: 7],                // pop_reward
                type_unused,                        // balloon_type
                b_rgb[gb*12 +: 12],                 // balloon_color
                b_prog[gb*11 +: 11],                // distance_travelled
                b_flash[gb],                        // hit_flash
                b_layers_off[gb*4 +: 4]             // layers_popped
            );
        end
    endgenerate

    // ---------------- Castle health ----------------
    // A balloon that reaches the castle does damage equal to its layers left
    // Its hp still holds that number on the clock it pulses reached_end.
    reg [5:0] castle_dmg;
    integer   d;
    always @(*) begin
        castle_dmg = 6'd0;
        for (d = 0; d < NB; d = d + 1)
            if (b_end[d])
                castle_dmg = castle_dmg + b_hp[d*6 +: 6];
    end

    reg [4:0] health;                  // 0-20
    always @(posedge CLOCK_50 or negedge KEY[0]) begin
        if (!KEY[0])
            health <= START_HEALTH;
        else if ({1'b0, health} <= castle_dmg) begin
            if (castle_dmg != 6'd0)        // (no damage this clock: keep health)
                health <= 5'd0;
        end else
            health <= health - castle_dmg[4:0];
    end

    assign game_over = (health == 5'd0);

    // The health LEDs (LEDR) are set further down, after blink_cnt,
    // because the half-full LED blinks.

    // ---------------- Money ----------------
    // Every layer knocked off any balloon pays MONEY_PER_LAYER.Characters
    // fire one hit per clock, so only one balloon loses layers in a clock,
    // but they are added up anyway.
    reg [6:0]  layers_total;
    integer    p;
    always @(*) begin
        layers_total = 7'd0;
        for (p = 0; p < NB; p = p + 1)
            layers_total = layers_total + {3'd0, b_layers_off[p*4 +: 4]};
    end
    wire [13:0] pop_cash = layers_total * MONEY_PER_LAYER;

    // money goes up on a pop or a sale and down on a purchase
    reg [14:0] money_plus, money_after;
    always @(*) begin
        money_plus = {1'b0, money} + {1'b0, pop_cash};
        if (sell_ok)
            money_plus = money_plus + {1'b0, refund_of(cursor_type)};

        money_after = money_plus;
        if (place_ok)
            money_after = money_after - {1'b0, sel_cost};
    end

    always @(posedge CLOCK_50 or negedge KEY[0]) begin
        if (!KEY[0])
            money <= START_MONEY;
        else if (cheat_max_money)          // testing: KEY[3] held
            money <= money + 14'd1000;
        else if (money_after > {1'b0, MAX_MONEY})
            money <= MAX_MONEY;
        else
            money <= money_after[13:0];
    end

    // ---------------- Which square is this pixel in? ----------------
    wire [4:0] g_col = x[9:5];          // 0-19
    wire [3:0] g_row = y[8:5];          // 0-14
    wire [4:0] in_x  = x[4:0];          // 0-31 inside the square
    wire [4:0] in_y  = y[4:0];

    // ---------------- Characters ----------------
    wire       pix_flash;
    wire [2:0] who;              // character on this pixel's square (0 = none)

    // Positional connection:
    characters #(NB) u_chars (
        CLOCK_50,       // clk
        KEY[0],         // reset_n
        game_tick,      // game_tick
        place_ok,       // place_now
        cursor_x,       // place_column
        cursor_y,       // place_row
        selected,       // place_type
        chars_full,     // all_slots_full
        sell_ok,        // sell_now
        b_active,       // balloon_on_road
        b_x,            // balloon_x
        b_y,            // balloon_y
        b_prog,         // balloon_distance
        char_hit,       // hit
        char_hit_id,    // hit_balloon_num
        char_dmg,       // hit_damage
        g_col,          // pixel_column
        g_row,          // pixel_row
        who,            // pixel_char_type
        pix_flash,      // pixel_char_attacking
        cursor_x,       // cursor_column
        cursor_y,       // cursor_row
        cursor_taken,   // cursor_square_taken
        cursor_type     // cursor_char_type
    );

    // ---------------- Money on the 7-segment displays ----------------
    reg [15:0] bcd;
    integer k;
    always @(*) begin
        bcd = 16'd0;
        for (k = 13; k >= 0; k = k - 1) begin
            if (bcd[3:0]   >= 4'd5) bcd[3:0]   = bcd[3:0]   + 4'd3;
            if (bcd[7:4]   >= 4'd5) bcd[7:4]   = bcd[7:4]   + 4'd3;
            if (bcd[11:8]  >= 4'd5) bcd[11:8]  = bcd[11:8]  + 4'd3;
            if (bcd[15:12] >= 4'd5) bcd[15:12] = bcd[15:12] + 4'd3;
            bcd = {bcd[14:0], money[k]};
        end
    end

    function [6:0] seg7(input [3:0] d);
        case (d)
            4'd0: seg7 = 7'b1000000;
            4'd1: seg7 = 7'b1111001;
            4'd2: seg7 = 7'b0100100;
            4'd3: seg7 = 7'b0110000;
            4'd4: seg7 = 7'b0011001;
            4'd5: seg7 = 7'b0010010;
            4'd6: seg7 = 7'b0000010;
            4'd7: seg7 = 7'b1111000;
            4'd8: seg7 = 7'b0000000;
            4'd9: seg7 = 7'b0010000;
            default: seg7 = 7'b1111111;   // blank
        endcase
    endfunction

    assign HEX0 = seg7(bcd[3:0]);
    assign HEX1 = seg7(bcd[7:4]);
    assign HEX2 = seg7(bcd[11:8]);
    assign HEX3 = seg7(bcd[15:12]);
    // Round number on HEX5-HEX4 ("1".."15"), blinking while waiting for Space.
    // (Before, only round 10 got a tens digit, so 11-15 showed nothing.)
	 
    reg [24:0] blink_cnt;
    always @(posedge CLOCK_50 or negedge KEY[0]) begin
        if (!KEY[0]) blink_cnt <= 25'd0;
        else         blink_cnt <= blink_cnt + 1'b1;
    end
    wire round_hidden = (rstate == S_READY) && blink_cnt[24];   // ~0.7 s on, 0.7 s off

    // ---------------- Castle health on LEDR9-LEDR0 ----------------
    // Each LED stands for 2 health points. LEDR[i] covers points 2i+1 and 2i+2:
    //   health >= 2i+2  : on        (both points left)
    //   health == 2i+1  : blinking  (one point left)
    //   health <= 2i    : off       (none left)
    // Only one LED can ever be blinking: the one at the top of the health bar.
    wire led_blink = blink_cnt[23];    // about 3 blinks a second
    integer led;
    always @(*) begin
        for (led = 0; led < 10; led = led + 1) begin
            if (health >= 2*led + 2)
                LEDR[led] = 1'b1;
            else if (health == 2*led + 1)
                LEDR[led] = led_blink;
            else
                LEDR[led] = 1'b0;
        end
    end
    reg [3:0] round_tens, round_ones;
    reg [6:0] hex5_seg, hex4_seg;
    always @(*) begin
        if (round >= 4'd10) begin
            round_tens = 4'd1;
            round_ones = round - 4'd10;
        end else begin
            round_tens = 4'd15;            // 15 = blank
            round_ones = round;
        end

        if (round_hidden) begin
            hex5_seg = 7'b1111111;         // all segments off
            hex4_seg = 7'b1111111;
        end else begin
            hex5_seg = seg7(round_tens);
            hex4_seg = seg7(round_ones);
        end
    end

    assign HEX5 = hex5_seg;
    assign HEX4 = hex4_seg;

    // ---------------- Map background from ROM ----------------
    wire [14:0] map_row  = y[9:2];
    wire [14:0] map_col  = x[9:2];
    wire [14:0] map_addr = map_row * 15'd160 + map_col;
    wire [11:0] map_rgb;               // 4 bits each: R[11:8] G[7:4] B[3:0]

    // Positional connection:
    map_rom u_map (
        CLOCK_50,       // clk
        map_addr,       // addr
        map_rgb         // rgb_data
    );

    // Grid lines: the first pixel row and column of every square
    wire on_grid_line = (in_x == 5'd0) || (in_y == 5'd0);

    // Cursor: a 4-pixel-thick box around the cursor's square. The outermost
    // pixel is black and the inner 3 are the picked color, so the box stands
    // out on grass, road and characters alike.
    wire in_cursor_cell = (g_col == cursor_x) && (g_row == cursor_y);
    wire on_cursor_edge = (in_x[4:2] == 3'd0) || (in_x[4:2] == 3'd7) ||
                          (in_y[4:2] == 3'd0) || (in_y[4:2] == 3'd7);
    wire on_cursor_rim  = (in_x == 5'd0) || (in_x == 5'd31) ||
                          (in_y == 5'd0) || (in_y == 5'd31);
    wire on_cursor = in_cursor_cell && on_cursor_edge;

    // Cursor color = the picked character's color, made bright so it
    // shows up on the grass (the black rim does the rest)
    reg [11:0] cursor_rgb;
    always @(*) begin
        case (selected)
            3'd1:    cursor_rgb = 12'hF90;   // Giant  - bright orange-brown
            3'd2:    cursor_rgb = 12'hFFF;   // Knight - white
            3'd3:    cursor_rgb = 12'hF4F;   // Wizard - bright purple/magenta
            3'd4:    cursor_rgb = 12'hAF0;   // Archer - bright lime green
            default: cursor_rgb = 12'hFFF;
        endcase
    end

    // Can't place here -> cursor turns red.
    wire cursor_bad = cursor_on_track || !cursor_cell_empty || !can_afford;

    // Characters: a colored block inside its square, white while attacking.
    wire on_char = (who != 3'd0) &&
                   (in_x >= 5'd6) && (in_x <= 5'd25) &&
                   (in_y >= 5'd6) && (in_y <= 5'd25);
    reg [11:0] char_rgb;
    always @(*) begin
        case (who)
            3'd1:    char_rgb = 12'h840;   // Giant  - brown
            3'd2:    char_rgb = 12'hCCC;   // Knight - grey
            3'd3:    char_rgb = 12'h80F;   // Wizard - purple
            3'd4:    char_rgb = 12'h0A0;   // Archer - green
            default: char_rgb = 12'h000;
        endcase
    end

    // Balloons: circles of radius 10 in their health color, with a thin
    // outline (white for the black balloon so it shows up on the road).
    // Just after a hit the outline turns thick and bright yellow.
    // Only pixels within 10 of the centre are checked, so the squares are of
    // 4-bit numbers and need no big multipliers.
    function [7:0] sq4(input [3:0] v);
        sq4 = v * v;
    endfunction

    reg        on_balloon, on_balloon_edge, balloon_flash;
    reg [11:0] balloon_rgb;
    reg [9:0]  adx, ady;
    reg [8:0]  bd2;
    reg [8:0]  edge_min;              // how far out the outline starts
    integer    q;
    always @(*) begin
        on_balloon      = 1'b0;
        on_balloon_edge = 1'b0;
        balloon_rgb     = 12'h000;
        balloon_flash   = 1'b0;
        adx = 10'd0; ady = 10'd0; bd2 = 9'd0; edge_min = 9'd82;
        for (q = NB - 1; q >= 0; q = q - 1) begin   // lowest number drawn on top
            if (x > b_x[q*10 +: 10])
                adx = x - b_x[q*10 +: 10];
            else
                adx = b_x[q*10 +: 10] - x;

            if (y > b_y[q*10 +: 10])
                ady = y - b_y[q*10 +: 10];
            else
                ady = b_y[q*10 +: 10] - y;

            if (b_flash[q])
                edge_min = 9'd56;          // thick outline just after a hit
            else
                edge_min = 9'd82;          // thin outline

            bd2 = sq4(adx[3:0]) + sq4(ady[3:0]);
            if (b_active[q] && adx <= 10'd10 && ady <= 10'd10 && bd2 <= 9'd100) begin
                on_balloon      = 1'b1;
                on_balloon_edge = (bd2 >= edge_min);
                balloon_flash   = b_flash[q];
                balloon_rgb     = b_rgb[q*12 +: 12];
            end
        end
    end
    reg [11:0] balloon_edge_rgb;
    always @(*) begin
        if (balloon_flash)
            balloon_edge_rgb = 12'hFF0;    // yellow just after a hit
        else if (balloon_rgb == 12'h222)
            balloon_edge_rgb = 12'hFFF;    // white around the black balloon
        else
            balloon_edge_rgb = 12'h000;    // black around the rest
    end

    // Grid lines are the map's own color at 3/4 brightness.
    wire [3:0]  map_r = map_rgb[11:8];
    wire [3:0]  map_g = map_rgb[7:4];
    wire [3:0]  map_b = map_rgb[3:0];
    wire [11:0] grid_rgb = {map_r - (map_r >> 2),
                            map_g - (map_g >> 2),
                            map_b - (map_b >> 2)};

    // ---------------- Draw (top layer first) ----------------
    reg [11:0] pix;
    always @(*) begin
        if (on_cursor) begin
            // black rim; inside it red if you can't place here,
            // otherwise the picked color
            if (on_cursor_rim)
                pix = 12'h000;
            else if (cursor_bad)
                pix = 12'hF00;
            else
                pix = cursor_rgb;
        end else if (on_char) begin
            if (pix_flash)
                pix = 12'hFFF;             // white while attacking
            else
                pix = char_rgb;
        end
        else if (on_balloon_edge)
            pix = balloon_edge_rgb;
        else if (on_balloon)
            pix = balloon_rgb;
        else if (on_grid_line)
            pix = grid_rgb;
        else
            pix = map_rgb;

        // Game over: whole screen red
        if (game_over)
            pix = {4'hF, 1'b0, pix[7:5], 1'b0, pix[3:1]};
        else if (game_won)    // win: tint the whole screen green
            pix = {1'b0, pix[11:9], 4'hF, 1'b0, pix[3:1]};

        // Each 4-bit color is stretched to 8 bits by repeating it (A -> AA)
        r = {pix[11:8], pix[11:8]};
        g = {pix[7:4],  pix[7:4]};
        b = {pix[3:0],  pix[3:0]};
    end

endmodule