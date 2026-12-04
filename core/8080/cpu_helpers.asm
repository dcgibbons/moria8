; cpu_helpers.asm — Compact pure Intel 8080 memory & 16-bit helpers.
;
; Replaces Z80 LDIR/SBC HL/CP HL,DE idioms without Z80-only instructions.
; Included once by resident main.asm.

    IFNDEF CORE_8080_CPU_HELPERS_ASM
    DEFINE CORE_8080_CPU_HELPERS_ASM 1

; ============================================================
; memcpy_hl_de_bc — Copy BC bytes from (HL) to (DE) (forward).
; Handles BC == 0 safely.
; Clobbers: AF, BC, DE, HL
; ============================================================
    EXPORT memcpy_hl_de_bc
memcpy_hl_de_bc:
    LD   A, B
    OR   C
    RET  Z
.loop:
    LD   A, (HL)
    LD   (DE), A
    INC  HL
    INC  DE
    DEC  BC
    LD   A, B
    OR   C
    JP   NZ, .loop
    RET

; ============================================================
; memzero_hl_bc / memset_hl_bc_a — Fill BC bytes at (HL) with 0 or A.
; Handles BC == 0 safely.
; Clobbers: AF, BC, HL
; ============================================================
    EXPORT memzero_hl_bc
memzero_hl_bc:
    XOR  A
    ; fall through to memset_hl_bc_a

    EXPORT memset_hl_bc_a
memset_hl_bc_a:
    PUSH DE
    LD   D, A
    LD   A, B
    OR   C
    JP   Z, .done
.loop:
    LD   (HL), D
    INC  HL
    DEC  BC
    LD   A, B
    OR   C
    JP   NZ, .loop
.done:
    LD   A, D
    POP  DE
    RET

; ============================================================
; sub_hl_de / sbc_hl_bc — 16-bit subtract into HL.
; Sets CF = borrow and Z = (HL == 0), S = H[7]. Preserves BC, DE.
; ============================================================
    EXPORT sub_hl_de
sub_hl_de:
    LD   A, L
    SUB  E
    LD   L, A
    LD   A, H
    SBC  A, D
    LD   H, A
_hl_flags_tail:
    JP   C, _hl_flags_cf1
    OR   A
    RET  NZ
    OR   L
    RET  Z
    LD   A, 1
    OR   A
    RET
_hl_flags_cf1:
    OR   A
    JP   NZ, _hl_ret_cf1
    OR   L
    JP   Z, _hl_ret_cf1
    LD   A, 1
    OR   A
_hl_ret_cf1:
    SCF
    RET

    EXPORT sbc_hl_bc
sbc_hl_bc:
    LD   A, L
    SBC  A, C
    LD   L, A
    LD   A, H
    SBC  A, B
    LD   H, A
    JP   _hl_flags_tail

; ============================================================
; neg_a — Two's complement negate A (Z80 NEG replacement).
; Sets A = -A, CF = (A_in != 0), Z, S. Preserves BC, DE, HL.
; ============================================================
    EXPORT neg_a
neg_a:
    PUSH BC
    LD   B, A
    XOR  A
    SUB  B
    POP  BC
    RET

; ============================================================
; hl_add_a / hl_add_signed_a — Add unsigned/signed 8-bit A to HL.
; Preserves AF, BC, DE (modifies HL only).
; ============================================================
    EXPORT hl_add_a
hl_add_a:
    PUSH AF
    ADD  A, L
    LD   L, A
    JP   NC, .done
    INC  H
.done:
    POP  AF
    RET

    EXPORT hl_add_signed_a
hl_add_signed_a:
    PUSH AF
    OR   A
    JP   M, .neg
    ADD  A, L
    LD   L, A
    JP   NC, .done
    INC  H
.done:
    POP  AF
    RET
.neg:
    ADD  A, L
    LD   L, A
    JP   C, .done
    DEC  H
    POP  AF
    RET

; ============================================================
; ld_hl_ind_hl / ld_de_ind_hl — Load 16-bit LE word from (HL).
; ld_hl_ind_hl preserves AF, BC, DE. ld_de_ind_hl preserves AF, BC, HL.
; ============================================================
    EXPORT ld_hl_ind_hl
ld_hl_ind_hl:
    PUSH AF
    LD   A, (HL)
    INC  HL
    LD   H, (HL)
    LD   L, A
    POP  AF
    RET

    EXPORT ld_de_ind_hl
ld_de_ind_hl:
    LD   E, (HL)
    INC  HL
    LD   D, (HL)
    DEC  HL
    RET

; ============================================================
; cmp_hl_de — Unsigned 16-bit compare HL vs DE.
; Output: CF = 1 if HL < DE, Z = 1 if HL == DE, CF = 0 && Z = 0 if HL > DE
; Preserves: BC, DE, HL (clobbers AF)
; ============================================================
    EXPORT cmp_hl_de
cmp_hl_de:
    LD   A, H
    CP   D
    RET  NZ
    LD   A, L
    CP   E
    RET

    ENDIF
