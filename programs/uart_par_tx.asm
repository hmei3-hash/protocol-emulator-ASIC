; UART transmitter, 8E1 (even parity), 8 clocks per bit, TX on pin 0.
; Parity is the 1-bit CRC. For odd parity use .crcinit 0x8000
.poly 0x8000
.crcinit 0x0000
start:  pull
        init
        set pins, 0 [6]      ; start bit
        set x, 7
bitl:   out bit track [6]
        jmp x--, bitl
        out crc [7]          ; parity bit
        set pins, 1 [4]      ; stop bit: 5 + jmp + pull + init = 8 clocks
        jmp start
