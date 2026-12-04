// One balloon that follows the Map 1 road from the left edge to the castle.
// It waits off the road until "start" pulses, then moves along the road on
// every game tick, turning at each waypoint. At the castle it pulses
// reached_castle and goes back to waiting.
//
// Balloon types (from the design sketch). A balloon is made of LAYERS, one
// per color. Each hit peels off layers:
// black -> pink -> yellow -> green -> blue -> red -> pop.
//
//   balloon_type  color   layers
//     0           red         1
//     1           blue        2
//     2           green       3
//     3           yellow      4
//     4           pink        5
//     5           black       6   (hardest to pop)
//
// A hit's damage is how many layers it peels off (see damage_for in characters.v).
//
// "start_balloon_type" picks the type when the balloon is sent. Each "hit"
// pulse takes away hit_damage layers; at 0 it pops (pulses popped) and goes
// back to waiting.
//
// The color is the outer layer that is LEFT, so a black balloon hit once
// turns pink, hit again turns yellow, and so on down to red.
//
// SPEED depends on the outer layer that is left, so a balloon slows down
// as its layers are popped off:
//
//   layer    pixels per tick   pixels per second   time to cross the map
//   red        1.25              150                 about 8.2 s
//   blue       1.5               180                 about 6.8 s
//   green      1.75              210                 about 5.9 s
//   yellow     2.0               240                 about 5.1 s
//   pink       2.25              270                 about 4.6 s
//   black      2.5               300                 about 4.1 s
//
// Speeds are in eighths of a pixel per tick (8 = 1 pixel per tick). Each tick
// the speed is added to eighths_to_move; then, on the clocks right after the
// tick, the balloon takes one 1-pixel step for every 8 saved up.
// Moving one pixel at a time means it still lands exactly on every corner.
// Change speed_for below to tune.
//
// Waypoints are the CENTRE of the road squares in screen pixels
// (square centre = column*32 + 16, row*32 + 16).

