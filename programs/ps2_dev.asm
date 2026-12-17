; PS/2 device, send: the chip acts as a keyboard. uio0 DATA, uio1 CLOCK (side-set),
; both open drain with pull-ups. Sends every byte from the host as a frame:
; start 0, 8 data bits LSB first, odd parity, stop 1. DATA changes one tick after
; the rising clock edge, the host reads at the falling edge one tick later.
; Side-set moves CLOCK at the same edge as the instruction moves DATA, so the
; rising edge needs an instruction of its own.
; .div 1000 at 50 MHz: 20 us per tick, 80 us per bit, 12.5 kHz.
; Does not watch for a host that holds CLOCK low to stop it.
.side
.opendrain 0 1
.poly 0x8000
.crcinit 0x0000
.div 1000
        set pins, 1       side 1        ; both released
start:  pull              side 1
        init              side 1
        set x, 7          side 1
        set pins, 0       side 1 [1]    ; start bit
        nop               side 0 [1]
bitl:   nop               side 1        ; CLOCK rises
        out bit track     side 1        ; DATA changes 1 tick later
        jmp x--, bitl     side 0 [1]    ; CLOCK falls: the host reads
        nop               side 1
        out ~crc          side 1        ; odd parity
        nop               side 0 [1]
        nop               side 1
        set pins, 1       side 1        ; stop bit
        nop               side 0 [1]
        jmp start         side 1 [7]
