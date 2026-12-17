; SWD controller. OUT1 SWCLK; uio0 SWDIO, open drain with a pull-up, read back as
; input 0. 8 ticks per bit. Data changes while SWCLK is low; both sides use the
; level before the rising edge, as CMSIS-DAP does.
; The host sends commands of one byte: [2:0] bits - 1, [3] 1 read, 0 write.
; A write is followed by one byte with the bits, LSB first. A read pushes one
; byte with the bits at its upper end: shift it right by 8 - bits.
; A turnaround is a read of one bit.
.side
.opendrain 0
.inout 0
.div 1
        set pins, 1       side 0        ; SWDIO released
start:  pull              side 0
        out x, 3          side 0
        out y, 1          side 0
        jmp y--, read     side 0
        pull              side 0
wbit:   out bit           side 0 [3]
        nop               side 1 [2]
        jmp x--, wbit     side 1
        jmp start         side 0
read:   set pins, 1       side 0        ; release SWDIO
rbit:   nop               side 0 [3]
        in 0              side 1 [2]
        jmp x--, rbit     side 1
        push              side 0
        jmp start         side 0
