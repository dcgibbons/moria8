#importonce
// disk_setup_vic20.s — VIC-20 Dual Storage Setup UI (UltiMem Flash vs IEC 8-11 .d64)
//
// Imported inside StorageOverlay ($A000-$BFFF SRAM).
// Exports: disk_setup_run, disk_setup_prepare_selected, disk_marker_init.

.encoding "screencode_mixed"

dsv_prev_backend: .byte 0
dsv_prev_dev:     .byte 8
dsv_digit_cnt:    .byte 0
dsv_digits:       .byte 0, 0
dsv_dev_val:      .byte 8

dsv_title_str:        .text "STORAGE SETUP" ; .byte 0
dsv_current_str:      .text "CURRENT: " ; .byte 0
#if !VIC20_P3DCR
dsv_flash_cur_str:    .text "ULTIMEM FLASH" ; .byte 0
dsv_flash_ro_tag_str: .text "(READ-ONLY)" ; .byte 0
#endif
dsv_iec_cur_str:      .text "IEC DRIVE #" ; .byte 0
.const DSV_TITLE_COL       = 5
.const DSV_LEFT_COL        = 1
.const DSV_NO_DRIVE_COL    = 1
.const DSV_NOT_READY_COL   = 4
.const DSV_PROMPT_COL      = 2
.const DSV_PRESS_KEY_COL   = 5
.const DSV_STATUS_COL      = 7
.const DSV_READST_COL      = 9
#if VIC20_P3DCR
dsv_opt1_str:         .text "1) IEC / SD2IEC DRIVE" ; .byte 0
dsv_opt1_sub_str:     .text "(DEVICES 8-11)" ; .byte 0
#else
dsv_opt1_str:         .text "1) ULTIMEM FLASH" ; .byte 0
dsv_opt1_sub_str:     .text "(CARTRIDGE)" ; .byte 0
dsv_opt2_str:         .text "2) IEC FLOPPY DRIVE" ; .byte 0
dsv_opt2_sub_str:     .text "(8-11)" ; .byte 0
#endif
dsv_optq_str:         .text "Q) BACK" ; .byte 0
dsv_prompt_dev_str:   .text "IEC DRIVE (8-11): " ; .byte 0
dsv_no_drive_str:     .text "NO DRIVE ON DEVICE #" ; .byte 0
dsv_not_ready_str:    .text "DRIVE NOT READY" ; .byte 0
#if !VIC20_P3DCR
dsv_uninit_line1_str: .text "SAVE DISK NOT" ; .byte 0
dsv_uninit_line2_str: .text "INITIALIZED" ; .byte 0
dsv_init_prompt_str:  .text "INIT SAVE DISK? (Y/N)" ; .byte 0
dsv_init_fail_str:    .text "DISK INIT FAILED" ; .byte 0
dsv_disk_err_str:     .text "SAVE DISK ERROR" ; .byte 0
dsv_flash_ro_line1:   .text "FLASH READ-ONLY /" ; .byte 0
dsv_flash_ro_line2:   .text "UNSUPPORTED" ; .byte 0
#endif
dsv_status_hdr_str:   .text "STATUS: " ; .byte 0
dsv_readst_hdr_str:   .text "ST $" ; .byte 0

.macro DsvPrint(row, col, label) {
    lda #row
    sta zp_cursor_row
    lda #col
    sta zp_cursor_col
    lda #<label
    sta zp_ptr0
    lda #>label
    sta zp_ptr0_hi
    jsr hal_screen_put_string
}

// ============================================================
// disk_setup_run — Interactive storage backend & IEC drive configurator
// Output: C = 0 ready/selected, C = 1 cancelled by user
// ============================================================
disk_setup_run:
!dsv_menu:
    jsr vic_screen_clear_native
    lda #COL_WHITE
    sta zp_text_color
    :DsvPrint(1, DSV_TITLE_COL, dsv_title_str)

    :DsvPrint(3, DSV_LEFT_COL, dsv_current_str)
#if !VIC20_P3DCR
    lda vic_save_backend
    bne !dsv_cur_iec+
    lda #<dsv_flash_cur_str
    ldy #>dsv_flash_cur_str
    jsr dsv_put_str_ay
    lda vic_flash_ready
    bne !dsv_cur_ok+
    :DsvPrint(4, 10, dsv_flash_ro_tag_str)
!dsv_cur_ok:
    jmp !dsv_menu_opts+
#endif
!dsv_cur_iec:
    lda #<dsv_iec_cur_str
    ldy #>dsv_iec_cur_str
    jsr dsv_put_str_ay
    lda save_device
    jsr screen_put_decimal

!dsv_menu_opts:
#if VIC20_P3DCR
    :DsvPrint(6, DSV_LEFT_COL, dsv_opt1_str)
    :DsvPrint(7, DSV_LEFT_COL + 3, dsv_opt1_sub_str)
    :DsvPrint(9, DSV_LEFT_COL, dsv_optq_str)
