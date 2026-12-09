#importonce
// input.s — VIC-20 keyboard input and command parsing

#import "../../../core/6502/input_contract.s"
#import "../../../core/6502/input_tables.s"
#import "../../../core/6502/input_run_cancel.s"

.const KERNAL_SCNKEY = $ff9f
.const KERNAL_GETIN  = $ffe4
.const VIC_KERNAL_LSTX  = $c5       // Current key matrix coord ($40 = none)
.const VIC_KERNAL_SHFLAG = $028d    // Modifier flags (bit0=SHIFT, bit1=C=, bit2=CTRL)
.const VIC_INPUT_RASTER  = $9004    // VIC-I raster register for frame-paced scanning

.const hal_input_kbdbuf_count = $c6
.const hal_input_modal_dismiss_uses_fast_key = false
.const hal_input_followup_uses_fast_key = false
.const hal_input_selectable_overlay_prepare_followup = false
.const hal_input_modal_escape_primary = $03
.const hal_input_modal_escape_secondary = $1b
.const hal_input_flush_run_cancel_buffer = true
#define HAL_INPUT_FLUSH_RUN_CANCEL_BUFFER
.const hal_input_help_footer_uses_esc_stop = false
.const hal_input_inventory_letter_normalize_shifted = false
.const hal_input_selectable_overlay_filter_help_key = false

input_run_key_held:
#if VIC20_P3DCR
    jmp vic_any_nonmodifier_key_held_rt
#else
    jsr vic_call_runtime
    .word vic_any_nonmodifier_key_held_rt
    rts
#endif

input_run_cancel_check:
#if VIC20_P3DCR
    jmp vic_input_run_cancel_check_rt
#else
    jsr vic_call_runtime
    .word vic_input_run_cancel_check_rt
    rts
#endif

.label hal_input_get_key = input_get_key
.label hal_input_get_text_char = input_get_key_raw
.label hal_input_get_command = input_get_command
.label hal_input_wait_release = input_wait_release
.label hal_input_any_key_held = input_run_key_held
.label hal_input_run_cancel_check = input_run_cancel_check
.label hal_input_followup_prepare = input_noop
.label hal_input_modal_prepare = input_modal_prepare
.label hal_input_modal_finish = input_noop
#if VIC20_P3DCR
.label hal_input_poll_tick = vic_kbd_frame_scan
#endif

input_modal_prepare:
    lda #0
    sta zp_kbdbuf_count
    jmp input_wait_release

input_noop:
    rts

input_get_key:
#if VIC20_P3DCR
    jmp vic_input_get_key_rt
#else
    jsr vic_call_runtime
    .word vic_input_get_key_rt
    rts
#endif

input_get_key_raw:
#if VIC20_P3DCR
    jmp vic_input_get_key_raw_rt
#else
    jsr vic_call_runtime
    .word vic_input_get_key_raw_rt
    rts
#endif

input_wait_release:
#if VIC20_P3DCR
    jmp vic_input_wait_release_rt
#else
    jsr vic_call_runtime
    .word vic_input_wait_release_rt
    rts
#endif

input_get_command:
    jsr vic_call_runtime
    .word vic_input_get_command_rt
    rts

petscii_to_command:
    jsr vic_call_runtime
    .word vic_petscii_to_command_rt
    rts

// ============================================================
// Keyboard polling in Default (P3DCR) / VicRuntime (UltiMem); command map in VicRuntime
// ============================================================
#if !VIC20_P3DCR
.segment VicRuntime
#endif

vic_input_run_cancel_check_rt:
    jsr vic_any_nonmodifier_key_held_rt
    jmp input_run_process_sample

// input_get_key / input_get_key_raw — Poll KERNAL for any PETSCII key.
// Fires immediately on key-down (matching C64) with frame-paced SCNKEY
// ($9004 raster wrap = 60 Hz NTSC / 50 Hz PAL). $028A=$40 prevents held-key
// repeat; explicit release barriers (modals, -more-, run prefix) call
// hal_input_wait_release directly.
.label vic_input_get_key_rt = vic_input_get_key_raw_rt
vic_input_get_key_raw_rt:
    php
    sei
!poll:
    inc zp_entropy
#if VIC20_P3DCR
    jsr hal_sound_update
#else
    jsr vic_sound_update_rt
