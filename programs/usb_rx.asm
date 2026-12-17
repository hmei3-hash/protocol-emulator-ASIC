; USB-style packet: NRZI, a 0 after six 1s, inverted CRC-16, LSB first (no SYNC or EOP)
; Receives one packet. The host first sends (data bytes - 1) through the TX FIFO.
; Pushes the data bytes, then 1 if the CRC is correct or 0 if not.
; 16 clocks per bit, idle high, the first bit must pull the line low.
.lut 0x99                       ; line = bit XNOR previous level
.stuff 6 ones
.poly 0x8005
.crcinit 0xFFFF
start:  init
        pull
        out y, 5
        wait 0, 0 [5]
        set x, 7
bitl:   in 0 lut track          ; clock 0: middle of the bit
        jmp stuff, stf          ; 1
next:   jmp x--, again          ; 2
        push
        jmp y--, more           ; 4
        set x, 15 [10]           ; 5
crcl:   in 0 drop lut track inv
        jmp stuff, stf2
next2:  jmp x--, again2
        set x, 0
        jmp crc, rep
        set x, 1
rep:    push x
        wait 1, 0
        jmp start
more:   set x, 7 [9]            ; 5
        jmp bitl
again:  jmp bitl [12]           ; 3
stf:    nop [13]                ; 2
        in 0 skip lut track     ; stuffed bit: only counted
        jmp next
again2: jmp crcl [12]
stf2:   nop [13]
        in 0 skip lut track
        jmp next2
