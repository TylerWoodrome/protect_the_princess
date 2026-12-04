// 640x480 @ 60 Hz VGA timing generator.
//
// pixel_x / pixel_y / video_on tell your drawing logic which pixel is being
// drawn. Drive r_in/g_in/b_in combinationally from pixel_x/pixel_y; this
// module registers them together with the sync signals so they stay aligned.

module vga_controller (
    input  wire       clk_sys,      // 50 MHz system clock
    input  wire       reset_n,      // active-low async reset
    input  wire [7:0] r_in,
    input  wire [7:0] g_in,
    input  wire [7:0] b_in,

    output wire       vga_clk,      // 25 MHz pixel clock to the DAC
    output reg        vga_hsync,    // active low
    output reg        vga_vsync,    // active low
    output reg        vga_blank_n,  // low outside the visible area
    output wire       vga_sync_n,   // composite sync on green: unused, tie low
    output reg  [7:0] r_out,
    output reg  [7:0] g_out,
    output reg  [7:0] b_out,

    output wire [9:0] pixel_x,      // 0..799 (visible when < 640)
    output wire [9:0] pixel_y,      // 0..524 (visible when < 480)
    output wire       video_on      // 1 when pixel_x/pixel_y is visible
);

    localparam H_VISIBLE = 640, H_FRONT = 16, H_SYNC = 96, H_BACK = 48;
    localparam V_VISIBLE = 480, V_FRONT = 10, V_SYNC = 2,  V_BACK = 33;
    localparam H_TOTAL = H_VISIBLE + H_FRONT + H_SYNC + H_BACK; // 800
    localparam V_TOTAL = V_VISIBLE + V_FRONT + V_SYNC + V_BACK; // 525

    reg       pix_en;
    reg [9:0] h_count;
    reg [9:0] v_count;

    // 25 MHz enable: high every other 50 MHz cycle
    always @(posedge clk_sys or negedge reset_n) begin
        if (!reset_n) pix_en <= 1'b0;
        else          pix_en <= ~pix_en;
    end

    // Outputs change on the edge where pix_en falls; vga_clk rises one
    assign vga_clk = pix_en;

    // Horizontal and vertical counters
    always @(posedge clk_sys or negedge reset_n) begin
        if (!reset_n) begin
            h_count <= 10'd0;
            v_count <= 10'd0;
        end else if (pix_en) begin
            if (h_count == H_TOTAL - 1) begin
                h_count <= 10'd0;
                if (v_count == V_TOTAL - 1) v_count <= 10'd0;
                else                        v_count <= v_count + 10'd1;
            end else begin
                h_count <= h_count + 10'd1;
            end
        end
    end

    assign pixel_x  = h_count;
    assign pixel_y  = v_count;
    assign video_on = (h_count < H_VISIBLE) && (v_count < V_VISIBLE);

    // Registered outputs, all delayed by the same one pixel so they line up
    always @(posedge clk_sys or negedge reset_n) begin
        if (!reset_n) begin
            vga_hsync   <= 1'b1;
            vga_vsync   <= 1'b1;
            vga_blank_n <= 1'b0;
            r_out <= 8'd0; g_out <= 8'd0; b_out <= 8'd0;
        end else if (pix_en) begin
            vga_hsync   <= ~((h_count >= H_VISIBLE + H_FRONT) &&
                             (h_count <  H_VISIBLE + H_FRONT + H_SYNC));
            vga_vsync   <= ~((v_count >= V_VISIBLE + V_FRONT) &&
                             (v_count <  V_VISIBLE + V_FRONT + V_SYNC));
            vga_blank_n <= video_on;
            if (video_on) begin
                r_out <= r_in;
                g_out <= g_in;
                b_out <= b_in;
            end else begin                    
                r_out <= 8'd0;
                g_out <= 8'd0;
                b_out <= 8'd0;
            end
        end
    end

    assign vga_sync_n = 1'b0;

endmodule
