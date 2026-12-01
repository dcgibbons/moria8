#importonce
// repeat_prefix_cold.s — Overlaid numeric repeat prefix parser ('0' / KP0)
//
// Reads a 1..99 repeat count after '0' (TRN-020), echoing "Count: N" on
// MSG_ROW without writing to msg_history. ESC cancels with 0 turns; DEL ($14)
// edits digits; SPACE/RETURN terminates multi-digit counts before '5'/'1-9'.
// Uses zp_input_count ($49) directly as the 0..99 accumulator (zero writable
// scratch inside overlay memory). Platforms with tight parse-overlay headroom
// may set REPEAT_ARM_SEGMENT_CUSTOM (+ REPEAT_ARM_USE_TRAMPOLINE) to host
// rpp_arm_command in a separate segment or overlay (e.g., Plus/4 SpellOverlay).

#if !REPEAT_PARSE_SEGMENT_CUSTOM
.macro RepeatParseSegment() {}
.macro RepeatParseRestoreSegment() {}
#endif

:RepeatParseSegment()

repeat_parse_prefix:
    jsr msg_clear
    lda #0
    sta zp_input_count

!rpp_draw_loop:
    jsr rpp_draw_prompt
    jsr input_prepare_followup_key
    jsr hal_input_get_key
#if HAL_INPUT_HAS_KEYPAD_ZERO
    cmp #KEY_KP0
    bne !rpp_not_kp0+
    lda #$30
!rpp_not_kp0:
#endif
    jsr input_is_modal_escape_key
    beq !rpp_jmp_cancel+
    cmp #$14                // PETSCII DEL (normalized BS/DEL across all 7 ports)
    beq !rpp_del+
    cmp #$30                // '0'
    bcc !rpp_non_digit+
    cmp #$3a                // '9' + 1
    bcs !rpp_non_digit+

    sec
    sbc #$30
    sta zp_temp0
    lda zp_input_count
    cmp #10
    bcc !rpp_mul10+
    lda #99                 // Clamp >= 100 to 99
    bne !rpp_store+
!rpp_mul10:
    asl                     // 2x
    asl                     // 4x
    adc zp_input_count      // 5x (C=0)
    asl                     // 10x (C=0)
    adc zp_temp0            // <= 99
!rpp_store:
    sta zp_input_count
    jmp !rpp_draw_loop-

!rpp_del:
    lda zp_input_count
    beq !rpp_jmp_cancel+
    jsr rpp_div10
    sty zp_input_count
    jmp !rpp_draw_loop-

!rpp_non_digit:
    ldx zp_input_count
    beq !rpp_jmp_cancel+    // Non-digit with zero count cancels cleanly
    cmp #$20                // SPACE terminates digits cleanly
    beq !rpp_read_cmd+
    cmp #$0d                // RETURN terminates digits cleanly
    bne !rpp_have_key+
!rpp_read_cmd:
    jsr input_prepare_followup_key
    jsr hal_input_get_key
    jsr input_is_modal_escape_key
!rpp_jmp_cancel:
    beq !rpp_cancel+
!rpp_have_key:
    jsr petscii_to_command
    cmp #CMD_REPEAT
    beq !rpp_cancel+
    cmp #CMD_NONE
    beq !rpp_cancel+
    cmp #CMD_RUN
    bne !rpp_done+
    // Resolve '. <dir>' consistently on all 7 ports and discard repeat count.
    jsr input_prepare_followup_key
    jsr hal_input_get_key
    jsr petscii_to_command
    cmp #CMD_MOVE_N
    bcc !rpp_cancel+
    cmp #CMD_MOVE_SE + 1
    bcs !rpp_cancel+
    clc
    adc #(CMD_RUN_N - CMD_MOVE_N)
    ldx #1
    stx zp_input_count
    .byte $2c               // Skip !rpp_cancel
!rpp_cancel:
    lda #CMD_NONE
!rpp_done:
    sta zp_input_cmd
    jsr msg_clear
#if REPEAT_ARM_SEGMENT_CUSTOM
#if REPEAT_ARM_USE_TRAMPOLINE
    jmp tramp_rpp_arm_command
#else
    jmp rpp_arm_command
#endif
:RepeatArmSegment()
rpp_arm_command:
#endif
    lda #0
    sta repeat_cmd
    sta repeat_flags
    lda zp_input_cmd
    cmp #CMD_NONE
    beq !rpp_ret_single+
    ldx zp_input_count
    cpx #2
    bcc !rpp_ret_single+
    cmp #CMD_AUTOREST
    bne !rpp_chk_rep+
    stx auto_rest_turns
    beq !rpp_ret_single+
!rpp_chk_rep:
    cmp #CMD_MOVE_SE + 1
    bcc !rpp_arm_quiet+
    cmp #CMD_REST
    beq !rpp_arm_quiet+
    cmp #CMD_SEARCH
    beq !rpp_arm_quiet+
    ldy #repeat_dir_cmds_end - repeat_dir_cmds - 1
!rpp_dir_scan:
    cmp repeat_dir_cmds,y
    beq !rpp_arm_dir+
    dey
    bpl !rpp_dir_scan-
!rpp_ret_single:
    ldx #1
    stx zp_input_count
!rpp_ret:
    lda zp_input_cmd
    rts
!rpp_arm_dir:
    ldy #$80
    cmp #CMD_JAM
    bne !rpp_set_flags+
    ldy #$c0
    bne !rpp_set_flags+
!rpp_arm_quiet:
    ldy #0
!rpp_set_flags:
    sty repeat_flags
    sta repeat_cmd
    ldx #$ff
    stx repeat_dir_idx
    ldx #0
    stx zp_disturb
    stx run_input_armed
    jsr input_run_cancel_reset
    lda repeat_cmd
    rts

repeat_dir_cmds:
    .byte CMD_OPEN, CMD_CLOSE, CMD_BASH, CMD_TUNNEL, CMD_DISARM, CMD_JAM
repeat_dir_cmds_end:
#if REPEAT_ARM_SEGMENT_CUSTOM
:RepeatArmRestoreSegment()
#endif

// rpp_div10 — Divide A (0..99) by 10 -> Y = quotient, A = remainder.
rpp_div10:
    ldy #$ff
    sec
!rpp_d_loop:
    iny
    sbc #10
    bcs !rpp_d_loop-
    adc #10
    rts

rpp_draw_prompt:
    lda #MSG_ROW
    jsr hal_screen_clear_row
    lda #MSG_ROW
    sta zp_cursor_row
    lda #0
    sta zp_cursor_col
    lda #COL_MSG_TEXT
    sta zp_text_color
    lda #<rpp_count_str
    sta zp_ptr0
    lda #>rpp_count_str
    sta zp_ptr0_hi
    jsr hal_screen_put_string
    lda #MSG_PENDING
    sta zp_msg_flags
    lda zp_input_count
    beq !rpp_dp_done+
    jsr rpp_div10
    ora #$30
    pha
    tya
    beq !rpp_dp_ones+
    ora #$30
    jsr hal_screen_put_char
!rpp_dp_ones:
    pla
    jmp hal_screen_put_char
!rpp_dp_done:
    rts

rpp_count_str:
    .text "Count: " ; .byte 0

:RepeatParseRestoreSegment()
