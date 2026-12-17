; Is this a UART line with 8 data bits and no parity? Listens to the recorder.
; 8 ticks per bit. Samples each bit twice, 2 to 3 and 5 to 6 ticks after its start:
; both must agree, so a wrong bit time halts the engine at an edge inside a bit.
; A quarter bit is left on both sides. Start must be 0, stop 1.
.listen
start:  wait 0, 0
        init
        in 0 drop            ; start bit, tick 2
        set x, 7             ; 6 for 7 data bits
        check 0
        check same, 0 [4]    ; tick 5
bitl:   in 0 [2]             ; tick 10, 18 ...
        check same, 0 [3]
        jmp x--, bitl
        in 0 drop            ; stop bit
        check 1
        push
        check same, 0
        jmp start
