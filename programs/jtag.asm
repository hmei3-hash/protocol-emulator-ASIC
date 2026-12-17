; JTAG controller. OUT0 TDI, OUT1 TCK, OUT2 TMS, IN0 TDO. 8 ticks per TCK.
; Each byte from the host makes two TCK cycles: bits 0 and 2 are TDI and TMS of
; the first, bits 4 and 6 of the second. After 8 cycles (4 bytes) the 8 TDO bits
; are pushed, the first one in bit 0. The host pads with TMS 0 in Run-Test/Idle.
.side
.div 1
start:  set y, 3          side 0
byte:   pull              side 0
        out pins, 4       side 0 [3]    ; TDI and TMS change while TCK is low
        in 0              side 1 [3]    ; TCK rises: the target samples, the chip reads TDO
        out pins, 4       side 0 [3]
        in 0              side 1 [2]
        jmp y--, byte     side 1
        push              side 0
        jmp start         side 0
