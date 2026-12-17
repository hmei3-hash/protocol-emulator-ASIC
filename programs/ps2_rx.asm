; PS/2 host, receive. IN0 DATA, IN1 CLOCK, both open drain; the device clocks.
; Reads at each falling clock edge: start 0, 8 data bits LSB first, odd parity,
; stop 1. A frame with a wrong start, parity or stop bit halts the engine.
.poly 0x8000
.crcinit 0x8000       ; odd parity: data and parity bit together give CRC 0
start:  wait 1, 1
        wait 0, 1
        init
        in 0 drop
        check 0               ; start bit
        set x, 7
bitl:   wait 1, 1
        wait 0, 1
        in 0 track
        jmp x--, bitl
        wait 1, 1
        wait 0, 1
        in 0 track drop       ; parity
        check crc
        wait 1, 1
        wait 0, 1
        in 0 drop
        check 1               ; stop bit
        push
        jmp start
