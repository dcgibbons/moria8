; numeric_format.asm — Pure Intel 8080 unsigned ASCII decimal and hex formatters.
;
; Included once by resident main.asm.

    IFNDEF CORE_8080_NUMERIC_FORMAT_ASM
    DEFINE CORE_8080_NUMERIC_FORMAT_ASM 1

; ============================================================
; fmt_u8_dec — Format unsigned 8-bit A as NUL-terminated ASCII decimal
;
; Input:  A  = unsigned value (0..255)
;         DE = destination buffer (>= 4 bytes)
; Output: DE = points to trailing NUL byte (ready for chaining)
;         B  = digit count written (1..3, excluding NUL)
; Clobbers: AF, HL, C
; ============================================================
    EXPORT fmt_u8_dec
fmt_u8_dec:
    LD   L, A
    LD   H, 0
    ; fall through to fmt_u16_dec

; ============================================================
; fmt_u16_dec — Format unsigned 16-bit HL as NUL-terminated ASCII decimal
;
; Input:  HL = unsigned value (0..65535)
;         DE = destination buffer (>= 6 bytes)
; Output: DE = points to trailing NUL byte (ready for chaining)
;         B  = digit count written (1..5, excluding NUL)
; Clobbers: AF, HL, C
; ============================================================
    EXPORT fmt_u16_dec
fmt_u16_dec:
    PUSH DE                     ; [dest]
    LD   DE, .pow10_tbl
    LD   B, 0                   ; B = digits emitted so far
    LD   C, 4                   ; 4 decade powers: 10000, 1000, 100, 10
.pow_loop:
    PUSH BC                     ; [dest, B:C]
    LD   A, (DE)
    LD   C, A
    INC  DE
    LD   A, (DE)
    LD   B, A                   ; BC = power of 10
    INC  DE                     ; DE -> next power
    EX   (SP), HL               ; [dest, val]; HL = B:C (digit_count:rem_decades)
    EX   DE, HL                 ; DE = B:C, HL = &next_pow
    EX   (SP), HL               ; [dest, &next_pow]; HL = val
    PUSH DE                     ; [dest, &next_pow, B:C]

    LD   A, '0' - 1
.sub_loop:
    INC  A
    PUSH AF
    LD   A, L
    SUB  C
    LD   L, A
    LD   A, H
    SBC  A, B
    LD   H, A
    JP   NC, .sub_cont
    POP  AF                     ; restore digit A (overshot)
    ADD  HL, BC                 ; restore HL
    JP   .sub_done
.sub_cont:
    POP  AF
    JP   .sub_loop

.sub_done:
    POP  BC                     ; B = digit_count, C = rem_decades
    POP  DE                     ; DE = &next_pow
    EX   (SP), HL               ; [val]; HL = dest
    CP   '0'
    JP   NZ, .emit
    PUSH AF
    LD   A, B
    OR   A                      ; suppress leading zeroes while B == 0
    JP   Z, .skip_emit
    POP  AF
.emit:
    LD   (HL), A
    INC  HL
    INC  B
    JP   .next_pow
.skip_emit:
    POP  AF
.next_pow:
    EX   (SP), HL               ; [dest]; HL = val
    DEC  C
    JP   NZ, .pow_loop

    ; Final ones digit (0..9 remaining in L)
    LD   A, L
    ADD  A, '0'
    POP  DE                     ; DE = dest
    LD   (DE), A
    INC  DE
    INC  B
    XOR  A
    LD   (DE), A                ; NUL terminator (DE stays pointing at NUL)
    RET

.pow10_tbl:
    DW 10000, 1000, 100, 10

; ============================================================
; fmt_u16_hex — Format 16-bit HL as 4 uppercase hex digits + NUL
;
; Input:  HL = 16-bit value, DE = destination buffer (>= 5 bytes)
; Output: DE = points to trailing NUL byte
; Clobbers: AF
; ============================================================
    EXPORT fmt_u16_hex
fmt_u16_hex:
    LD   A, H
    CALL fmt_u8_hex
    LD   A, L
    ; fall through to fmt_u8_hex

; ============================================================
; fmt_u8_hex — Format 8-bit A as 2 uppercase hex digits + NUL
;
; Input:  A  = 8-bit value, DE = destination buffer (>= 3 bytes)
; Output: DE = points to trailing NUL byte
; Clobbers: AF
; ============================================================
    EXPORT fmt_u8_hex
fmt_u8_hex:
    PUSH AF
    RRCA
    RRCA
    RRCA
    RRCA
    CALL .nibble
    POP  AF
    CALL .nibble
    XOR  A
    LD   (DE), A
    RET
.nibble:
    AND  0x0F
    ADD  A, '0'
    CP   '9' + 1
    JP   C, .store
    ADD  A, 'A' - ('9' + 1)
.store:
    LD   (DE), A
    INC  DE
    RET

    ENDIF
