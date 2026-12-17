; I2C controller, read. Pins and timing as in i2c_write.
; The host sends (bytes to read - 1), then the address byte with the read bit set.
; Pushes the bytes. Nothing is pushed if the address is not acknowledged.
.side
.opendrain 0 1
.inout 0 1
.div 1
        set pins, 3       side 1
start:  pull              side 1
        out y, 5          side 1
        set pins, 0       side 1 [4]    ; START
        pull rev          side 0
        set x, 7          side 0
abit:   out bit           side 0 [4]
        wait 1, 1         side 1 [3]
        jmp x--, abit     side 0
        set pins, 1       side 0 [4]
        wait 1, 1         side 1 [2]
        in 0 drop         side 1
        jmp bit, stop     side 0        ; no acknowledge
byte:   set x, 7          side 0
bitl:   set pins, 1       side 0 [4]    ; SDA belongs to the target
        wait 1, 1         side 1 [2]
        in 0              side 1
        jmp x--, bitl     side 0
        push rev          side 0
        jmp y--, ack      side 0
        set pins, 1       side 0 [3]    ; last byte: not acknowledged
        wait 1, 1         side 1 [3]
        nop               side 0        ; SCL falls first, then SDA
stop:   set pins, 0       side 0 [4]
        wait 1, 1         side 1 [4]
        set pins, 1       side 1 [4]    ; STOP
        jmp start         side 1
ack:    set pins, 0       side 0 [3]
        wait 1, 1         side 1 [3]
        jmp byte          side 0
