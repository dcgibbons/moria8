; rng.asm — Pure Intel 8080 32-bit Xorshift32 PRNG and poll entropy mixer.
;
; State lives strictly in abi_rng_seed (4 bytes LE at I8080_STATE_BASE + 0x08).
; Intel 8080 has no Z80 R refresh register, so entropy derives from
; CPM_BDOS_VEC and the 32-bit BDOS 6 idle-poll counter abi_entropy_poll.
; Included once by resident main.asm.

    IFNDEF CORE_8080_RNG_ASM
    DEFINE CORE_8080_RNG_ASM 1

; ============================================================
; rng_init_boot — Seed abi_rng_seed at startup from BDOS vector & poll counter
;
; Output: non-zero 32-bit state stored in abi_rng_seed
; Clobbers: AF, HL (preserves BC, DE)
; ============================================================
    EXPORT rng_init_boot
rng_init_boot:
    LD   HL, (CPM_BDOS_VEC)
    LD   A, L
    XOR  0x6D
    LD   (abi_rng_seed + 0), A
    LD   A, H
    RLCA
    XOR  0x2B
    LD   (abi_rng_seed + 1), A
    LD   A, L
    RRCA
    XOR  0x79
    LD   (abi_rng_seed + 2), A
    LD   A, H
    XOR  0xF5
    LD   (abi_rng_seed + 3), A
    CALL rng_mix_entropy
    RET

; ============================================================
; rng_mix_entropy — Mix abi_entropy_poll into abi_rng_seed and step Xorshift32
;
; Preserves: AF, BC, DE, HL
; ============================================================
    EXPORT rng_mix_entropy
rng_mix_entropy:
    PUSH AF
    PUSH HL

    LD   A, (abi_entropy_poll + 0)
    LD   HL, abi_rng_seed + 0
    XOR  (HL)
    XOR  0xA5
    LD   (HL), A

    LD   A, (abi_entropy_poll + 1)
    RLCA
    LD   HL, abi_rng_seed + 1
    XOR  (HL)
    LD   (HL), A

    LD   A, (abi_entropy_poll + 2)
    RRCA
    LD   HL, abi_rng_seed + 2
    XOR  (HL)
    LD   (HL), A

    LD   A, (abi_entropy_poll + 3)
    RLCA
    RLCA
    LD   HL, abi_rng_seed + 3
    XOR  (HL)
    LD   (HL), A

    CALL rng_next_u16
    POP  HL
    POP  AF
    RET

; ============================================================
; rng_next_u16 — Advance Xorshift32 (13, 17, 5) and return 16-bit value in HL
;
; Output: HL = pseudo-random 16-bit word
; Clobbers: AF (preserves BC, DE)
; ============================================================
    EXPORT rng_next_u16
rng_next_u16:
    PUSH BC
    PUSH DE

    ; Guard against absorbing all-zero state
    LD   HL, abi_rng_seed
    LD   A, (HL)
    INC  HL
    OR   (HL)
    INC  HL
    OR   (HL)
    INC  HL
    OR   (HL)
    JP   NZ, .nonzero
    LD   HL, abi_rng_seed
    LD   (HL), 0x19
    INC  HL
    LD   (HL), 0x3C
    INC  HL
    LD   (HL), 0x5A
    INC  HL
    LD   (HL), 0xA5
.nonzero:

    ; Step 1: x ^= x << 13  (3 logical right shifts of b2:b1:b0:0 -> bytes 3:2:1)
    LD   HL, (abi_rng_seed + 0) ; L = b0, H = b1
    LD   B, H                   ; B = b1
    LD   C, L                   ; C = b0
    LD   A, (abi_rng_seed + 2)  ; A = b2
    LD   D, 0
    LD   E, 3
.sh13:
    OR   A
    RRA
    LD   H, A                   ; save top byte in H
    LD   A, B
    RRA
    LD   B, A
    LD   A, C
    RRA
    LD   C, A
    LD   A, D
    RRA
    LD   D, A
    LD   A, H
    DEC  E
    JP   NZ, .sh13

    LD   HL, abi_rng_seed + 1
    LD   A, D
    XOR  (HL)
    LD   (HL), A
    INC  HL
    LD   A, C
    XOR  (HL)
    LD   (HL), A
    INC  HL
    LD   A, B
    XOR  (HL)
    LD   (HL), A

    ; Step 2: x ^= x >> 17  (1 logical right shift of b3:b2 -> bytes 1:0)
    LD   A, (abi_rng_seed + 3)
    OR   A
    RRA
    LD   B, A
    LD   A, (abi_rng_seed + 2)
    RRA
    LD   HL, abi_rng_seed + 0
    XOR  (HL)
    LD   (HL), A
    INC  HL
    LD   A, B
    XOR  (HL)
    LD   (HL), A

    ; Step 3: x ^= x << 5  (3 logical right shifts of b3:b2:b1:b0:0 -> bytes 3:2:1:0)
    LD   HL, (abi_rng_seed + 1) ; L = b1, H = b2
    LD   B, H                   ; B = b2
    LD   C, L                   ; C = b1
    LD   A, (abi_rng_seed + 0)  ; D = b0
    LD   D, A
    LD   E, 0
    LD   A, (abi_rng_seed + 3)  ; A = b3
    LD   H, 3
.sh5:
    OR   A
    RRA
    LD   L, A                   ; save top byte in L
    LD   A, B
    RRA
    LD   B, A
    LD   A, C
    RRA
    LD   C, A
    LD   A, D
    RRA
    LD   D, A
    LD   A, E
    RRA
    LD   E, A
    LD   A, L
    DEC  H
    JP   NZ, .sh5

    LD   HL, abi_rng_seed + 0
    LD   A, E
    XOR  (HL)
    LD   (HL), A
    INC  HL
    LD   A, D
    XOR  (HL)
    LD   (HL), A
    INC  HL
    LD   A, C
    XOR  (HL)
    LD   (HL), A
    INC  HL
    LD   A, B
    XOR  (HL)
    LD   (HL), A

    LD   HL, (abi_rng_seed + 2)
    POP  DE
    POP  BC
    RET

; ============================================================
; rng_next_u8 — Advance PRNG and return 8-bit pseudo-random value in A
;
; Output: A = pseudo-random byte (0..255)
; Preserves: BC, DE, HL
; ============================================================
    EXPORT rng_next_u8
rng_next_u8:
    PUSH HL
    CALL rng_next_u16
    LD   A, H
    POP  HL
    RET

; ============================================================
; rng_range — Return uniform pseudo-random integer in [0, A-1]
;
; Input:  A = N (exclusive upper bound, 1..255; N=0 returns A=0)
; Output: A = uniform value in [0, N-1]
; Preserves: BC, DE, HL
; ============================================================
    EXPORT rng_range
rng_range:
    OR   A
    RET  Z
    CP   1
    JP   NZ, .not_one
    XOR  A
    RET
.not_one:
    PUSH BC
    LD   C, A                   ; C = N
    DEC  A                      ; A = N - 1
    LD   B, A
    OR   A
    RRA
    OR   B
    LD   B, A
    OR   A
    RRA
    OR   A
    RRA
    OR   B
    LD   B, A
    OR   A
    RRA
    OR   A
    RRA
    OR   A
    RRA
    OR   A
    RRA
    OR   B
    LD   B, A                   ; B = smallest (2^k - 1) >= N - 1
.retry:
    CALL rng_next_u8
    AND  B
    CP   C
    JP   NC, .retry
    POP  BC
    RET

    ENDIF
