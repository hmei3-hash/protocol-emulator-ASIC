; UART receiver, 8N1, 8 clocks per bit, RX on input 0.
; Bits are sampled near their middle. A frame without a stop bit is discarded.
start:  wait 0, 0 [9]        ; falling edge = first clock of the start bit
        set x, 7
bitl:   in 0 [6]             ; 11, 19, 27 ... clocks after the edge
        jmp x--, bitl
        in 0 drop            ; stop bit
        jmp bit, good
        wait 1, 0            ; framing error: wait for an idle line
        jmp start
good:   push
        jmp start
