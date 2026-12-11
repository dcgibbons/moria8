#importonce
// storage_iec.s — Commodore VIC-20 KERNAL IEC serial backend (Devices 8-11 .d64)
//
// Enforces all three Commodore I/O invariants (docs/INTERNAL_MANDATES.md):
//   1. Never CHKIN(15) before clearing VIC_KERNAL_STATUS ($90) and probing
//      presence with CHKOUT(15) + READST ($80) + CLRCHN.
//   2. Always initialize disk_error_dos0/1 = $FF before reading DOS digits.
//   3. Explicit device binding (_x entrypoints taking X = device).
//
// Imported inside VicBlk3Aux (command-channel reader lives in VicBlk3Main on VIC20_P3DCR).

vic_iec_setnam:
    jmp $ffbd

vic_iec_setlfs:
    jmp $ffba

// Open data stream on IEC; scratch old file first when filename starts with '@'
// so 1541 Save-With-Replace (@0:) is never issued on real hardware.
vic_iec_open_stream:
    lda vic_io_lfn
    cmp #hal_storage_cmd_channel
    beq !vios_direct+
    lda vic_io_name_len
    cmp #5
    bcc !vios_direct+
    ldy #0
    jsr vic_flash_name_byte_y
    cmp #$40                        // '@'
    bne !vios_direct+

    lda #$53                        // 'S'
    sta VIC_BOUNCE_BUF_BASE
    ldx #1
    ldy #1
!vios_copy:
    cpy vic_io_name_len
    bcs !vios_scratch+
    jsr vic_flash_name_byte_y
    cmp #$2c                        // ','
    beq !vios_scratch+
    sta VIC_BOUNCE_BUF_BASE,x
    inx
    iny
    cpx #20
    bcc !vios_copy-

!vios_scratch:
    txa
    ldx #<VIC_BOUNCE_BUF_BASE
    ldy #>VIC_BOUNCE_BUF_BASE
    jsr vic_iec_setnam
    lda #hal_storage_cmd_channel
    ldx vic_io_dev
    ldy #hal_storage_cmd_channel
    jsr vic_iec_setlfs
    jsr vic_iec_open
    bcs !vios_reopen+
    jsr vic_iec_clrchn
    lda #hal_storage_cmd_channel
    jsr vic_iec_close

!vios_reopen:
    lda vic_io_name_lo
    clc
    adc #1
    tax
    lda vic_io_name_hi
    adc #0
    tay
    lda vic_io_name_len
    sec
    sbc #1
    jsr vic_iec_setnam
    lda vic_io_lfn
    ldx vic_io_dev
    ldy vic_io_sec
    jsr vic_iec_setlfs

!vios_direct:
vic_iec_open:
    jsr $ffc0
    sei
    bcc !vio_ok+
    pha
    lda VIC_KERNAL_LA               // Release KERNAL LFN slot in $98 on failed OPEN
    jsr vic_iec_close
    pla
    sec
!vio_ok:
    rts

vic_iec_close:
    clc
    jsr $ffc3
    sei
    rts

#if !VIC20_P3DCR
vic_iec_chkin:
    jsr $ffc6
    sei
    rts
#endif

vic_iec_chkout:
    jsr $ffc9
    sei
    rts

#if !VIC20_P3DCR
vic_iec_chrin:
    stx vic_io_save_x
    sty vic_io_save_y
    jsr $ffcf
    sei
    ldx vic_io_save_x
    ldy vic_io_save_y
    ora #0
    rts

vic_iec_chrout:
    stx vic_io_save_x
    sty vic_io_save_y
    jsr $ffd2
    sei
    ldx vic_io_save_x
    ldy vic_io_save_y
    rts
#endif

vic_iec_clrchn:
    stx vic_io_save_x
    sty vic_io_save_y
    pha
    jsr $ffcc
    sei
    pla
    ldx vic_io_save_x
    ldy vic_io_save_y
    rts

vic_iec_readst:
    stx vic_io_save_x
    sty vic_io_save_y
    jsr $ffb7
    ldx vic_io_save_x
    ldy vic_io_save_y
    ora #0
    rts