module balloon (
    input  wire        clk,                  // 50 MHz clock
    input  wire        reset_n,              // reset (low = reset)
    input  wire        game_tick,            // one-clock pulse, 120 times a second
    input  wire        start,                // one-clock pulse: send the balloon
    input  wire [2:0]  start_balloon_type,   // 0 red .. 5 black (used when start pulses)
    input  wire        hit,                  // one-clock pulse: a character hit it
    input  wire [3:0]  hit_damage,           // how many layers that hit takes off
    output reg  [9:0]  balloon_x,            // balloon centre, screen pixels
    output reg  [9:0]  balloon_y,
    output reg         on_road,              // 1 while the balloon is on the road
    output reg         reached_castle,       // one-clock pulse when it gets to the castle
    output reg  [5:0]  layers_left,          // 1 red .. 6 black
    output reg         popped,               // one-clock pulse when it pops
    output wire [6:0]  pop_reward,           // not used for money any more (see below)
    output reg  [2:0]  balloon_type,         // type that was sent
    output reg  [11:0] balloon_color,        // color to draw it (4 bits each R G B)
    output reg  [10:0] distance_travelled,   // pixels travelled along the road (0 .. 1232)
    output wire        hit_flash,            // 1 for a moment after each hit (draw it lit up)
    output reg  [3:0]  layers_popped         // layers knocked off THIS clock (0 most of the time)
);

    // ---- layers for each type: red 1 .. black 6 ----
    function [5:0] layers_for(input [2:0] type_sent);
        case (type_sent)
            3'd0:    layers_for = 6'd1;    // red
            3'd1:    layers_for = 6'd2;    // blue   (blue, red)
            3'd2:    layers_for = 6'd3;    // green  (green, blue, red)
            3'd3:    layers_for = 6'd4;    // yellow
            3'd4:    layers_for = 6'd5;    // pink
            3'd5:    layers_for = 6'd6;    // black  (all six layers)
            default: layers_for = 6'd1;
        endcase
    endfunction

    // ---- reward for the final pop, by the type that was sent ----
    // (Not used for money any more: protect_princess.v now pays per layer
    // using layers_popped. Kept so the port list doesn't change.)
    function [6:0] reward_for(input [2:0] type_sent);
        case (type_sent)
            3'd0:    reward_for = 7'd1;    // red
            3'd1:    reward_for = 7'd2;    // blue
            3'd2:    reward_for = 7'd4;    // green
            3'd3:    reward_for = 7'd8;    // yellow
            3'd4:    reward_for = 7'd16;   // pink
            3'd5:    reward_for = 7'd32;   // black
            default: reward_for = 7'd2;
        endcase
    endfunction

    assign pop_reward = reward_for(balloon_type);

    // ---- speed of the outer layer that is left, in 1/8 pixel per tick ----
    function [5:0] speed_for(input [5:0] layers);
        case (layers)
            6'd6:    speed_for = 6'd20;   // black  2.5  px/tick
            6'd5:    speed_for = 6'd18;   // pink   2.25
            6'd4:    speed_for = 6'd16;   // yellow 2.0
            6'd3:    speed_for = 6'd14;   // green  1.75
            6'd2:    speed_for = 6'd12;   // blue   1.5
            default: speed_for = 6'd10;   // red    1.25
        endcase
    endfunction

    reg [5:0] eighths_to_move;            // eighths of a pixel saved up, still to move

    // ---- color of the outer layer that is left ----
    always @(*) begin
        case (layers_left)
            6'd6:    balloon_color = 12'h222;   // black
            6'd5:    balloon_color = 12'hF8D;   // pink
            6'd4:    balloon_color = 12'hFE2;   // yellow
            6'd3:    balloon_color = 12'h3E3;   // green
            6'd2:    balloon_color = 12'h23F;   // blue
            default: balloon_color = 12'hF22;   // red
        endcase
    end

    // ---- Map 1 path ----
    localparam [3:0] LAST_WAYPOINT = 4'd7;

    reg [3:0] waypoint_num;               // which waypoint we are heading to
    reg [9:0] waypoint_x, waypoint_y;     // that waypoint's position

    always @(*) begin
        case (waypoint_num)
            4'd0: begin waypoint_x = 10'd0;   waypoint_y = 10'd80;  end   // enter on the left (row 2)
            4'd1: begin waypoint_x = 10'd176; waypoint_y = 10'd80;  end   // column 5
            4'd2: begin waypoint_x = 10'd176; waypoint_y = 10'd368; end   // down to row 11
            4'd3: begin waypoint_x = 10'd336; waypoint_y = 10'd368; end   // right to column 10
            4'd4: begin waypoint_x = 10'd336; waypoint_y = 10'd144; end   // up to row 4
            4'd5: begin waypoint_x = 10'd496; waypoint_y = 10'd144; end   // right to column 15
            4'd6: begin waypoint_x = 10'd496; waypoint_y = 10'd272; end   // down to row 8
            4'd7: begin waypoint_x = 10'd592; waypoint_y = 10'd272; end   // under the castle door (column 18)
            default: begin waypoint_x = 10'd0; waypoint_y = 10'd80; end
        endcase
    end

    reg  [3:0] flash_ticks_left;          // ticks left to show the hit flash
    assign hit_flash = (flash_ticks_left != 4'd0);

    wire [5:0] hit_damage_6bit = {2'b00, hit_damage};   // same width as layers_left
    wire       pops_on_this_hit = on_road && hit && (layers_left <= hit_damage_6bit);

    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            balloon_x          <= 10'd0;
            balloon_y          <= 10'd80;
            waypoint_num       <= 4'd1;
            on_road            <= 1'b0;
            reached_castle     <= 1'b0;
            layers_left        <= 6'd1;
            popped             <= 1'b0;
            balloon_type       <= 3'd0;
            distance_travelled <= 11'd0;
            flash_ticks_left   <= 4'd0;
            eighths_to_move    <= 6'd0;
            layers_popped      <= 4'd0;
        end else begin
            reached_castle <= 1'b0;
            popped         <= 1'b0;
            layers_popped  <= 4'd0;

            if (game_tick && flash_ticks_left != 4'd0)
                flash_ticks_left <= flash_ticks_left - 1'b1;

            // taking damage (can happen on any clock while it's on the road)
            if (on_road && hit) begin
                // a hit can't take off more layers than are left
                if (pops_on_this_hit)
                    layers_popped <= layers_left[3:0];
                else
                    layers_popped <= hit_damage;

                if (pops_on_this_hit) begin
                    layers_left <= 6'd0;
                    popped      <= 1'b1;
                    on_road     <= 1'b0;
                end else begin
                    layers_left      <= layers_left - hit_damage_6bit;
                    flash_ticks_left <= 4'd8;     // light up for about 1/15 s
                end
            end

            if (!on_road) begin
                // waiting: sit at the entrance until told to go
                if (start) begin
                    balloon_x          <= 10'd0;
                    balloon_y          <= 10'd80;
                    waypoint_num       <= 4'd1;
                    balloon_type       <= start_balloon_type;
                    layers_left        <= layers_for(start_balloon_type);
                    distance_travelled <= 11'd0;
                    flash_ticks_left   <= 4'd0;
                    eighths_to_move    <= 6'd0;
                    on_road            <= 1'b1;
                end
            end else if (!pops_on_this_hit) begin
                if (game_tick)
                    // save up this tick's movement (faster for more layers)
                    eighths_to_move <= eighths_to_move + speed_for(layers_left);
                else if (eighths_to_move >= 6'd8) begin
                    // take one 1-pixel step per 8 saved up
                    eighths_to_move <= eighths_to_move - 6'd8;
                    if (balloon_x == waypoint_x && balloon_y == waypoint_y) begin
                        // arrived at this waypoint
                        if (waypoint_num == LAST_WAYPOINT) begin
                            reached_castle <= 1'b1;   // made it to the castle
                            on_road        <= 1'b0;
                        end else
                            waypoint_num <= waypoint_num + 1'b1;
                    end else begin
                        // one step toward the waypoint (roads are straight lines,
                        // so only x or y ever changes)
                        distance_travelled <= distance_travelled + 1'b1;
                        if      (balloon_x < waypoint_x) balloon_x <= balloon_x + 1'b1;
                        else if (balloon_x > waypoint_x) balloon_x <= balloon_x - 1'b1;
                        else if (balloon_y < waypoint_y) balloon_y <= balloon_y + 1'b1;
                        else if (balloon_y > waypoint_y) balloon_y <= balloon_y - 1'b1;
                    end
                end
            end
        end
    end

endmodule