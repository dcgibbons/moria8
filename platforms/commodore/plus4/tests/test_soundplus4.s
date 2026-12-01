// test_soundplus4.s — Plus/4 TED sound driver unit tests

.pc = $1000 "Plus/4 sound test"

.encoding "screencode_mixed"

#import "../../../../core/6502/zeropage.s"
#import "../memory.s"
#import "../hal/layout.s"
#import "../hal/lifecycle_policy.s"
#import "../screen.s"
#import "../../../../core/6502/color.s"

.const TED_SOUND_CTRL = $ff11
#import "../sound.s"

test_idx: .byte 0

test_start:
    sei
    cld
    sta PLUS4_RAM_ENABLE
    ldx #$ff
    txs

    jsr test_sound_init
    jsr test_all_sfx
    jsr test_invalid_ids
    jsr test_update_and_stop
    jmp test_pass

// ------------------------------------------------------------
// 1. sound_init silences TED, clears timers, sets SFX_NONE,
//    preserves X/Y, and clears TED_BMP_SOUND freq hi bits while
//    leaving char-ROM / bitmap display bits valid.
// ------------------------------------------------------------
test_sound_init:
    lda #$55
    sta TED_SOUND_CTRL
    sta TED_SND1_LO
    sta TED_SND2_LO
    lda #$03
    sta TED_SND2_HI
    lda #$1f                    // bitmap bit 4 + char-ROM bit 2 + ch1 hi bits 0-1
    sta TED_BMP_SOUND
    lda #7
    sta zp_snd_timer
    sta zp_snd_phase
    lda #$03
    sta zp_snd_effect

    sec                         // verify hal_sound_init clears carry
    ldx #$55
    ldy #$aa
    jsr hal_sound_init
    bcs !fail+
    cpx #$55
    bne !fail+
    cpy #$aa
    bne !fail+

    lda TED_SOUND_CTRL
    and #$7f
    bne !fail+
    lda zp_snd_timer
    bne !fail+
    lda zp_snd_effect
    cmp #SFX_NONE
    bne !fail+
    lda TED_BMP_SOUND
    and #$3f
    cmp #$04                    // plus4_display_resync char-ROM bit set, ch1 hi cleared
    bne !fail+
    rts
!fail:
    jmp test_fail

// ------------------------------------------------------------
// 2. hal_sound_play sets expected TED registers, non-zero ctrl
//    and timer, preserves X/Y, and preserves TED_BMP_SOUND
//    display state bits 2-5 across all 10 SFX_* IDs.
// ------------------------------------------------------------
test_all_sfx:
    lda #0
    sta test_idx
!loop:
    jsr hal_sound_init
    lda TED_BMP_SOUND
    and #$c3
    ora #$14                    // set bitmap base bit 4 + char-ROM bit 2
    sta TED_BMP_SOUND

    sec
    ldx #$33
    ldy #$77
    lda test_idx
    jsr hal_sound_play
    bcs !fail+
    cpx #$33
    bne !fail+
    cpy #$77
    bne !fail+

    ldx test_idx
    lda zp_snd_effect
    cmp test_idx
    bne !fail+
    lda zp_snd_timer
    beq !fail+
    cmp sfx_dur,x
    bne !fail+

    lda TED_SOUND_CTRL
    and #$7f
    beq !fail+
    cmp sfx_ctrl,x
    bne !fail+

    lda TED_SND1_LO
    cmp sfx_lo,x
    bne !fail+
    lda TED_SND2_LO
    cmp sfx_lo,x
    bne !fail+

    lda TED_SND2_HI
    and #$03
    cmp sfx_hi,x
    bne !fail+

    lda TED_BMP_SOUND
    and #$03
    cmp sfx_hi,x
    bne !fail+
    lda TED_BMP_SOUND
    and #$3c
    cmp #$14                    // display bits 2-5 preserved untouched
    bne !fail+

    inc test_idx
    lda test_idx
    cmp #10
    bcc !loop-
    rts
!fail:
    jmp test_fail