#endif
    lda zp_kbdbuf_count
    bne !igk_read+
    jsr vic_kbd_frame_scan
    lda zp_kbdbuf_count
    beq !poll-
!igk_read:
    jsr KERNAL_GETIN
    sei
    tax
    beq !poll-
    plp
    txa
    rts

// vic_kbd_frame_scan — Run KERNAL SCNKEY at most once per video frame ($9004 wrap).
// Clobbers: A, X, Y (when scan fires)
vic_kbd_frame_scan:
    lda VIC_INPUT_RASTER
    cmp vic_kbd_last_raster
    sta vic_kbd_last_raster
    bcs !vkfs_done+
    jmp KERNAL_SCNKEY
!vkfs_done:
    rts

vic_kbd_last_raster: .byte 0

vic_input_wait_release_rt:
    php
    sei
!drain:
    inc zp_entropy
    lda #0
    sta zp_kbdbuf_count
    jsr KERNAL_GETIN
    sei
    tax
    bne !drain-
!wait_up:
#if VIC20_P3DCR
    jsr hal_sound_update
#else
    jsr vic_sound_update_rt
#endif
    jsr vic_any_key_held_rt
    bne !wait_up-
    jsr vic_input_settle_rt
    jsr vic_any_key_held_rt
    bne !wait_up-
    lda #0
    sta zp_kbdbuf_count
    plp
    rts

// Returns A=1 if any key or C=/CTRL modifier is held (ignoring SHIFT LOCK bit 0)
vic_any_key_held_rt:
    jsr vic_any_nonmodifier_key_held_rt
    bne !vakh_yes+
    lda VIC_KERNAL_SHFLAG
    and #$06
    beq !vakh_no+
!vakh_yes:
    lda #1
    rts
!vakh_no:
    lda #0
    rts

// Returns A=1 if any non-modifier key is currently held in KERNAL matrix scan
vic_any_nonmodifier_key_held_rt:
#if VIC20_P3DCR
    jsr hal_sound_update
#else
    jsr vic_sound_update_rt
#endif
    jsr KERNAL_SCNKEY
    lda VIC_KERNAL_LSTX
    cmp #$40
    beq !vankh_none+
    lda #1
    rts
!vankh_none:
    lda #0
    rts

vic_input_settle_rt:
    ldx #$08
!outer:
#if VIC20_P3DCR
    jsr hal_sound_update
#else
    jsr vic_sound_update_rt
#endif
    ldy #0
!inner:
    dey
    bne !inner-
    dex
    bne !outer-
    rts

#if VIC20_P3DCR
.segment VicRuntime
#endif
// input_get_command — Wait for a keypress, return CMD_* in A and zp_input_cmd
vic_input_get_command_rt:
    lda #1
    sta zp_input_count
!get_key:
    jsr input_get_key               // Monitor breakpoint entrypoint (hal_input_get_key)
    jsr vic_petscii_to_command_rt
    cmp #CMD_RUN
    beq !run_prefix+
    cmp #CMD_NONE
    beq !get_key-
    sta zp_input_cmd
    rts

!run_prefix:
    jsr vic_input_wait_release_rt
    jsr input_get_key               // Monitor breakpoint entrypoint (hal_input_get_key)
    jsr vic_petscii_to_command_rt
    cmp #CMD_MOVE_N
    bcc !get_key-
    cmp #CMD_MOVE_SE + 1
    bcs !get_key-
    clc
    adc #(CMD_RUN_N - CMD_MOVE_N)
    sta zp_input_cmd
    rts

// vic_petscii_to_command_rt — Translate PETSCII in A -> CMD_* (preserves X, Y)
vic_petscii_to_command_rt:
    stx ptc_save_x
    ldx #0
!loop:
    cmp key_map_petscii,x
    beq !found+
    inx
    cpx #key_map_count
    bcc !loop-
    lda #CMD_NONE
    ldx ptc_save_x
    rts
!found:
    lda key_map_cmd,x
    ldx ptc_save_x
    rts

ptc_save_x: .byte 0

key_map_petscii:
    :EmitBasePetsciiKeyMap()

key_map_cmd:
    :EmitBaseCommandKeyMap()

key_map_end:
.label key_map_count = key_map_cmd - key_map_petscii
.assert "Key map tables same size", key_map_count, key_map_end - key_map_cmd

.segment Default
