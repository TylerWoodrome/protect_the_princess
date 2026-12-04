// Keeps the list of placed characters and runs their attacks.
//
//   Type      Range (tiles)   Damage  Cooldown          Role
//   1 Giant   1  (3x3 block)  1       1.25 s (150)      close, smashes EVERY balloon in range
//   2 Knight  1  (3x3 block)  2       0.25 s (30)       close, fast sword
//   3 Wizard  2  (5x5 block)  3       0.75 s (90)       medium, spells
//   4 Archer  whole map       4       2.0 s  (240)      anywhere, slow arrows
//
// HITSCAN: a character's range is the square block of tiles around it
// ("range" tiles in every direction, diagonals included). If ANY part of a
// balloon is inside that block and the character's cooldown is done, the
// balloon is hit right away. There is no travel time and no line-of-sight
// check, so the castle, the road and other characters never block a shot,
// and a shot can't miss.
//
// Targeting: each character hits the balloon in its range that is furthest
// along the road (closest to the castle). The Giant hits every balloon in
// its range at once. The cooldown is only used up when a shot is fired.
//
// This module is also the one list of where characters stand: the screen
// draws from pixel_char_type, and cursor_square_taken says if the cursor's
// square is used.
//
// How it runs: on every game tick the module steps through each character
// slot, and for each slot looks at the balloons one per clock: at most
// 16 x 16 = 256 clocks, far shorter than one tick (416,667 clocks).
//
// Selling: a "sell_now" pulse removes the character on the cursor's square.
// The last slot is moved into the gap so the list stays packed. The removal
// waits until the attack scan for this tick is done, so it never moves a
// slot while the scan is looking at it (a few microseconds).