#else
    :DsvPrint(6, DSV_LEFT_COL, dsv_opt1_str)
    :DsvPrint(7, DSV_LEFT_COL + 3, dsv_opt1_sub_str)
    :DsvPrint(8, DSV_LEFT_COL, dsv_opt2_str)
    :DsvPrint(9, DSV_LEFT_COL + 3, dsv_opt2_sub_str)
    :DsvPrint(11, DSV_LEFT_COL, dsv_optq_str)
#endif

!dsv_wait_key:
    jsr hal_input_get_key
#if VIC20_P3DCR
    cmp #$31
    beq !dsv_opt2+
    cmp #$32
    beq !dsv_opt2+
    jmp !dsv_not2+
#else
    cmp #$31                        // '1' -> UltiMem Flash
    bne !dsv_not1+
    lda vic_flash_ready
    bne !dsv_flash_ok+
    jsr vic_screen_clear_native
    lda #COL_LRED
    sta zp_text_color
    :DsvPrint(6, 3, dsv_flash_ro_line1)
    :DsvPrint(7, 6, dsv_flash_ro_line2)
    lda #COL_WHITE
    sta zp_text_color
    :DsvPrint(10, DSV_PRESS_KEY_COL, press_key_str)
    jsr input_get_modal_dismiss_key
    jmp !dsv_menu-
!dsv_flash_ok:
    lda #0
    sta vic_save_backend
    sta disk_status
    jsr vic_set_flash_dos_ok
    lda #hal_storage_disk_setup_done_value
    sta disk_setup_done
    clc
    rts
!dsv_not1:
    cmp #$32                        // '2' -> IEC Floppy (8..11)
    beq !dsv_opt2+
    jmp !dsv_not2+
#endif
!dsv_opt2:
    jsr dsv_prompt_iec_device
    bcc !dsv_do_probe+
    jmp !dsv_menu-
!dsv_do_probe:
    ldx dsv_dev_val
    jsr vic_iec_probe_media
    bcc !dsv_dev_ok+
    jsr vic_screen_clear_native
    lda #COL_LRED
    sta zp_text_color
    :DsvPrint(6, DSV_NO_DRIVE_COL, dsv_no_drive_str)
    lda dsv_dev_val
    jsr screen_put_decimal
    lda #COL_WHITE
    sta zp_text_color
    :DsvPrint(9, DSV_PRESS_KEY_COL, press_key_str)
    jsr input_get_modal_dismiss_key
    jmp !dsv_menu-

!dsv_dev_ok:
    lda vic_save_backend
    sta dsv_prev_backend
    lda save_device
    sta dsv_prev_dev
    lda #1
    sta vic_save_backend
    lda dsv_dev_val
    sta save_device
    sta disk_prompt_device
    jsr disk_setup_prepare_selected
    bcs !dsv_restore_prev+
    clc
    rts
!dsv_restore_prev:
    lda dsv_prev_backend
    sta vic_save_backend
    lda dsv_prev_dev
    sta save_device
    sta disk_prompt_device
    jmp !dsv_menu-

!dsv_not2:
    cmp #$51                        // 'Q'
    beq !dsv_cancel+
    cmp #$1b                        // ESC
    beq !dsv_cancel+
    jmp !dsv_wait_key-
!dsv_cancel:
    sec
    rts

dsv_put_str_ay:
    sta zp_ptr0
    sty zp_ptr0_hi
    jmp hal_screen_put_string

// ============================================================
// dsv_prompt_iec_device — Read IEC device number 8..11 into dsv_dev_val
// Output: C = 0 with dsv_dev_val in [8..11], C = 1 if cancelled
// ============================================================
dsv_prompt_iec_device:
    lda #0
    sta dsv_digit_cnt
    lda #13
    jsr screen_clear_row
    :DsvPrint(13, DSV_PROMPT_COL, dsv_prompt_dev_str)
!dpid_key:
    jsr hal_input_get_key
    cmp #$51                        // 'Q'
    beq !dpid_cancel+
    cmp #$1b                        // ESC
    beq !dpid_cancel+
    cmp #$0d                        // Return
    beq !dpid_enter+
    cmp #$14                        // DEL/BS
    beq !dpid_del+
    cmp #$08
    beq !dpid_del+
    cmp #$30
    bcc !dpid_key-
    cmp #$3a
    bcs !dpid_key-
    ldx dsv_digit_cnt
    cpx #2
    bcs !dpid_key-
    sta dsv_digits,x
    inc dsv_digit_cnt
    jsr hal_screen_put_char
    jmp !dpid_key-

!dpid_del:
    lda dsv_digit_cnt
    beq !dpid_key-
    dec dsv_digit_cnt
    dec zp_cursor_col
    lda #$20
    ldx zp_cursor_col
    ldy zp_cursor_row
    jsr hal_screen_put_char_at
    jmp !dpid_key-

!dpid_enter:
    lda dsv_digit_cnt
    beq !dpid_key-
    cmp #1
    bne !dpid_two+
    lda dsv_digits
    sec
    sbc #$30
    jmp !dpid_chk+
!dpid_two:
    lda dsv_digits
    sec
    sbc #$30
    cmp #1
    bne !dpid_bad+
    lda dsv_digits + 1
    sec
    sbc #$30
    clc
    adc #10
