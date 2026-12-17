; As guess_uart.asm, with a parity bit. Even: .crcinit 0x0000, odd: 0x8000.
.listen
.poly 0x8000
.crcinit 0x0000
start:  wait 0, 0
        init
        in 0 drop
        set x, 7             ; 6 for 7 data bits
        check 0  [1]
        check same, 0 [3]
bitl:   in 0 track [3]
        check same, 0 [2]
        jmp x--, bitl
        in 0 track drop      ; parity bit
        check crc [2]
        check same, 0 [3]
        in 0 drop            ; stop bit
        check 1
        push [1]
        check same, 0
        jmp start
