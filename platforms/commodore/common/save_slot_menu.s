// save_slot_menu.s — transient save-slot selector UI
//
// Module ownership:
//   owner: ModalMiscOverlay on C64/Plus4/C128 (or StorageOverlay when moved),
//     HelpOverlay on Atari 8-bit, StorageOverlay on Apple II / CX16 / BBC Master.
//   lifetime: transient modal overlay during slot selection.
//   callers: `save_select_slot_prompt` trampoline (from `game_loop.s`, title
//     load, and `save.s:save_game`), which restores caller overlay on exit.
//   cross-module contract: reads resident `save_magic`, calls resident
//     `save_version_supported` and `save_restore_channels`, and updates active
//     slot filename buffers (+ resident `save_active_*_name_len` bytes when
//     SAVE_IN_STORAGE_OVERLAY is enabled, or save.s immediate operands when not).
//   .assert: protected by importing overlay's segment end .assert.

save_slot_scan_idx: .byte 0
save_slot_default_idx: .byte 0
save_slot_name_idx: .byte 0
#if HAL_STORAGE_SAVE_PROBE_ASKS_DRIVE
save_slot_probe_tries: .byte 0
save_slot_probe_lost:  .byte 0
#endif
save_slot_name_buf: .fill SAVE_SLOT_NAME_LEN, 0

.const SAVE_SLOT_READ_DIGIT_OFF = hal_storage_save_read_name_len - 4
.const SAVE_SLOT_WRITE_DIGIT_OFF = hal_storage_save_write_name_len - 4
.const SAVE_SLOT_READ_SUFFIX_OFF = SAVE_SLOT_READ_DIGIT_OFF + 1
.const SAVE_SLOT_WRITE_SUFFIX_OFF = SAVE_SLOT_WRITE_DIGIT_OFF + 1

.assert "Save read slot digit replaces suffix comma", SAVE_SLOT_READ_DIGIT_OFF, 10
.assert "Save write slot digit replaces suffix comma", SAVE_SLOT_WRITE_DIGIT_OFF, 11
.assert "Save probe filename tracks write filename without overwrite marker", hal_storage_save_probe_name_len, hal_storage_save_write_name_len - 1

#if HAL_STORAGE_SAVE_SLOT_PROMPT_DIRECT
save_select_slot_prompt:
#else
save_select_slot_prompt_impl:
#endif
#if HAL_PLATFORM_SAVE_SLOT_NATIVE_COLS
    jsr hal_screen_clear_native
#else
    jsr hal_screen_clear
#endif
    lda #COL_WHITE
    sta zp_text_color
    lda #SAVE_SLOT_TITLE_ROW
    sta zp_cursor_row
    lda #SAVE_SLOT_TITLE_COL
    sta zp_cursor_col
    lda #<save_slots_title_str
    ldy #>save_slots_title_str
    jsr save_slot_put_str

    lda save_slot_index
    sta save_slot_default_idx
    lda #0
    sta save_slot_scan_idx
!slot_loop:
    lda save_slot_scan_idx
    clc
    adc #SAVE_SLOT_FIRST_ROW
    sta zp_cursor_row
    lda #SAVE_SLOT_LINE_COL
    sta zp_cursor_col
    lda save_slot_scan_idx
    clc
    adc #$31
    jsr hal_screen_put_char
    lda #$29
    jsr hal_screen_put_char
    lda #$20
    jsr hal_screen_put_char
    lda save_slot_scan_idx
    cmp save_slot_default_idx
    bne !not_loaded+
    lda #$2a
    bne !put_marker+
!not_loaded:
    lda #$20
!put_marker:
    jsr hal_screen_put_char
    lda save_slot_scan_idx
    sta save_slot_index
    jsr save_slot_apply_name
    jsr save_slot_read_name
    bcc !empty+
    lda save_slot_name_buf
    beq !empty+
    jsr save_slot_put_name
    jmp !next+
!empty:
    lda #<save_slot_empty_str
    ldy #>save_slot_empty_str
    jsr save_slot_put_str
!next:
    inc save_slot_scan_idx
    lda save_slot_scan_idx
    cmp #SAVE_SLOT_COUNT
    bcc !slot_loop-

    lda #SAVE_SLOT_SELECT_ROW
    sta zp_cursor_row
    lda #SAVE_SLOT_PROMPT_COL
    sta zp_cursor_col
    lda #<save_slot_prompt_str
    ldy #>save_slot_prompt_str
    jsr save_slot_put_str
!key_loop:
    jsr hal_input_get_key
    cmp #$31
    bcc !key_loop-
    cmp #$35
    bcs !key_loop-
    sec
    sbc #$31
    sta save_slot_index
    jsr save_slot_apply_name
#if HAL_PLATFORM_SAVE_SLOT_NATIVE_COLS
    jsr hal_screen_clear_native
#else
    jsr hal_screen_clear
