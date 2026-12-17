; Is this a UART line with 8 data bits and no parity? Listens to the recorder.
; 8 ticks per bit. Samples each bit at 1/4 and 3/4: both must agree, so a wrong bit
; time halts the engine at the first edge inside a bit. Start must be 0, stop 1.
.listen
start:  wait 0, 0
        init
        in 0 drop            ; start bit, tick 2
        set x, 7             ; 6 for 7 data bits
        check 0  [1]
        check same, 0 [3]    ; tick 6
bitl:   in 0 [3]             ; tick 10, 18 ...
        check same, 0 [2]
        jmp x--, bitl
        in 0 drop            ; stop bit
        check 1
        push [1]
        check same, 0
        jmp start
