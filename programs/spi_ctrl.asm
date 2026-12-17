; SPI controller, mode 0, MSB first, full duplex, 8 ticks per bit.
; OUT0 MOSI, OUT1 SCK, OUT2 CS_n, IN0 MISO.
; The host sends (bytes - 1), then the bytes. Every received byte is pushed.
.side
.div 1
        set pins, 4       side 0        ; CS_n high
start:  pull              side 0
        out y, 5          side 0
        set pins, 0       side 0 [3]    ; CS_n low
byte:   pull rev          side 0
        set x, 7          side 0
bitl:   out bit           side 0 [3]    ; data changes while SCK is low
        in 0              side 1 [1]    ; SCK rises, sample
        jmp x--, bitl     side 1 [1]
        push rev          side 0
        jmp y--, byte     side 0
        set pins, 4       side 0 [7]    ; CS_n high
        jmp start         side 0
