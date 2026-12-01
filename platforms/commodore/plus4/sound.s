// sound.s — Plus/4 TED sound effects (soft pitch-swept effects + raster decay)
//
// Maps Moria8's 10 semantic SFX_* IDs onto MOS 7360/8360 TED audio hardware:
//   - Channel 1 ($FF0E lo, $FF12 bits 0-1 hi, $FF11 bit 4 = $10): square tone
//   - Channel 2 ($FF0F lo, $FF10 bits 0-1 hi, $FF11 bit 6 = $40): white noise
//   - Master control ($FF11): bits 0-3 volume (3..5 soft), bits 4-6 enables
//
// Timing & envelope:
//   - hal_sound_update polls TED_RASTER_LO ($FF1D) bit 7 rising edge (~50/60 Hz)
//     instead of unthrottled SCNKEY polling, bounding effects to 50-280 ms.
//   - All 10 sweeps stay strictly within one 256-byte divider page so only lo
//     updates per frame while volume fades linearly to zero before silence.
//
// CRITICAL: $FF12 (TED_BMP_SOUND) bits 2-7 hold TED character-ROM and bitmap base
// display flags protected by plus4_display_resync. Every $FF12 write uses a
// read-modify-write (lda TED_BMP_SOUND : and #$fc : ora hi : sta TED_BMP_SOUND).

.const TED_RASTER_LO = $ff1d
.const TED_SND1_ON   = $10
.const TED_SND2_ON   = $20
.const TED_NOISE2    = $40

.const SFX_NONE         = $ff
.const SFX_BUMP         = $00
.const SFX_HIT          = $01
.const SFX_MISS         = $02
.const SFX_PICKUP       = $03
.const SFX_DEATH        = $04
.const SFX_LEVELUP      = $05
.const SFX_SPELL        = $06
.const SFX_SPELL_FAIL   = $07
.const SFX_HUNGER_WARN  = $08
.const SFX_HUNGER_FAINT = $09

snd_lo:    .byte 0
snd_ctrl:  .byte 0
snd_delta: .byte 0

// sound_init / hal_sound_init / hal_sound_stop — Silence TED and clear ch1 hi bits.
// Preserves: X, Y. Output: C = 0.
sound_init:
    lda TED_BMP_SOUND
    and #$fc
    sta TED_BMP_SOUND
    jsr plus4_display_resync
sound_silence:
    lda #0
    sta TED_SOUND_CTRL
    sta zp_snd_timer
    lda #SFX_NONE
    sta zp_snd_effect
!done:
    clc
    rts
.label hal_sound_init = sound_init
.label hal_sound_stop = sound_init

// sound_write_lo — Latch 8-bit frequency lo byte A to both TED channels.
// Preserves: X, Y.
sound_write_lo:
    sta snd_lo
    sta TED_SND1_LO
    sta TED_SND2_LO
    rts

// hal_sound_update — Advance active envelope on 50/60 Hz raster edge (~16.7-20 ms/tick).
// Preserves: X, Y. Output: C = 0.
hal_sound_update:
    lda zp_snd_timer
    beq !done-
    lda TED_RASTER_LO
    and #$80
    cmp zp_snd_phase
    beq !done-
    sta zp_snd_phase
    bpl !done-
sound_step:
    dec zp_snd_timer
    beq sound_silence
    lda snd_lo
    clc
    adc snd_delta
    jsr sound_write_lo
    lda snd_ctrl
    and #$0f
    cmp zp_snd_timer
    bcc !done_step+
    lda snd_ctrl
    and #$70
    ora zp_snd_timer
    sta TED_SOUND_CTRL
!done_step:
    clc
    rts

// sound_play / hal_sound_play — Start TED sound effect A (0..9); ignore >= 10 / SFX_NONE.
// Preserves: X, Y. Output: C = 0.
sound_play:
    cmp #10
    bcs !done-
    sta zp_snd_effect
    txa
    pha
    ldx zp_snd_effect
    lda TED_RASTER_LO
    and #$80
    sta zp_snd_phase
    lda sfx_lo,x
    jsr sound_write_lo
    lda sfx_hi,x
    sta TED_SND2_HI
    lda TED_BMP_SOUND
    and #$fc
    ora sfx_hi,x
    sta TED_BMP_SOUND
    lda sfx_delta,x
    sta snd_delta
    lda sfx_dur,x
    sta zp_snd_timer
    lda sfx_ctrl,x
    sta snd_ctrl
    sta TED_SOUND_CTRL
    pla
    tax
    clc
    rts
.label hal_sound_play = sound_play

// Effect parameter tables (indexed by SFX_BUMP..SFX_HUNGER_FAINT = 0..9)
// Page-safe 8-bit sweeps: N stays within one 256-byte divider page per effect.
// Order:      BUMP           HIT            MISS           PICKUP         DEATH          LEVELUP        SPELL          SPELL_FAIL     WARN           FAINT
sfx_ctrl:
    .byte TED_NOISE2|3, TED_NOISE2|5, TED_NOISE2|3, TED_SND1_ON|4, TED_NOISE2|5, TED_SND1_ON|5, TED_SND1_ON|4, TED_NOISE2|3, TED_SND1_ON|3, TED_SND1_ON|3
sfx_lo:
    .byte $80,          $a0,          $40,          $18,          $d0,          $2a,          $10,          $80,          $20,          $e0
sfx_hi:
    .byte $01,          $02,          $03,          $03,          $02,          $03,          $03,          $02,          $02,          $01
sfx_delta:
    .byte <(-20),       <(-28),       <(-16),       22,           <(-14),       13,           16,           <(-24),       <(-10),       <(-12)
sfx_dur:
    .byte 3,            4,            3,            5,            14,           9,            6,            4,            4,            6
