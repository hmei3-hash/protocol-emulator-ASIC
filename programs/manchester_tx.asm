; Manchester transmitter (IEEE 802.3: 1 = low then high), 16 clocks per bit,
; LSB first, one byte at a time, idle low.
; LUT index {half, line, bit}: first half = inverted bit, second half = bit
.lut 0xA5
        set pins, 0
start:  pull
        set x, 7
bitl:   out bit lut [7]
        out half [6]
        jmp x--, bitl
        set pins, 0 [31]
        jmp start
