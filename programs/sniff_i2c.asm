; Reads an I2C transfer: address byte, then the data bytes. Input 0 SDA, 1 SCL.
; Halts if nobody acknowledges the address. One START per run.
.listen
        wait 1, 1
        wait 0, 0            ; START: SDA falls while SCL is high
byte:   set x, 7
bitl:   wait 0, 1
        wait 1, 1
        in 0
        jmp x--, bitl
        push rev
        wait 0, 1
        wait 1, 1
        in 0 drop            ; acknowledge bit
        jmp y--, byte        ; Y is 0 only after the address byte
        check 0
        jmp byte