!dpid_chk:
    cmp #8
    bcc !dpid_bad+
    cmp #12
    bcc !dpid_ok+
!dpid_bad:
    jmp dsv_prompt_iec_device
!dpid_ok:
    sta dsv_dev_val
    clc
    rts
!dpid_cancel:
    sec
    rts

// ============================================================
// disk_setup_prepare_selected — Validate/init active save backend & media
// Output: C = 0 ready, C = 1 failed or cancelled
// ============================================================
disk_setup_prepare_selected:
#if !VIC20_P3DCR
    lda vic_save_backend
    bne !dsps_iec+
    lda vic_flash_ready
    beq !dsps_flash_ro+
    lda #hal_storage_disk_setup_done_value
    sta disk_setup_done
    lda #0
    sta disk_status
    clc
    rts
!dsps_flash_ro:
    lda #0
    sta disk_setup_done
    sec
    rts
#endif

!dsps_iec:
    jsr vic_iec_init_selected_drive
    bcc !dsps_chk_marker+
    jsr vic_screen_clear_native
    lda #COL_LRED
    sta zp_text_color
    :DsvPrint(6, DSV_NOT_READY_COL, dsv_not_ready_str)
    jsr dsv_show_safe_dos_detail
    lda #COL_WHITE
    sta zp_text_color
    :DsvPrint(11, DSV_PRESS_KEY_COL, press_key_str)
    jsr input_get_modal_dismiss_key
    sec
    rts

!dsps_chk_marker:
#if VIC20_P3DCR
    lda #hal_storage_disk_setup_done_value
    sta disk_setup_done
    clc
    rts
#else
    jsr vic_iec_marker_present
    bcs !dsps_missing+
    lda #hal_storage_disk_setup_done_value
    sta disk_setup_done
    clc
    rts

!dsps_missing:
    lda disk_status
    cmp #1                          // DOS 62 FILE NOT FOUND -> offer init
    beq !dsps_ask_init+
    jsr vic_screen_clear_native
    lda #COL_LRED
    sta zp_text_color
    :DsvPrint(6, DSV_NOT_READY_COL, dsv_disk_err_str)
    jsr dsv_show_safe_dos_detail
    lda #COL_WHITE
    sta zp_text_color
    :DsvPrint(11, DSV_PRESS_KEY_COL, press_key_str)
    jsr input_get_modal_dismiss_key
    sec
    rts

!dsps_ask_init:
    jsr vic_screen_clear_native
    lda #COL_WHITE
    sta zp_text_color
    :DsvPrint(5, 5, dsv_uninit_line1_str)
    :DsvPrint(6, 6, dsv_uninit_line2_str)
    :DsvPrint(8, 1, dsv_init_prompt_str)
!dsps_yn:
    jsr input_get_modal_dismiss_key
    cmp #$4e                        // 'N'
    bne !dsps_not_n+
    sec
    rts
!dsps_not_n:
    cmp #$59                        // 'Y'
    bne !dsps_yn-
    jsr disk_marker_init
    bcs !dsps_init_fail+
    lda #hal_storage_disk_setup_done_value
    sta disk_setup_done
    clc
    rts

!dsps_init_fail:
    jsr vic_screen_clear_native
    lda #COL_LRED
    sta zp_text_color
    :DsvPrint(6, 4, dsv_init_fail_str)
    jsr dsv_show_safe_dos_detail
    lda #COL_WHITE
    sta zp_text_color
    :DsvPrint(11, DSV_PRESS_KEY_COL, press_key_str)
    jsr input_get_modal_dismiss_key
    sec
    rts
#endif

// ============================================================
// disk_marker_init — Write and verify M8SAVE marker on save_device
// Output: C = 0 on success, C = 1 on error
// ============================================================
disk_marker_init:
#if VIC20_P3DCR
    clc
    rts
#else
    jsr vic_iec_marker_write_resident
    bcs !dmi_fail+
    lda disk_status
    bne !dmi_fail+
    jsr vic_iec_marker_present
    bcs !dmi_fail+
    clc
    rts
!dmi_fail:
    sec
    rts
#endif

// Print ASCII DOS digits only if both bytes are valid '0'..'9' (never print $FF sentinels).
dsv_show_safe_dos_detail:
    lda #COL_LGREY
    sta zp_text_color
    lda disk_error_dos0
    cmp #$30
    bcc !dssd_try_st+
    cmp #$3a
    bcs !dssd_try_st+
    lda disk_error_dos1
    cmp #$30
    bcc !dssd_try_st+
    cmp #$3a
    bcs !dssd_try_st+
    :DsvPrint(8, DSV_STATUS_COL, dsv_status_hdr_str)
    lda disk_error_dos0
    jsr hal_screen_put_char
    lda disk_error_dos1
    jmp hal_screen_put_char
!dssd_try_st:
    lda disk_error_readst
    beq !dssd_done+
    :DsvPrint(8, DSV_READST_COL, dsv_readst_hdr_str)
    lda disk_error_readst
    jsr screen_put_hex
!dssd_done:
    rts
