# Instruction set

One engine runs a program of 32 words, 16 bits each. Every instruction takes `1 + delay` ticks; a tick is `divider + 1` clocks. All effects of an instruction happen at the end of its first tick. After word 31 the program continues at word 0. An encoding that is not listed does nothing.

## State of an engine
| Name | Bits | After reset | Use |
|---|---|---|---|
| PC | 5 | 0 | address of the instruction |
| X, Y | 5 | 0 | counters |
| OSR | 8 | 0 | output shift register, bit 0 leaves first |
| ISR | 8 | 0 | input shift register, bits enter at bit 7 |
| pins | 5 | `00001` | output pins, pin 0 idles high |
| CRC | 16 | 0 | Protocol ALU |
| run counter | 3 | 0 | Protocol ALU, stops at 7 |
| last bit | 1 | 0 | last bit that went through the ALU, before line coding |
| last level | 1 | 1 | last sampled input level |
| failed | 1 | 0 | set by `check`, halts the engine |

A soft reset sets all of these and empties both FIFOs. It keeps the program and the configuration.

## Format
| Bits | 15-13 | 12-8 | 7-5 | 4-0 |
|---|---|---|---|---|
| | opcode | delay | sub | data |

With side-set on (`.side`), bit 12 is the level of pin 1 and the delay is bits 11-8. The level changes at the same clock edge as the other effects of the instruction, so pin 1 and a pin that the instruction sets change together. If the instruction waits, the level is already applied while it waits. It wins over `set` and `out` on pin 1. To change a data pin some time after a clock edge on pin 1, use two instructions.

## Encoding
| Assembly | Opcode | Sub | Data |
|---|---|---|---|
| `nop` | 000 | 0 | 0 |
| `set pins, v` | 001 | 0 | v |
| `set x, v` / `set y, v` | 001 | 1 / 2 | v |
| `wait l, p` | 010 | l | p = 0-4 |
| `in p` | 011 | 0 | `{lut, track, p}` |
| `in p inv` | 011 | 1 | `{lut, track, p}` |
| `in p drop` | 011 | 2 | `{lut, track, p}` |
| `in p drop inv` | 011 | 3 | `{lut, track, p}` |
| `in p skip` | 011 | 4 | `{lut, track, p}` |
| `out pins, n` | 100 | 0 | n = 2-8, 8 as 0 |
| `out bit` | 100 | 0 | `{lut, track, 001}` |
| `out x, n` / `out y, n` | 100 | 1 / 2 | n = 1-8, 8 as 0 |
| `out crc` / `out ~crc` | 100 | 3 / 4 | `{lut, track, 000}` |
| `out stuff` | 100 | 5 | `{lut, track, 000}` |
| `out half` | 100 | 6 | 10000 |
| `pull` / `pull rev` | 101 | 0 | 0 / 1 |
| `push` / `push rev` / `push x` | 101 | 1 | 0 / 1 / 2 |
| `init` | 101 | 2 | 0 |
| `check 0` / `check 1` | 110 | 0 / 1 | 0 |
| `check crc` | 110 | 2 | 0 |
| `check same, p` | 110 | 3 | p = 0-4 |
| `jmp a` | 111 | 0 | a |
| `jmp x--, a` / `jmp y--, a` | 111 | 1 / 2 | a |
| `jmp bit, a` | 111 | 3 | a |
| `jmp stuff, a` | 111 | 4 | a |
| `jmp crc, a` | 111 | 5 | a |
| `jmp txempty, a` | 111 | 6 | a |

## Behaviour
- **wait** holds the engine until the input has the level. Inputs pass two flip-flops first, so the engine sees them 2 clocks late.
- **pull** waits while the TX FIFO is empty; the pins keep their levels. **push** never waits: with a full RX FIFO the byte is lost and a flag in the status is set. It clears the ISR.
- **rev** reverses the bits of the byte, for protocols that send the most significant bit first.
- **in** samples one bit. `inv` inverts it for the ISR and the CRC, `drop` keeps it out of the ISR, `skip` keeps it out of the ISR and the CRC (a stuffed bit).
- **out pins, n** changes only pins n-1 to 0. Single bits always go to pin 0.
- **jmp x--** jumps if X is not 0 and decrements X in every case. `set x, 7` therefore makes 8 rounds.
- **check** compares: last bit, CRC = 0, or the present input level with the level sampled last. If the condition is not met the engine halts until a soft reset and the status shows it.

## Protocol ALU
Every single bit passes through it. It is set by configuration, not by instructions.

| Part | Configuration | Function |
|---|---|---|
| LUT | 8 bits | index `{phase, previous level, bit}`. Used with the flag `lut`: NRZI, Manchester, inversion |
| CRC | polynomial and start value, left-aligned in 16 bits | CRC of 1 to 16 bits. Parity is the 1-bit CRC with polynomial `0x8000` |
| run counter | limit 1-7 (0 = off), count equal bits or only 1s | `jmp stuff` is taken when the run has the length of the limit |

`track` feeds a bit to the CRC and the run counter. CRC bits that leave and stuffed bits go only to the run counter. `init` sets the CRC to its start value, the run counter to 0 and the last level to 1.

Assembler directives and syntax: `python asm.py` without arguments. Register map: `README.md`.