module characters #(
    parameter NUM_BALLOONS = 16                  // how many balloons there can be (16 max)
) (
    input  wire          clk,                    // 50 MHz clock
    input  wire          reset_n,                // reset (low = reset)
    input  wire          game_tick,              // one-clock pulse, 120 times a second

    // placing a new character
    input  wire          place_now,              // one-clock pulse
    input  wire [4:0]    place_column,
    input  wire [3:0]    place_row,
    input  wire [2:0]    place_type,             // 1 Giant, 2 Knight, 3 Wizard, 4 Archer
    output wire          all_slots_full,         // no room for another character

    // selling the character on the cursor's square
    input  wire          sell_now,               // one-clock pulse

    // the balloons (flattened: balloon n is bits [n*10 +: 10] etc.)
    input  wire [NUM_BALLOONS-1:0]     balloon_on_road,
    input  wire [NUM_BALLOONS*10-1:0]  balloon_x,          // centre, screen pixels
    input  wire [NUM_BALLOONS*10-1:0]  balloon_y,
    input  wire [NUM_BALLOONS*11-1:0]  balloon_distance,   // how far along the road

    output reg           hit,                    // one-clock pulse: damage balloon hit_balloon_num
    output reg  [3:0]    hit_balloon_num,
    output reg  [3:0]    hit_damage,

    // drawing: which character is on this square, and is it attacking
    input  wire [4:0]    pixel_column,
    input  wire [3:0]    pixel_row,
    output reg  [2:0]    pixel_char_type,        // 0 = nobody
    output reg           pixel_char_attacking,

    // is the cursor's square already taken?
    input  wire [4:0]    cursor_column,
    input  wire [3:0]    cursor_row,
    output reg           cursor_square_taken,
    output reg  [2:0]    cursor_char_type        // who is there (0 = nobody), for the refund
);

    localparam MAX_CHARS = 16;                   // most characters on the map at once
    localparam [10:0] BALLOON_RADIUS = 11'd10;   // balloon radius in pixels (as drawn)

    // ---- stats ----
    function [3:0] range_for(input [2:0] type_of_char);     // in tiles
        case (type_of_char)
            3'd1:    range_for = 4'd1;   // Giant
            3'd2:    range_for = 4'd1;   // Knight
            3'd3:    range_for = 4'd2;   // Wizard
            default: range_for = 4'd0;   // Archer: whole map (handled below)
        endcase
    endfunction

    function [3:0] damage_for(input [2:0] type_of_char);    // layers per hit
        case (type_of_char)
            3'd1:    damage_for = 4'd1;  // Giant
            3'd2:    damage_for = 4'd2;  // Knight
            3'd3:    damage_for = 4'd3;  // Wizard
            3'd4:    damage_for = 4'd4;  // Archer
            default: damage_for = 4'd0;
        endcase
    endfunction

    function [7:0] cooldown_for(input [2:0] type_of_char);  // ticks (120 = 1 s), 255 max
        case (type_of_char)
            3'd1:    cooldown_for = 8'd150;   // Giant
            3'd2:    cooldown_for = 8'd30;    // Knight
            3'd3:    cooldown_for = 8'd90;    // Wizard
            3'd4:    cooldown_for = 8'd240;   // Archer (was 80: far too fast for whole-map range)
            default: cooldown_for = 8'd0;
        endcase
    endfunction

    // ---- the slots: one per placed character ----
    reg [4:0] slot_column      [0:MAX_CHARS-1];
    reg [3:0] slot_row         [0:MAX_CHARS-1];
    reg [2:0] slot_type        [0:MAX_CHARS-1];
    reg [7:0] slot_cooldown    [0:MAX_CHARS-1];   // ticks until it can attack again
    reg [3:0] slot_flash_ticks [0:MAX_CHARS-1];   // ticks left to show the attack flash
    reg [4:0] chars_placed;                        // how many slots are in use

    assign all_slots_full = (chars_placed == MAX_CHARS);

    // ---- which slot / balloon is being looked at ----
    reg        scanning;                    // the attack scan for this tick is running
    reg  [4:0] slot_num;                    // character slot being checked
    reg  [3:0] balloon_num;                 // balloon being checked
    wire [3:0] slot_index = slot_num[3:0];

    reg        target_found;                // found a balloon in range for this slot?
    reg [3:0]  target_num;                  // the best one so far
    reg [10:0] target_distance;             // how far along the road it is
    reg        giant_fired;                 // Giant hit something this tick

    // selling
    reg  [3:0] cursor_slot;                 // slot of the character on the cursor
    reg        sale_waiting;                // a sale is waiting to be done
    reg  [3:0] slot_to_sell;                // which slot to remove
    wire [3:0] last_slot = chars_placed[3:0] - 1'b1;   // last slot in use

    // the balloon being checked
    wire        this_on_road  = balloon_on_road[balloon_num];
    wire [10:0] this_x        = {1'b0, balloon_x[balloon_num*10 +: 10]};
    wire [10:0] this_y        = {1'b0, balloon_y[balloon_num*10 +: 10]};
    wire [10:0] this_distance = balloon_distance[balloon_num*11 +: 11];

    // the character being checked: its square's top-left corner, and how far its range reaches
    wire [2:0]  char_type    = slot_type[slot_index];
    wire [10:0] square_left  = {1'b0, slot_column[slot_index], 5'd0};   // column * 32
    wire [10:0] square_top   = {2'b0, slot_row[slot_index], 5'd0};      // row * 32
    wire [10:0] range_pixels = {2'b0, range_for(char_type), 5'd0};      // range * 32

    wire [3:0] char_damage   = damage_for(char_type);
    wire [7:0] char_cooldown = cooldown_for(char_type);

    // Range block = from (column - range) tiles to (column + range) tiles, inclusive.
    // The balloon counts if any part of it (centre +/- radius) is inside.
    // Written with everything added on one side so nothing goes negative.
    wire in_range_x = (this_x + BALLOON_RADIUS + range_pixels >= square_left) &&
                      (this_x <= square_left + range_pixels + 11'd31 + BALLOON_RADIUS);
    wire in_range_y = (this_y + BALLOON_RADIUS + range_pixels >= square_top) &&
                      (this_y <= square_top + range_pixels + 11'd31 + BALLOON_RADIUS);

    wire is_giant      = (char_type == 3'd1);
    wire is_archer     = (char_type == 3'd4);
    wire in_range      = this_on_road && (is_archer || (in_range_x && in_range_y));
    wire cooldown_done = (slot_cooldown[slot_index] == 8'd0);
    wire can_hit       = cooldown_done && in_range;

    // is this balloon a better target than the best one so far?
    wire better_target     = can_hit && !is_giant &&
                             (!target_found || this_distance > target_distance);
    wire target_found_next = target_found | better_target;
    wire giant_fired_next  = giant_fired | (can_hit && is_giant);

    // which balloon to hit (this one if it's better), and does this slot fire?
    reg [3:0] target_num_next;
    reg       fires_this_tick;
    always @(*) begin
        if (better_target)
            target_num_next = balloon_num;
        else
            target_num_next = target_num;

        if (is_giant)
            fires_this_tick = giant_fired_next;    // Giant: hit anything this tick?
        else
            fires_this_tick = target_found_next;   // others: found a target?
    end

    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            chars_placed    <= 5'd0;
            slot_num        <= 5'd0;
            balloon_num     <= 4'd0;
            scanning        <= 1'b0;
            hit             <= 1'b0;
            hit_balloon_num <= 4'd0;
            hit_damage      <= 4'd0;
            target_found    <= 1'b0;
            target_num      <= 4'd0;
            target_distance <= 11'd0;
            giant_fired     <= 1'b0;
            sale_waiting    <= 1'b0;
            slot_to_sell    <= 4'd0;
        end else begin
            hit <= 1'b0;

            // remember a sale; do it once the scan is finished
            if (sell_now && cursor_square_taken) begin
                sale_waiting <= 1'b1;
                slot_to_sell <= cursor_slot;
            end else if (sale_waiting && !scanning && !game_tick && !place_now) begin
                // move the last character into the sold one's slot
                slot_column[slot_to_sell]      <= slot_column[last_slot];
                slot_row[slot_to_sell]         <= slot_row[last_slot];
                slot_type[slot_to_sell]        <= slot_type[last_slot];
                slot_cooldown[slot_to_sell]    <= slot_cooldown[last_slot];
                slot_flash_ticks[slot_to_sell] <= slot_flash_ticks[last_slot];
                chars_placed <= chars_placed - 1'b1;
                sale_waiting <= 1'b0;
            end

            // add a character to the next free slot
            if (place_now && !all_slots_full && !sale_waiting) begin
                slot_column[chars_placed[3:0]]      <= place_column;
                slot_row[chars_placed[3:0]]         <= place_row;
                slot_type[chars_placed[3:0]]        <= place_type;
                slot_cooldown[chars_placed[3:0]]    <= 8'd0;     // ready to attack right away
                slot_flash_ticks[chars_placed[3:0]] <= 4'd0;
                chars_placed <= chars_placed + 1'b1;
            end

            if (game_tick) begin
                scanning     <= 1'b1;
                slot_num     <= 5'd0;
                balloon_num  <= 4'd0;
                target_found <= 1'b0;
                giant_fired  <= 1'b0;
            end else if (scanning) begin
                if (slot_num < chars_placed) begin
                    // the Giant smashes every balloon in range as it finds them
                    if (can_hit && is_giant) begin
                        hit             <= 1'b1;
                        hit_balloon_num <= balloon_num;
                        hit_damage      <= char_damage;
                        giant_fired     <= 1'b1;
                    end
                    if (better_target) begin
                        target_found    <= 1'b1;
                        target_num      <= balloon_num;
                        target_distance <= this_distance;
                    end

                    if (balloon_num == NUM_BALLOONS - 1) begin
                        // looked at every balloon: finish this character
                        if (slot_flash_ticks[slot_index] != 4'd0)
                            slot_flash_ticks[slot_index] <= slot_flash_ticks[slot_index] - 1'b1;

                        if (!cooldown_done)
                            slot_cooldown[slot_index] <= slot_cooldown[slot_index] - 1'b1;
                        else if (fires_this_tick) begin
                            if (!is_giant) begin
                                hit             <= 1'b1;       // hit the leading balloon
                                hit_balloon_num <= target_num_next;
                                hit_damage      <= char_damage;
                            end
                            slot_cooldown[slot_index]    <= char_cooldown;
                            slot_flash_ticks[slot_index] <= 4'd12;   // flash for 0.1 s
                        end

                        target_found <= 1'b0;
                        giant_fired  <= 1'b0;
                        balloon_num  <= 4'd0;
                        slot_num     <= slot_num + 1'b1;
                    end else
                        balloon_num <= balloon_num + 1'b1;
                end else
                    scanning <= 1'b0;
            end
        end
    end

    // ---- drawing, and the cursor check ----
    integer slot;
    always @(*) begin
        pixel_char_type      = 3'd0;
        pixel_char_attacking = 1'b0;
        cursor_square_taken  = 1'b0;
        cursor_char_type     = 3'd0;
        cursor_slot          = 4'd0;
        for (slot = 0; slot < MAX_CHARS; slot = slot + 1) begin
            if ((slot < chars_placed) && (slot_column[slot] == pixel_column) &&
                (slot_row[slot] == pixel_row)) begin
                pixel_char_type = slot_type[slot];
                if (slot_flash_ticks[slot] != 4'd0)
                    pixel_char_attacking = 1'b1;
            end
            if ((slot < chars_placed) && (slot_column[slot] == cursor_column) &&
                (slot_row[slot] == cursor_row)) begin
                cursor_square_taken = 1'b1;
                cursor_char_type    = slot_type[slot];
                cursor_slot         = slot;
            end
        end
    end

endmodule