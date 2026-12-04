// A PS/2 frame is 11 bits, sent LSB first by the KEYBOARD, which also makes
// the clock (10-16.7 kHz). Data is valid on the FALLING edge of PS/2 clock.
//
//   bit:   0      1..8        9          10
//        start   data[0..7]  parity     stop
//         (0)               (odd)       (1)

module ps2_receiver(
    input wire clk,
    input wire reset_n,

    input wire ps2_clk,
    input wire ps2_data,

    output reg [7:0] scan_code,
    output reg scan_ready
);

// ---- 1. Two-flop sync for both PS/2 lines ----
reg [1:0] clk_sync;
reg [1:0] dat_sync;

// ---- 2. Glitch filter on the clock ----
reg [7:0] filt_cnt;
reg       clk_clean;
reg       clk_clean_prev;

// ---- 3 & 4. Frame receive ----
reg [9:0]  shift_reg;     // bits 0..9 (start, data, parity)
reg [3:0]  bit_count;
reg [15:0] idle_cnt;

wire fall = clk_clean_prev && !clk_clean;   // one-clock pulse per real edge

always @(posedge clk or negedge reset_n)
begin
    if(!reset_n)
    begin
        clk_sync       <= 2'b11;
        dat_sync       <= 2'b11;
        filt_cnt       <= 0;
        clk_clean      <= 1;
        clk_clean_prev <= 1;
        shift_reg      <= 0;
        bit_count      <= 0;
        idle_cnt       <= 0;
        scan_code      <= 0;
        scan_ready     <= 0;
    end
    else
    begin
        scan_ready <= 0;

        clk_sync <= {clk_sync[0], ps2_clk};
        dat_sync <= {dat_sync[0], ps2_data};

        // clock must hold its new level for 200 cycles (4 us) to count
        if(clk_sync[1] != clk_clean)
        begin
            if(filt_cnt == 8'd200)
            begin
                clk_clean <= clk_sync[1];
                filt_cnt  <= 0;
            end
            else
                filt_cnt <= filt_cnt + 1'b1;
        end
        else
            filt_cnt <= 0;

        clk_clean_prev <= clk_clean;

        if(fall)
        begin
            idle_cnt <= 0;

            if(bit_count == 4'd10)
            begin
                // bit 10 = stop bit, read straight from the line
                if(shift_reg[0] == 1'b0 &&          // start bit is 0
                   dat_sync[1]  == 1'b1 &&          // stop bit is 1
                   ^shift_reg[9:1] == 1'b1)         // odd parity
                begin
                    scan_code  <= shift_reg[8:1];
                    scan_ready <= 1;
                end
                bit_count <= 0;
            end
            else
            begin
                shift_reg[bit_count] <= dat_sync[1];
                bit_count <= bit_count + 1'b1;
            end
        end
        else
        begin
            // no edge for 0.5 ms in the middle of a frame = we lost sync, start over
            if(bit_count != 0)
            begin
                if(idle_cnt == 16'd25000)
                begin
                    bit_count <= 0;
                    idle_cnt  <= 0;
                end
                else
                    idle_cnt <= idle_cnt + 1'b1;
            end
            else
                idle_cnt <= 0;
        end
    end
end

endmodule