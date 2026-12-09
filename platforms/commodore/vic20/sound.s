#importonce
// sound.s — VIC-I 4-voice sound effects ($900A-$900E)
//
// Preserves the upper auxiliary-color nibble of $900E on every volume write
// and paces envelope ticks once per frame using $9004 raster wraparound.

#import "hal/sound_consts.s"

.const VIC_SND_BASS    = hal_sound_vic_base + 0   // $900a
.const VIC_SND_ALTO    = hal_sound_vic_base + 1   // $900b
.const VIC_SND_SOPRANO = hal_sound_vic_base + 2   // $900c
.const VIC_SND_NOISE   = hal_sound_vic_base + 3   // $900d
.const VIC_SND_VOL     = hal_sound_vic_base + 4   // $900e (bits 0-3 vol, 4-7 aux)
.const VIC_RASTER      = $9004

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

// ============================================================
// Default Resident Dispatch Wrappers (execute via VicRuntime Bank 5)
// ============================================================
hal_sound_init:
hal_sound_stop:
#if VIC20_P3DCR
    jsr vic_call_blk3_aux
#else
    jsr vic_call_runtime
#endif
    .word vic_sound_init_rt
    rts

hal_sound_play:
#if VIC20_P3DCR
    jmp vic_sound_play_rt
#else
    jsr vic_call_runtime
    .word vic_sound_play_rt
    rts
#endif

#if VIC20_P3DCR
.label hal_sound_update = vic_sound_update_rt
#else
hal_sound_update:
    jsr vic_call_runtime
    .word vic_sound_update_rt
    rts
#endif

#if VIC20_P3DCR
.segment VicBlk3Aux
#else
.segment VicRuntime
#endif

// ============================================================
// vic_sound_init_rt — Preserves: X, Y
// ============================================================
vic_sound_init_rt:
    lda VIC_SND_VOL
    and #$f0
    ora #$0f                        // Master volume = max, preserve aux color nibble
    sta VIC_SND_VOL
    lda #0
    sta VIC_SND_BASS
    sta VIC_SND_ALTO
    sta VIC_SND_SOPRANO
    sta VIC_SND_NOISE
    sta zp_snd_timer
    sta zp_snd_phase
    lda #SFX_NONE
    sta zp_snd_effect
    lda VIC_RASTER
    sta vic_snd_last_raster
    rts

#if VIC20_P3DCR
.segment VicLowTramp
#endif
vic_snd_silence_voices:
    lda #0
    sta VIC_SND_BASS
    sta VIC_SND_ALTO
    sta VIC_SND_SOPRANO
    sta VIC_SND_NOISE
    rts

// ============================================================
// vic_sound_play_rt — Start SFX A (0..9), $FF = no-op
// Preserves: X, Y
// ============================================================
vic_sound_play_rt:
    cmp #SFX_NONE
    beq !hsp_rts+
    cmp #10
    bcs !hsp_rts+
    sta zp_snd_effect
    txa
    pha
    jsr vic_snd_silence_voices
    lda VIC_SND_VOL
    and #$f0
    ora #$0f
    sta VIC_SND_VOL
    lda VIC_RASTER
    sta vic_snd_last_raster
    lda #0
    sta zp_snd_phase

    ldx zp_snd_effect
    lda sfx_init_dur,x
    sta zp_snd_timer
    lda sfx_init_bass,x
    sta VIC_SND_BASS
    lda sfx_init_alto,x
    sta VIC_SND_ALTO
    lda sfx_init_sop,x
    sta VIC_SND_SOPRANO
    lda sfx_init_noise,x
    sta VIC_SND_NOISE

    pla
    tax
!hsp_rts:
    rts

// Initial voice values (bit 7 = enable; bits 0-6 = pitch divider)
sfx_init_dur:   .byte  4,  6,  4,  8, 24, 24, 15,  9, 10, 18
sfx_init_bass:  .byte $a0,$b0,  0,  0,$b8,  0,  0,$a8,$ac,$a4
sfx_init_alto:  .byte  0,  0,  0,$d0,  0,$c8,$cc,  0,  0,$b8
sfx_init_sop:   .byte  0,  0,  0,  0,  0,  0,$e0,  0,  0,  0
sfx_init_noise: .byte  0,$c0,$d8,  0,$b0,  0,  0,$b8,  0,  0

// ============================================================
// vic_sound_update_rt — Frame-paced envelope update via $9004 raster wrap
// Preserves: X, Y
// ============================================================
#if VIC20_P3DCR
.segment Default
#endif
vic_sound_update_rt:
    lda zp_snd_effect
    cmp #SFX_NONE
    bne !hsu_active+
    rts
!hsu_active:

    // Advance once per frame when $9004 raster value wraps backward
    lda VIC_RASTER
    cmp vic_snd_last_raster
    sta vic_snd_last_raster
    bcs !hsu_rts+

    lda zp_snd_timer
    beq !hsu_stop+
    dec zp_snd_timer
    beq !hsu_stop+
    inc zp_snd_phase

    // Multi-stage pitch envelopes for signature effects
    lda zp_snd_effect
    cmp #SFX_PICKUP
    beq !env_pickup+
    cmp #SFX_LEVELUP
    beq !env_levelup+
    cmp #SFX_SPELL
    beq !env_spell+
    cmp #SFX_DEATH
    beq !env_death+
    cmp #SFX_HUNGER_FAINT
    beq !env_faint+
    rts

!env_pickup:
    lda zp_snd_phase
    cmp #4
    bne !hsu_rts+
    lda #$e8                        // Crisp rising second tone
    sta VIC_SND_ALTO
    rts

!env_levelup:
    lda zp_snd_phase
    cmp #6
    beq !lvl_s2+
    cmp #12
    beq !lvl_s3+
    cmp #18
    bne !hsu_rts+
    lda #$f0
    sta VIC_SND_SOPRANO
    rts
!lvl_s2:
    lda #$d8
    sta VIC_SND_ALTO
    rts
!lvl_s3:
    lda #$e4
    sta VIC_SND_ALTO
    rts

!env_spell:
    lda zp_snd_timer
    clc
    adc #$d0
    ora #$80
    sta VIC_SND_SOPRANO
    rts

!env_death:
    lda #$c8
    sec
    sbc zp_snd_phase
    ora #$80
    sta VIC_SND_BASS
    rts

!env_faint:
    lda zp_snd_phase
    lsr
    clc
    adc #$a0
    ora #$80
    sta VIC_SND_BASS
    rts

!hsu_stop:
    jsr vic_snd_silence_voices
    lda #SFX_NONE
    sta zp_snd_effect
!hsu_rts:
    rts

#if VIC20_P3DCR
.segment Default
vic_snd_last_raster: .byte 0
#else
vic_snd_last_raster: .byte 0
.segment Default
#endif
