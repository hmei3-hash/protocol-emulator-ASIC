; UART receiver, 8E1, 8 clocks per bit, RX on input 0.
; Bytes with a framing or parity error are discarded.
.poly 0x8000
.crcinit 0x0000
start:  wait 0, 0 [8]
        init
        set x, 7
bitl:   in 0 track [6]
        jmp x--, bitl
        in 0 drop track [7]  ; parity bit: into the CRC, not into the byte
        in 0 drop            ; stop bit
        jmp bit, chk
        wait 1, 0
        jmp start
chk:    jmp crc, start       ; CRC != 0: parity error
        jmp good
.org 31
good:   push                 ; address 31 wraps to 0 for free
