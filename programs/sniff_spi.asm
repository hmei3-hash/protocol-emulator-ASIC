; Reads one data line of an SPI bus, mode 0, MSB first.
; Input 0 data, 1 SCK, 2 CS_n.
.listen
        wait 1, 2
        wait 0, 2
byte:   set x, 7
bitl:   wait 0, 1
        wait 1, 1
        in 0
        jmp x--, bitl
        push rev
        jmp byte