#endif
    sec
    rts

save_slot_apply_name:
    lda save_slot_index
    beq !slot_one+
    clc
    adc #$31                // index 1 => "2"
    sta hal_storage_save_read_name + SAVE_SLOT_READ_DIGIT_OFF
    sta hal_storage_save_write_name + SAVE_SLOT_WRITE_DIGIT_OFF
    lda #$2c                // ","
    sta hal_storage_save_read_name + SAVE_SLOT_READ_SUFFIX_OFF
    sta hal_storage_save_read_name + SAVE_SLOT_READ_SUFFIX_OFF + 2
    sta hal_storage_save_write_name + SAVE_SLOT_WRITE_SUFFIX_OFF
    sta hal_storage_save_write_name + SAVE_SLOT_WRITE_SUFFIX_OFF + 2
    lda #$53                // "S"
    sta hal_storage_save_read_name + SAVE_SLOT_READ_SUFFIX_OFF + 1
    sta hal_storage_save_write_name + SAVE_SLOT_WRITE_SUFFIX_OFF + 1
    lda #$52                // "R"
    sta hal_storage_save_read_name + SAVE_SLOT_READ_SUFFIX_OFF + 3
    lda #$57                // "W"
    sta hal_storage_save_write_name + SAVE_SLOT_WRITE_SUFFIX_OFF + 3
    lda #hal_storage_save_read_name_len + 1
#if SAVE_IN_STORAGE_OVERLAY
    sta save_active_read_name_len
#else
    sta load_open_read_len + 1
    sta save_file_exists_read_len + 1
#endif
    sta save_slot_read_name_len + 1
    lda #hal_storage_save_write_name_len + 1
#if SAVE_IN_STORAGE_OVERLAY
    sta save_active_write_name_len
#elif HAL_STORAGE_SAVE_CONFIRM_OVERWRITE_PROBE
    sta save_confirm_write_len + 1
#else
    sta save_open_write_len + 1
#endif
    lda #hal_storage_save_probe_name_len + 1
#if SAVE_IN_STORAGE_OVERLAY
    sta save_active_probe_name_len
#elif HAL_STORAGE_SAVE_CONFIRM_OVERWRITE_PROBE
    sta save_confirm_probe_len + 1
#endif
    rts
!slot_one:
    lda #$2c                // ","
    sta hal_storage_save_read_name + SAVE_SLOT_READ_DIGIT_OFF
    sta hal_storage_save_read_name + SAVE_SLOT_READ_DIGIT_OFF + 2
    sta hal_storage_save_write_name + SAVE_SLOT_WRITE_DIGIT_OFF
    sta hal_storage_save_write_name + SAVE_SLOT_WRITE_DIGIT_OFF + 2
    lda #$53                // "S"
    sta hal_storage_save_read_name + SAVE_SLOT_READ_DIGIT_OFF + 1
    sta hal_storage_save_write_name + SAVE_SLOT_WRITE_DIGIT_OFF + 1
    lda #$52                // "R"
    sta hal_storage_save_read_name + SAVE_SLOT_READ_DIGIT_OFF + 3
    lda #$57                // "W"
    sta hal_storage_save_write_name + SAVE_SLOT_WRITE_DIGIT_OFF + 3
    lda #hal_storage_save_read_name_len
#if SAVE_IN_STORAGE_OVERLAY
    sta save_active_read_name_len
#else
    sta load_open_read_len + 1
    sta save_file_exists_read_len + 1
#endif
    sta save_slot_read_name_len + 1
    lda #hal_storage_save_write_name_len
#if SAVE_IN_STORAGE_OVERLAY
    sta save_active_write_name_len
#elif HAL_STORAGE_SAVE_CONFIRM_OVERWRITE_PROBE
    sta save_confirm_write_len + 1
#else
    sta save_open_write_len + 1
#endif
    lda #hal_storage_save_probe_name_len
#if SAVE_IN_STORAGE_OVERLAY
    sta save_active_probe_name_len
#elif HAL_STORAGE_SAVE_CONFIRM_OVERWRITE_PROBE
    sta save_confirm_probe_len + 1
#endif
    rts

save_slot_read_name:
#if HAL_STORAGE_SAVE_PROBE_ASKS_DRIVE
    // A CHKIN on a file the drive refused can wait forever in the KERNAL's
    // talker turnaround (an empty slot; docs/BACKLOG.md). With the command
    // channel opened first, its status after the file's OPEN says whether
    // the file is there before any CHKIN reaches it.
    lda #3
    sta save_slot_probe_tries
!probe_try:
    lda #0
    tax
    tay
    jsr SAVE_SETNAM
    lda #hal_storage_cmd_channel
    ldx save_device
    ldy #hal_storage_cmd_channel
    jsr SAVE_SETLFS
    jsr SAVE_OPEN
