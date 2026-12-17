; UART transmitter, 8N1, LSB first, 8 clocks per bit, TX on pin 0.
; Back-to-back bytes take exactly 80 clocks each.
start:  pull                 ; wait for a byte, line idles high
        set pins, 0 [6]      ; start bit: 7 + 1 clocks
        set x, 7
bitl:   out pins, 1 [6]
        jmp x--, bitl
        set pins, 1 [5]      ; stop bit: 6 + jmp + pull = 8 clocks
        jmp start
