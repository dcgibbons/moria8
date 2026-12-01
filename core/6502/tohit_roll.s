#importonce
// tohit_roll.s — Shared 16-bit d20 + rng_range_word to-hit roller.
// Imported by combat.s and monster_attack.s (and early in Default on C128
// and Apple IIe so 128.play and a2.play keep headroom).

cmb_tohit_hi: .byte 0           // High byte of 16-bit to-hit (low: zp_combat_tohit)

// combat_roll_tohit — Roll d20 + 16-bit rng_range_word(tohit) >= zp_combat_atk
// Input:  cmb_tohit_hi:zp_combat_tohit = unsigned 16-bit hit chance
//         zp_combat_atk = unsigned 8-bit defender AC (or player level for theft)
// Output: carry set = hit, carry clear = miss
// Clobbers: A, X, Y, zp_temp0-zp_temp4
combat_roll_tohit:
    lda #20
    jsr rng_range               // [0,19], Z=1 iff 0
    beq !crt_miss+              // 0 (+1 = natural 1) -> always miss
    cmp #19
    beq !crt_hit+               // 19 (+1 = natural 20) -> always hit

    lda zp_combat_tohit
    sta zp_temp0
    ldx cmb_tohit_hi
    stx zp_temp1
    bne !crt_roll+              // >= 256 -> definitely >= 2
    cmp #2
    bcc !crt_miss+              // < 2 -> always miss
!crt_roll:
    jsr rng_range_word          // zp_temp3:zp_temp2 in [0, tohit-1]
    lda zp_temp3
    bne !crt_hit+               // roll >= 256 > any 8-bit AC/level
    lda zp_temp2
    cmp zp_combat_atk
    bcs !crt_hit+
!crt_miss:
    clc
    rts
!crt_hit:
    sec
    rts
