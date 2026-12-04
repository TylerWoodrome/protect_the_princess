// map_rom.v
// The game map: 160 x 120 pixels, 12-bit colour (4 bits each of R, G, B).
// Same idea as smiley_rom, just bigger. Uses about 23 of the FPGA's
// M10K memory blocks.
//
// Address = row * 160 + column. Data comes out one clock after the address
// goes in (the vga_controller's timing already allows for this).
 
module map_rom (
    input  wire        clk,
    input  wire [14:0] addr,       // 0 .. 19199
    output reg  [11:0] rgb_data    // R[11:8] G[7:4] B[3:0]
);
 
    // Quartus loads the contents from map.mif when it compiles
    (* ram_init_file = "map.mif" *) reg [11:0] memory [0:19199];
 
    // Questa/ModelSim can't read the attribute above, so load the same
    // picture from map.hex in simulation only
    // synthesis translate_off
    initial $readmemh("map.hex", memory);
    // synthesis translate_on
 
    always @(posedge clk) begin
        rgb_data <= memory[addr];
    end
 
endmodule
