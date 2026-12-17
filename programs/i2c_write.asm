; I2C controller, write. About 10 ticks per bit, clock stretching supported.
; uio0 SDA, uio1 SCL, both open drain with external pull-ups.
; The host sends (bytes - 1), then the bytes, address first.
; Pushes 1 if every byte was acknowledged. Pushes 0 after a missing
; acknowledge and halts, so that the unsent bytes are not taken for a new
; transfer: the host then does a soft reset.
.side
.opendrain 0 1
.inout 0 1
.div 1
        set pins, 3       side 1        ; both lines released
start:  pull              side 1
        out y, 5          side 1
        set pins, 0       side 1 [4]    ; START: SDA falls while SCL is high
byte:   pull rev          side 0
        set x, 7          side 0
bitl:   out bit           side 0 [4]
        wait 1, 1         side 1 [3]    ; release SCL, wait until it is really high
        jmp x--, bitl     side 0
        set pins, 1       side 0 [4]    ; release SDA for the acknowledge
        wait 1, 1         side 1 [2]
        in 0 drop         side 1
        jmp bit, nack     side 0
        jmp y--, byte     side 0
        set x, 1          side 0
stop:   set pins, 0       side 0 [4]
        wait 1, 1         side 1 [4]
        set pins, 1       side 1 [4]    ; STOP: SDA rises while SCL is high
        push x            side 1
        jmp bit, halt     side 1        ; last bit is still the acknowledge
        jmp start         side 1
halt:   jmp halt          side 1
nack:   set x, 0          side 0
        jmp stop          side 0