// ------------------------------------------------------------
// 3. Invalid IDs (SFX_NONE = $ff, 10 = $0a) are ignored safely
//    and preserve X/Y and any active sound.
// ------------------------------------------------------------
test_invalid_ids:
    jsr hal_sound_init
    lda #SFX_PICKUP
    jsr hal_sound_play

    ldx #$42
    ldy #$99
    lda #SFX_NONE
    jsr hal_sound_play
    bcs !fail+
    cpx #$42
    bne !fail+
    cpy #$99
    bne !fail+
    lda zp_snd_effect
    cmp #SFX_PICKUP
    bne !fail+
    lda TED_SOUND_CTRL
    and #$7f
    cmp sfx_ctrl + SFX_PICKUP
    bne !fail+

    ldx #$42
    ldy #$99
    lda #10
    jsr hal_sound_play
    bcs !fail+
    cpx #$42
    bne !fail+
    cpy #$99
    bne !fail+
    lda zp_snd_effect
    cmp #SFX_PICKUP
    bne !fail+
    lda TED_SOUND_CTRL
    and #$7f
    cmp sfx_ctrl + SFX_PICKUP
    bne !fail+
    rts
!fail:
    jmp test_fail

// ------------------------------------------------------------
// 4. hal_sound_update waits for rising raster bit-7 edge;
//    sound_step sweeps frequency by signed sfx_delta, decays volume,
//    and silences TED cleanly when zp_snd_timer reaches 0;
//    hal_sound_stop also silences active sound immediately.
// ------------------------------------------------------------
test_update_and_stop:
    jsr hal_sound_init
    lda #SFX_PICKUP
    jsr hal_sound_play

    // Same raster phase -> hal_sound_update does not step
    lda TED_RASTER_LO
    and #$80
    sta zp_snd_phase
    sec
    ldx #$12
    ldy #$34
    jsr hal_sound_update
    bcs !fail_top+
    cpx #$12
    bne !fail_top+
    cpy #$34
    bne !fail_top+
    lda zp_snd_timer
    cmp sfx_dur + SFX_PICKUP
    bne !fail_top+

    // SFX_PICKUP starts at $0318 with delta +22 ($16), vol 4, dur 5.
    // Step 1: timer 5 -> 4, freq -> $032E, vol -> 4
    jsr sound_step
    bcs !fail_top+
    lda zp_snd_timer
    cmp #4
    bne !fail_top+
    lda TED_SND1_LO
    cmp #($18 + 22)
    bne !fail_top+
    lda TED_SOUND_CTRL
    and #$0f
    cmp #4
    bne !fail_top+

    // Step 2: timer 4 -> 3, vol decays -> 3
    jsr sound_step
    bcs !fail_top+
    lda zp_snd_timer
    cmp #3
    bne !fail_top+
    lda TED_SOUND_CTRL
    and #$0f
    cmp #3
    beq !down_sweep+
!fail_top:
    jmp test_fail
!down_sweep:

    // Test downward sweep (SFX_BUMP $0180 + -20 = $016C)
    jsr hal_sound_init
    lda #SFX_BUMP
    jsr hal_sound_play
    jsr sound_step              // $0180 - 20 = $016C
    bcs !fail+
    lda TED_SND2_HI
    and #$03
    cmp #$01
    bne !fail+
    lda TED_SND2_LO
    cmp #($80 - 20)
    bne !fail+

    // Final step (timer 1 -> 0) silences TED
    lda #1
    sta zp_snd_timer
    sec
    ldx #$12
    ldy #$34
    jsr sound_step
    bcs !fail+
    cpx #$12
    bne !fail+
    cpy #$34
    bne !fail+
    lda TED_SOUND_CTRL
    and #$7f
    bne !fail+
    lda zp_snd_timer
    bne !fail+
    lda zp_snd_effect
    cmp #SFX_NONE
    bne !fail+

    sec
    jsr hal_sound_update        // idle update keeps silence and C = 0
    bcs !fail+
    lda TED_SOUND_CTRL
    and #$7f
    bne !fail+

    lda #SFX_DEATH
    jsr hal_sound_play
    sec
    ldx #$78
    ldy #$9a
    jsr hal_sound_stop
    bcs !fail+
    cpx #$78
    bne !fail+
    cpy #$9a
    bne !fail+
    lda TED_SOUND_CTRL
    and #$7f
    bne !fail+
    lda zp_snd_effect
    cmp #SFX_NONE
    bne !fail+
    rts
!fail:
    jmp test_fail

test_fail:
    jmp test_fail

test_pass:
    jmp test_pass
