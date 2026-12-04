// A key press sends its make code (e.g. 75). A release sends F0 then the code.
// Arrow keys and Delete add an E0 in front (E0 75 / E0 F0 75); E0 matches
// nothing below, so it is simply ignored.
//
// del_pressed is high for Delete (E0 71) or Backspace (66). The keypad "."
// key also sends 71, so it works as Delete too.

module keyboard_decoder(
    input wire clk,
    input wire reset_n,

    input wire [7:0] scan_code,
    input wire scan_ready,

    output reg up_pressed,
    output reg down_pressed,
    output reg left_pressed,
    output reg right_pressed,

    output reg enter_pressed,

    output reg num1_pressed,
    output reg num2_pressed,
    output reg num3_pressed,
    output reg num4_pressed,
    output reg num5_pressed,
    output reg space_pressed,

    output reg del_pressed
);

reg break_code_seen;   

always @(posedge clk or negedge reset_n)
begin
    if (!reset_n)
    begin
        break_code_seen <= 0;

        up_pressed    <= 0;
        down_pressed  <= 0;
        left_pressed  <= 0;
        right_pressed <= 0;

        enter_pressed <= 0;

        num1_pressed <= 0;
        num2_pressed <= 0;
        num3_pressed <= 0;
        num4_pressed <= 0;
        num5_pressed <= 0;

        space_pressed <= 0;
        del_pressed   <= 0;
    end

    else if (scan_ready)
    begin
        if (scan_code == 8'hF0)
            break_code_seen <= 1;

        else if (scan_code == 8'hE0)
            ;   // extended-key prefix: ignore, the next byte says which key

        else
        begin
            // 1 = pressed (make code), 0 = released (after F0)
            case (scan_code)
                8'h75: up_pressed    <= !break_code_seen;
                8'h72: down_pressed  <= !break_code_seen;
                8'h6B: left_pressed  <= !break_code_seen;
                8'h74: right_pressed <= !break_code_seen;

                8'h5A: enter_pressed <= !break_code_seen;

                8'h16: num1_pressed <= !break_code_seen;
                8'h1E: num2_pressed <= !break_code_seen;
                8'h26: num3_pressed <= !break_code_seen;
                8'h25: num4_pressed <= !break_code_seen;


                8'h29: space_pressed <= !break_code_seen;

                8'h71: del_pressed   <= !break_code_seen;   // Delete
                8'h66: del_pressed   <= !break_code_seen;   // Backspace
                default: ;
            endcase

            break_code_seen <= 0;
        end
    end
end

endmodule