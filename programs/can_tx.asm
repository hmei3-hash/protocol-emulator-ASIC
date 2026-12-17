; CAN-style bit stream: complement after five equal bits, CRC-15, MSB first (no arbitration or ACK)
; Sends the bytes in the TX FIFO as one packet: data, CRC, bit stuffing, line code.
; The packet ends when the FIFO is empty. 16 clocks per bit, idle high.
.lut 0xAA                       ; line = bit
.stuff 5
.poly 0x8B32                    ; CRC-15 0x4599, left-aligned
.crcinit 0x0000
start:  set pins, 1
        init
byte:   pull rev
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
tail:   set x, 14 [10]           ; 5
crcl:   out crc lut track
        jmp stuff, stf2 [1]
next2:  jmp x--, again2
        nop [11]
        set pins, 1 [31]
        jmp start
again2: jmp crcl [11]
stf2:   nop [12]
        out stuff lut track [1]
        jmp next2