// ============================================================
// Command channel open / probe / status reader (device X explicit)
// ============================================================
#if VIC20_P3DCR
.segment VicBlk3Main
.const IEC_CMD_SETNAM = vic_kernal_setnam
.const IEC_CMD_SETLFS = vic_kernal_setlfs
.const IEC_CMD_OPEN   = vic_kernal_open
.const IEC_CMD_CLOSE  = vic_kernal_close
.const IEC_CMD_CHKIN  = vic_kernal_chkin
.const IEC_CMD_CHKOUT = vic_kernal_chkout
.const IEC_CMD_CHRIN  = vic_kernal_chrin
.const IEC_CMD_CLRCHN = vic_kernal_clrchn
.const IEC_CMD_READST = vic_kernal_readst
#else
.const IEC_CMD_SETNAM = vic_iec_setnam
.const IEC_CMD_SETLFS = vic_iec_setlfs
.const IEC_CMD_OPEN   = vic_iec_open
.const IEC_CMD_CLOSE  = vic_iec_close
.const IEC_CMD_CHKIN  = vic_iec_chkin
.const IEC_CMD_CHKOUT = vic_iec_chkout
.const IEC_CMD_CHRIN  = vic_iec_chrin
.const IEC_CMD_CLRCHN = vic_iec_clrchn
.const IEC_CMD_READST = vic_iec_readst
#endif

vic_iec_dos0_tmp: .byte $ff

vic_iec_open_empty_cmd_channel_body:
    ldx save_device
vic_iec_open_empty_cmd_channel_x:
    txa
    pha
    jsr IEC_CMD_CLRCHN
    lda #0
    sta VIC_KERNAL_STATUS           // Empty-name OPEN skips STA $90; clear stale bit 7
    tax
    tay
    jsr IEC_CMD_SETNAM
    pla
    tax
    lda #hal_storage_cmd_channel
    ldy #hal_storage_cmd_channel
    jsr IEC_CMD_SETLFS
    jmp IEC_CMD_OPEN

vic_iec_clear_cmd_status:
    lda #2
    sta disk_status
    lda #0
    sta vic_cdrs_lost
    sta disk_error_readst
    lda #$ff                        // Never leak stale digits or print $FF sentinels
    sta disk_error_dos0
    sta disk_error_dos1
    rts

vic_iec_read_command_status_body:
    ldx save_device
vic_iec_read_command_status_x:
    stx disk_error_device
    jsr vic_iec_clear_cmd_status
    jsr vic_iec_open_empty_cmd_channel_x
    bcs vic_iec_close_cmd_channel_body
    jsr vic_iec_read_open_cmd_status_cleared
vic_iec_close_cmd_channel_body:
    jsr IEC_CMD_CLRCHN
    lda #hal_storage_cmd_channel
    jmp IEC_CMD_CLOSE

vic_iec_read_open_cmd_status_body:
    jsr vic_iec_clear_cmd_status
vic_iec_read_open_cmd_status_cleared:
    // Probe with CHKOUT(15) first so absent IEC devices set ST=$80 and never hang in CHKIN/TKSA.
    ldx #hal_storage_cmd_channel
    jsr IEC_CMD_CHKOUT
    bcc !chkout_ok+
    lda #$80
    sta disk_error_readst
    bne !done_exit+
!chkout_ok:
    jsr IEC_CMD_READST
    sta disk_error_readst
    and #$80
    bne !done+
    jsr IEC_CMD_CLRCHN

    ldx #hal_storage_cmd_channel
    jsr IEC_CMD_CHKIN
    bcs !done+

    jsr IEC_CMD_CHRIN               // Digit 0
    pha
    jsr IEC_CMD_READST
    sta disk_error_readst
    and #$02
    sta vic_cdrs_lost
    pla
    cmp #$30
    bcc !done+
    cmp #$3a
    bcs !done+
    sta vic_iec_dos0_tmp

    lda vic_cdrs_lost
    bne !done+
    jsr IEC_CMD_CHRIN               // Digit 1
    pha
    jsr IEC_CMD_READST
    sta disk_error_readst
    and #$02
    sta vic_cdrs_lost
    pla
    cmp #$30
    bcc !done+
    cmp #$3a
    bcs !done+
    ldx #0
    stx vic_cdrs_lost
    sta disk_error_dos1
    tax                             // X = digit 1
    lda vic_iec_dos0_tmp
    sta disk_error_dos0             // A = digit 0
    jsr vic_classify_dos_to_disk_status

!drain:
    jsr IEC_CMD_READST
    bne !done+
    jsr IEC_CMD_CHRIN
    cmp #$0d
    bne !drain-

!done:
    jsr IEC_CMD_CLRCHN
!done_exit:
    rts

// ============================================================
// Media probe, drive init, and M8SAVE marker R/W
// ============================================================
.segment VicBlk3Aux
// Input: X = IEC device (8..11). Output: C = 0 if present, C = 1 if absent.
vic_iec_probe_media_body:
    stx disk_temp
    stx disk_error_device
#if VIC20_P3DCR
    jsr vic_call_blk3_main
    .word vic_iec_clear_cmd_status
    ldx disk_temp
    jsr vic_call_blk3_main
    .word vic_iec_open_empty_cmd_channel_x
#else
    jsr vic_iec_clear_cmd_status
    ldx disk_temp
    jsr vic_iec_open_empty_cmd_channel_x
