// Host side of the SPI port, shared by the chip testbenches.
// Needs in the module: sck, mosi, cs_n, uo, THALF (real).
    int          heng = 0;                       // engine addressed by the tasks below
    logic [31:0] rx;                             // last MISO bits of the last transfer
    task cs_on;  rx = 0; cs_n = 0; #(THALF); endtask
    task cs_off; #(THALF); cs_n = 1; #(4*THALF); endtask
    task bits_io(input logic [31:0] d, input int n);     // MSB first, CS_n stays low
        for (int i = n - 1; i >= 0; i--) begin
            mosi = d[i]; #(THALF); rx = {rx[30:0], uo[7]}; sck = 1; #(THALF); sck = 0;
        end
    endtask
    task send_bits(input logic [31:0] d, input int n); cs_on; bits_io(d, n); cs_off; endtask
    function logic [7:0] ha(input logic [7:0] a); return a | (heng ? 8'h40 : 8'h00); endfunction
    task wr(input logic [7:0] a, input logic [15:0] d); send_bits({8'h0, ha(a), d}, 24); endtask
    task tx(input logic [7:0] b); send_bits({16'h0, ha(8'h00), b}, 16); endtask
    logic [15:0] hst;                            // {tx ovf, full, empty, waiting, run, rx ovf, empty, 0, tx level[3:0], rx level[3:0]}
    task hstat; send_bits({8'h0, ha(8'h02), 16'h0}, 24); hst = rx[15:0]; endtask
    logic hvalid; logic [7:0] hbyte;
    task rd;                                     // one received byte, if there is one
        hstat; hvalid = ~hst[9]; hbyte = 0;
        if (hvalid) begin send_bits({16'h0, ha(8'h01), 8'h0}, 16); hbyte = rx[7:0]; end
    endtask
    logic [15:0] img [0:37];                     // a programs/*.mem file
    task load_img;                               // into engine heng, in two transfers; leaves it stopped
        wr(8'h05, 16'h0002);
        cs_on; bits_io({24'h0, ha(8'h20)}, 8); for (int i = 0; i < 32; i++) bits_io({16'h0, img[i]}, 16); cs_off;
        cs_on; bits_io({24'h0, ha(8'h06)}, 8); bits_io({16'h0, img[35]}, 16); bits_io({16'h0, img[36]}, 16);
               for (int i = 32; i < 35; i++) bits_io({16'h0, img[i]}, 16); cs_off;
        wr(8'h0C, img[37]);
    endtask
