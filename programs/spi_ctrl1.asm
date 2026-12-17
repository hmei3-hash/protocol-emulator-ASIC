; SPI controller, mode 1 (CPOL 0, CPHA 1), MSB first, full duplex, 8 ticks per bit.
; OUT0 MOSI, OUT1 SCK, OUT2 CS_n, IN0 MISO. Host side as in spi_ctrl.asm (mode 0).
; The bit loop depends only on CPOL xor CPHA, the idle level of SCK only on CPOL:
; modes 1 and 2 share the loop, modes 0 and 3 too.
.side
.div 1
        set pins, 4       side 0        ; CS_n high, SCK idle
start:  pull              side 0
        out y, 5          side 0
        set pins, 0       side 0 [3]    ; CS_n low
byte:   pull rev          side 0
        set x, 7          side 0
bitl:   out bit           side 1 [3]    ; data changes, one tick after this SCK edge
        in 0              side 0 [1]    ; the other edge: sample
        jmp x--, bitl     side 0 [1]
        push rev          side 0
        jmp y--, byte     side 0
        set pins, 4       side 0 [7]    ; CS_n high
        jmp start         side 0