#endif
    bcs !sec_ret+
    ldx #hal_storage_cmd_channel
    jsr vic_iec_chkout
    bcc !chk_st+
    lda #$80
    bne !store_st+
!chk_st:
    jsr vic_iec_readst
!store_st:
    sta disk_error_readst
    jsr vic_iec_clrchn
    lda #hal_storage_cmd_channel
    jsr vic_iec_close
    lda disk_error_readst
    and #$83
    bne !sec_ret+
    clc
    rts
!sec_ret:
    sec
    rts

// Best-effort drive init on disk_prompt_device ("I0"), then explicit status check.
// Output: C = 0 if disk_status < 2, C = 1 otherwise.
vic_iec_init_selected_drive_body:
    lda #2
    ldx #<hal_storage_init_command
    ldy #>hal_storage_init_command
    jsr vic_iec_setnam
    lda #hal_storage_cmd_channel
    ldx disk_prompt_device
    ldy #hal_storage_cmd_channel
    jsr vic_iec_setlfs
    jsr vic_iec_open
    bcs !viisd_stat+
    jsr vic_iec_clrchn
    lda #hal_storage_cmd_channel
    jsr vic_iec_close
!viisd_stat:
    ldx disk_prompt_device
#if VIC20_P3DCR
    jsr vic_call_blk3_main
    .word vic_iec_read_command_status_x
#else
    jsr vic_iec_read_command_status_x
#endif
    lda disk_status
    cmp #2
    rts

#if !VIC20_P3DCR
// Probe and validate "0:MORIA8.ID,S,R" ("M8..." magic) on save_device.
// Output: C = 0 if valid, C = 1 if absent/invalid.
vic_iec_marker_present_body:
    lda #hal_storage_marker_read_name_len
    ldx #<hal_storage_marker_read_name
    ldy #>hal_storage_marker_read_name
    jsr vic_call_storage_file_exists
    bcs !vimp_open+
    lda disk_status
    bne !vimp_fail+
    lda #2
    sta disk_status
    bne !vimp_fail+

!vimp_open:
    lda #1
    sta disk_status                 // Mismatch keeps 1 unless "M8" matches
    lda #hal_storage_marker_read_name_len
    ldx #<hal_storage_marker_read_name
    ldy #>hal_storage_marker_read_name
    jsr vic_iec_setnam
    lda #hal_storage_check_file_num
    ldx save_device
    ldy #hal_storage_marker_sec_read
    jsr vic_iec_setlfs
    jsr vic_iec_open
    bcs !vimp_fail+
    ldx #hal_storage_check_file_num
    jsr vic_iec_chkin
    bcs !vimp_close+
    jsr vic_iec_chrin
    cmp #$4d                        // 'M'
    bne !vimp_close+
    jsr vic_iec_chrin
    cmp #$38                        // '8'
    bne !vimp_close+
    dec disk_status                 // 0 = valid M8SAVE marker
!vimp_close:
    jsr vic_iec_clrchn
    lda #hal_storage_check_file_num
    jsr vic_iec_close
    lda disk_status
    beq !vimp_ok+
!vimp_fail:
    sec
    rts
!vimp_ok:
    clc
    rts

// Write "M8SAVE" to "0:MORIA8.ID,S,W" on save_device after scratching old copy.
// Output: C = 0 if disk_status == 0, C = 1 otherwise.
vic_iec_marker_write_resident_body:
    lda #hal_storage_marker_file_num
    jsr vic_iec_close

    lda #hal_storage_marker_write_name_len
    ldx #<hal_storage_marker_write_name
    ldy #>hal_storage_marker_write_name
    jsr vic_kernal_setnam_body
    lda #hal_storage_marker_file_num
    ldx save_device
    ldy #hal_storage_marker_sec_write
    jsr vic_kernal_setlfs_body
    jsr vic_iec_open_stream
    bcs !vimw_err+
    ldx #hal_storage_marker_file_num
    jsr vic_iec_chkout
    bcs !vimw_close_err+
    ldx #0
!vimw_loop:
    lda hal_storage_marker_magic,x
    jsr vic_iec_chrout
    jsr vic_iec_readst
    and #$83
    bne !vimw_close_err+
    inx
    cpx #hal_storage_marker_magic_len
    bcc !vimw_loop-
    clc
    bcc !vimw_close+
!vimw_close_err:
    sec
!vimw_close:
    php
    jsr vic_iec_clrchn
    lda #hal_storage_marker_file_num
    jsr vic_iec_close
    jsr vic_iec_read_command_status_body
    plp
    bcs !vimw_fail+
    lda disk_status
    bne !vimw_fail+
    clc
    rts
!vimw_err:
    jsr vic_iec_read_command_status_body
!vimw_fail:
    sec
    rts
#endif