#endif
save_slot_read_name_len:            // save_slot_apply_name patches the length
    lda #hal_storage_save_read_name_len
    ldx #<hal_storage_save_read_name
    ldy #>hal_storage_save_read_name
    jsr SAVE_SETNAM
    lda #hal_storage_check_file_num
    ldx save_device
    ldy #hal_storage_check_sec_read
    jsr SAVE_SETLFS
    jsr SAVE_OPEN
#if HAL_STORAGE_SAVE_PROBE_ASKS_DRIVE
    bcs !empty+
    ldx #hal_storage_cmd_channel
    jsr SAVE_CHKIN
    bcs !empty+                 // no status to read: never CHKIN the file
    jsr SAVE_CHRIN              // the status's first digit: 0 or 1 = opened
    pha
    jsr SAVE_READST
    tax
    and #$02                    // read timeout
    sta save_slot_probe_lost
    txa
    bne !drained+               // on nonzero ST, do not read further from ch 15
!drain:
    jsr SAVE_CHRIN
    cmp #$0d
    beq !drained+
    jsr SAVE_READST
    beq !drain-
!drained:
    jsr save_restore_channels
    pla
    eor #$30
    cmp #10
    bcc !digit+
    // No digit: a read that timed out lost it (as the status readers see
    // under JiffyDOS); close both and ask again.
    lda save_slot_probe_lost
    beq !empty+
    lda #hal_storage_check_file_num
    jsr SAVE_CLOSE
    lda #hal_storage_cmd_channel
    jsr SAVE_CLOSE
    dec save_slot_probe_tries
    bne !probe_try-
    beq !empty+
!digit:
    cmp #2                      // '2' and up: an error, 62 FILE NOT FOUND
    bcc !opened+
!empty:
    clc
    bcc !cleanup+
!opened:
#else
    bcc !open_ok+
!empty:
    clc
    bcc !cleanup+
!open_ok:
#endif
    ldx #hal_storage_check_file_num
    jsr SAVE_CHKIN
    bcs !empty-
    ldx #0
!magic_loop:
    stx save_slot_name_idx
    jsr SAVE_CHRIN
    ldx save_slot_name_idx
    sta save_magic_buf,x
    inx
    cpx #SAVE_MAGIC_SIZE
    bcc !magic_loop-
    jsr save_check_header
    bne !empty-
    jsr SAVE_READST
#if HAL_STORAGE_MASK_CHRIN_WRITE_TIMEOUT_STATUS
    and #$fe
#endif
    bne !empty-
    lda #0
    sta save_slot_name_idx
!name_loop:
    jsr SAVE_CHRIN
    ldx save_slot_name_idx
    sta save_slot_name_buf,x
    inc save_slot_name_idx
    lda save_slot_name_idx
    cmp #SAVE_SLOT_NAME_LEN
    bcc !name_loop-
    jsr SAVE_READST
#if HAL_STORAGE_MASK_CHRIN_WRITE_TIMEOUT_STATUS
    and #$fe
#endif
    bne !empty-
    sec
!cleanup:
    php
    lda #hal_storage_check_file_num
    jsr SAVE_CLOSE
#if HAL_STORAGE_SAVE_PROBE_ASKS_DRIVE
    lda #hal_storage_cmd_channel
    jsr SAVE_CLOSE
#endif
    jsr save_restore_channels
    jsr hal_storage_read_command_status
#if HAL_STORAGE_RESTORE_VIC_BANK_AFTER_SAVE_PROBE
    lda hal_memory_vic_bank_select
    ora #hal_memory_vic_bank0_mask
    sta hal_memory_vic_bank_select
#endif
    plp
    rts

save_slot_put_name:
    ldx #0
!name_loop:
    lda save_slot_name_buf,x
    beq !done+
    jsr hal_screen_put_char
    inx
    cpx #SAVE_SLOT_NAME_LEN
    bcc !name_loop-
!done:
    rts

save_slot_put_str:
    sta zp_ptr0
    sty zp_ptr0_hi
    lda #0
    sta save_slot_name_idx
!str_loop:
    ldy save_slot_name_idx
    lda (zp_ptr0),y
    beq !done+
    jsr hal_screen_put_char
    inc save_slot_name_idx
    bne !str_loop-
!done:
    rts

#if HAL_STORAGE_SAVE_SLOT_ASCII_CHARS
save_slots_title_str:
    .text "Save Slots:"
    .byte 0
save_slot_empty_str:
    .text "Empty"
    .byte 0
save_slot_prompt_str:
    .text "Select Slot 1-4"
    .byte 0
#else
save_slots_title_str:
    .byte $53,$01,$16,$05,$20,$53,$0c,$0f,$14,$13,$3a,0
save_slot_empty_str:
    .byte $45,$0d,$10,$14,$19,0
save_slot_prompt_str:
    .byte $53,$05,$0c,$05,$03,$14,$20,$53,$0c,$0f,$14,$20,$31,$2d,$34,0
#endif
