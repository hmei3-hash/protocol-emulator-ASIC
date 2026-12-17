; USB-style packet: NRZI, a 0 after six 1s, inverted CRC-16, LSB first (no SYNC or EOP)
; Sends the bytes in the TX FIFO as one packet: data, CRC, bit stuffing, line code.
; The packet ends when the FIFO is empty. 16 clocks per bit, idle high.
.lut 0x99                       ; line = bit XNOR previous level
.stuff 6 ones
.poly 0x8005
.crcinit 0xFFFF
start:  set pins, 1
        init
byte:   pull
        set x, 7
bitl:   out bit lut track       ; clock 0 of the bit
        jmp stuff, stf [1]      ; 1
next:   jmp x--, again          ; 3
        jmp txempty, tail       ; 4
        jmp byte [8]            ; 5, pull at 14, set x at 15
again:  jmp bitl [11]           ; 4
stf:    nop [12]                ; 3
        out stuff lut track [1] ; one extra bit
        jmp next
tail:   set x, 15 [10]           ; 5
crcl:   out ~crc lut track
        jmp stuff, stf2 [1]
next2:  jmp x--, again2
        nop [11]
        set pins, 1 [31]
        jmp start
again2: jmp crcl [11]
stf2:   nop [12]
        out stuff lut track [1]
        jmp next2
