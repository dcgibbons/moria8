#importonce
// storage_flash.s — UltiMem S29GL064N / AM29F040 Flash Sector 3..7 persistence backend (diskless default)
//
// Maps virtual CBM SEQ streams onto independent 64 KB Flash sectors:
//   Slot 0 (THE.GAME)     -> Bank 24 (Sector 3), magic "M8VCS0\x01\x00"
//   Slot 1 (THE.GAME2)    -> Bank 32 (Sector 4), magic "M8VCS1\x01\x00"
//   Slot 2 (THE.GAME3)    -> Bank 40 (Sector 5), magic "M8VCS2\x01\x00"
//   Slot 3 (THE.GAME4)    -> Bank 48 (Sector 6), magic "M8VCS3\x01\x00"
//   Score  (VC.HALL.FAME) -> Bank 56 (Sector 7), magic "M8VHOF\x01\x00"
//
// Sector layout at $A000:
//   +$00..+$07 : 8-byte signature ("M8VCSn\x01\x00" / "M8VHOF\x01\x00")
//   +$08..+$09 : 16-bit LE payload length (1..$1FF6)
//   +$0A+      : raw payload bytes staged via VIC_SRAM_SAVEBUF (SRAM Bank 25)
//
// Imported inside VicBlk3Aux.

.const VIC_FLASH_DATA_BASE     = $a00a
.const VIC_FLASH_MAX_PAYLOAD   = $2000 - 10     // $1FF6 = 8,182 B max per bank

// Target lookup tables (0..3 = save slots, 4 = VC.HALL.FAME)
vic_flash_target_banks:
    .byte VIC_FLASH_SAVE_BANK_0, VIC_FLASH_SAVE_BANK_1
    .byte VIC_FLASH_SAVE_BANK_2, VIC_FLASH_SAVE_BANK_3
    .byte VIC_FLASH_HOF_BANK

vic_flash_target_magics:
    .byte $4d, $38, $56, $43, $53, $30, $01, $00   // 0: M8VCS0\x01\x00
    .byte $4d, $38, $56, $43, $53, $31, $01, $00   // 1: M8VCS1\x01\x00
    .byte $4d, $38, $56, $43, $53, $32, $01, $00   // 2: M8VCS2\x01\x00
    .byte $4d, $38, $56, $43, $53, $33, $01, $00   // 3: M8VCS3\x01\x00
    .byte $4d, $38, $56, $48, $4f, $46, $01, $00   // 4: M8VHOF\x01\x00

vic_flash_target_off:
    .byte 0, 8, 16, 24, 32

vic_fs_target:     .byte 0
vic_fs_mode:       .byte 0    // 0 = read, 1 = write
vic_fs_lfn:        .byte 0
vic_fs_active:     .byte 0    // 1 = active virtual data channel open
vic_active_ch:     .byte 0    // Current CHKIN/CHKOUT LFN (0, data lfn, or 15)
vic_fs_eof:        .byte 0    // Current virtual READST bits
vic_fs_rem_lo:     .byte 0
vic_fs_rem_hi:     .byte 0
vic_fs_len_lo:     .byte 0
vic_fs_len_hi:     .byte 0
vic_fs_end_page:   .byte 0
vic_flash_cmd_pos: .byte 0
vic_flash_dos0:    .byte $30
vic_flash_dos1:    .byte $30
                   .byte $0d    // trailing CR for vic_flash_dos0,x

vic_set_flash_dos_ok_body:
    lda #$30
    tax
    ldy #0
    beq vic_set_flash_dos_axy

vic_set_flash_dos_62:
    lda #$36
    ldx #$32
    ldy #1
    bne vic_set_flash_dos_axy

vic_set_flash_dos_26:
    lda #$32
    ldx #$36
    ldy #26
    bne vic_set_flash_dos_axy

vic_set_flash_dos_25:
    lda #$32
    ldx #$35
    ldy #2

vic_set_flash_dos_axy:
    sta vic_flash_dos0
    sta disk_error_dos0
    stx vic_flash_dos1
    stx disk_error_dos1
    sty disk_status
    rts

// Read byte Y from captured SETNAM buffer (vic_io_name_lo/hi).
// Preserves: X, Y. Clobbers: A.
vic_flash_name_byte_y:
    lda vic_io_name_lo
    sta !vfnb_lda+ + 1
    lda vic_io_name_hi
    sta !vfnb_lda+ + 2
!vfnb_lda:
    lda $0000,y
    rts

vfpn_early_bad:
    sec
    rts

// Parse SETNAM buffer into vic_fs_mode, vic_fs_target, vic_fs_bank.
// Output: C = 0 valid, C = 1 unknown filename.
vic_flash_parse_name:
    lda vic_io_name_len
    beq vfpn_early_bad
    tay
    dey
    jsr vic_flash_name_byte_y
    cmp #$57                        // Ends with 'W'?
    bne !vfpn_rd_mode+
    lda #1
    .byte $2c
!vfpn_rd_mode:
    lda #0
    sta vic_fs_mode

    // Skip optional '@' and "0:" prefix
    ldy #0
    jsr vic_flash_name_byte_y
    cmp #$40                        // '@'
    bne !vfpn_chk_drive+
    iny
    cpy vic_io_name_len
    bcs vfpn_early_bad
!vfpn_chk_drive:
    jsr vic_flash_name_byte_y
    cmp #$30                        // '0'
    bne !vfpn_dispatch+
    iny
    cpy vic_io_name_len
    bcs vfpn_early_bad
    jsr vic_flash_name_byte_y
    cmp #$3a                        // ':'
    bne vfpn_early_bad
    iny
    cpy vic_io_name_len
    bcs vfpn_early_bad

!vfpn_dispatch:
    jsr vic_flash_name_byte_y
    cmp #$56                        // "VC.HALL.FAME"
    bne !vfpn_chk_game+
    ldx #0
    lda #12
    jsr vfpn_match_table
    bcs !vfpn_bad+
    cpy vic_io_name_len
    beq !vfpn_hof_ok+
    jsr vic_flash_name_byte_y
    cmp #$2c                        // ',' options follow exact name
    bne !vfpn_bad+
!vfpn_hof_ok:
    lda #4
    bne !vfpn_ok+
!vfpn_chk_game:
    cmp #$54                        // "THE.GAME" / "THE.GAME2".."THE.GAME4"
    bne !vfpn_bad+
    ldx #12
    lda #20
    jsr vfpn_match_table
    bcs !vfpn_bad+
    cpy vic_io_name_len
    beq !vfpn_slot0+
    jsr vic_flash_name_byte_y
    cmp #$2c                        // ',' -> slot 0
    bne !vfpn_chk_digit+
!vfpn_slot0:
    lda #0
    beq !vfpn_ok+
!vfpn_chk_digit:
    cmp #$32                        // '2'..'4'
    bcc !vfpn_bad+
    cmp #$35
    bcs !vfpn_bad+
    pha
    iny
    cpy vic_io_name_len
    beq !vfpn_digit_ok+
    jsr vic_flash_name_byte_y
    cmp #$2c
    beq !vfpn_digit_ok+
    pla
    sec
    rts
!vfpn_digit_ok:
    pla
    sec
    sbc #$31                        // 1..3
!vfpn_ok:
    sta vic_fs_target
    tax
    lda vic_flash_target_banks,x
    sta vic_fs_bank
    clc
    rts
!vfpn_bad:
    sec
    rts

// Compare PETSCII table slice vfpn_names_tbl[X..A-1] against SETNAM[Y..].
// Output: C = 0 match (Y advanced), C = 1 mismatch.
vfpn_match_table:
    sta !vmt_end+ + 1
!vmt_loop:
    cpy vic_io_name_len
    bcs !vmt_fail+
    jsr vic_flash_name_byte_y
    cmp vfpn_names_tbl,x
    bne !vmt_fail+
    iny
    inx
!vmt_end:
    cpx #0
    bcc !vmt_loop-
    clc
    rts
!vmt_fail:
    sec
    rts

vfpn_names_tbl:
    .byte $56, $43, $2e, $48, $41, $4c, $4c, $2e, $46, $41, $4d, $45 // 0..11: "VC.HALL.FAME"
    .byte $54, $48, $45, $2e, $47, $41, $4d, $45                     // 12..19: "THE.GAME"

// ============================================================
// Virtual Flash OPEN ($FFC0 equivalent)
// Uses vic_io_lfn/dev/sec + vic_io_name_len/lo/hi.
// Returns: C = 0 on success, C = 1 on error.
// ============================================================
vic_flash_open:
    stx vic_io_save_x
    sty vic_io_save_y
    lda vic_io_lfn
    cmp #hal_storage_cmd_channel
    bne !vfo_data+
    lda #0
    sta vic_flash_cmd_pos
    jsr vic_set_flash_dos_ok_body
    clc
    jmp !vfo_ret+

!vfo_data:
    jsr vic_flash_parse_name
    bcs !vfo_not_found+
    lda vic_fs_mode
    beq !vfo_open_read+
    jmp !vfo_open_write+
!vfo_open_read:
    ldx vic_fs_target

    // READ: validate 8-byte magic + 16-bit payload length at $A000..$A009
    lda #$00
    sta vic_fs_ptr_lo
    lda #>BANKED_DATA_BASE
    sta vic_fs_ptr_hi
    lda vic_flash_target_off,x
    sta vic_fs_len_lo               // Temp offset into vic_flash_target_magics
    ldy #0
!vfo_chk_magic:
    jsr vic_read_flash_byte_ptr
    ldx vic_fs_len_lo
    cmp vic_flash_target_magics,x
    bne !vfo_not_found+
    inc vic_fs_len_lo
    inc vic_fs_ptr_lo
    iny
    cpy #8
    bcc !vfo_chk_magic-

    jsr vic_read_flash_byte_ptr     // $A008 = length lo
    sta vic_fs_rem_lo
    inc vic_fs_ptr_lo
    jsr vic_read_flash_byte_ptr     // $A009 = length hi
    sta vic_fs_rem_hi
    ora vic_fs_rem_lo
    beq !vfo_not_found+             // Zero length invalid
    lda vic_fs_rem_hi
    cmp #>(VIC_FLASH_MAX_PAYLOAD + 1)
    bcc !vfo_rd_ok+
    bne !vfo_not_found+
    lda vic_fs_rem_lo
    cmp #<(VIC_FLASH_MAX_PAYLOAD + 1)
    bcs !vfo_not_found+

!vfo_rd_ok:
    lda #<VIC_FLASH_DATA_BASE
    sta vic_fs_ptr_lo
    lda #>VIC_FLASH_DATA_BASE
    sta vic_fs_ptr_hi
    lda vic_io_lfn
    sta vic_fs_lfn
    lda #1
    sta vic_fs_active
    lda #0
    sta vic_fs_eof
    sta vic_flash_cmd_pos
    jsr vic_set_flash_dos_ok_body
    clc
    jmp !vfo_ret+

!vfo_not_found:
    lda #0
    sta vic_fs_active
    sta vic_fs_eof
    sta vic_flash_cmd_pos
    jsr vic_set_flash_dos_62
    lda vic_io_lfn
    cmp #hal_storage_check_file_num   // Probe OPEN succeeds with DOS 62 queued
    beq !vfo_probe_ret+
    sec
    jmp !vfo_ret+
!vfo_probe_ret:
    clc
    jmp !vfo_ret+

!vfo_open_write:
    lda vic_flash_ready
    bne !vfo_wr_ready+
    jsr vic_set_flash_dos_26
    lda #0
    sta vic_fs_active
    sec
    jmp !vfo_ret+

!vfo_wr_ready:
    // Stage 8-byte magic in VIC_SRAM_SAVEBUF ($A000..$A007); length patched on CLOSE
    lda #$00
    sta vic_fs_ptr_lo
    lda #>BANKED_DATA_BASE
    sta vic_fs_ptr_hi
    ldx vic_fs_target
    lda vic_flash_target_off,x
    tax
    ldy #0
!vfo_wr_magic:
    lda vic_flash_target_magics,x
    jsr vic_write_savebuf_byte_ptr
    inx
    inc vic_fs_ptr_lo
    iny
    cpy #8
    bcc !vfo_wr_magic-

    lda #<VIC_FLASH_DATA_BASE
    sta vic_fs_ptr_lo
    lda #>VIC_FLASH_DATA_BASE
    sta vic_fs_ptr_hi
    lda #0
    sta vic_fs_len_lo
    sta vic_fs_len_hi
    sta vic_fs_eof
    sta vic_flash_cmd_pos
    lda vic_io_lfn
    sta vic_fs_lfn
    lda #1
    sta vic_fs_active
    jsr vic_set_flash_dos_ok_body
    clc

!vfo_ret:
    ldx vic_io_save_x
    ldy vic_io_save_y
    rts

// ============================================================
// Virtual Flash CHKIN / CHKOUT / CLRCHN / READST
// ============================================================
vic_flash_chkin:
    cpx #hal_storage_cmd_channel
    beq !vfci_ok+
    lda vic_fs_active
    beq !vfci_err+
    cpx vic_fs_lfn
    bne !vfci_err+
!vfci_ok:
    stx vic_active_ch
    clc
    rts
!vfci_err:
    sec
    rts

vic_flash_chkout:
    lda vic_fs_active
    beq !vfco_err+
    lda vic_fs_mode
    beq !vfco_err+
    cpx vic_fs_lfn
    bne !vfco_err+
    stx vic_active_ch
    clc
    rts
!vfco_err:
    sec
    rts

vic_flash_clrchn:
    pha
    lda #0
    sta vic_active_ch
    pla
    rts

vic_flash_readst:
    lda vic_active_ch
    cmp #hal_storage_cmd_channel
    beq !vfrs_zero+
    lda vic_fs_eof
    rts
!vfrs_zero:
    lda #0
    rts

// ============================================================
// Virtual Flash CHRIN / CHROUT (preserve X and Y)
// ============================================================
vic_flash_chrin:
    lda vic_active_ch
    cmp #hal_storage_cmd_channel
    bne !vfri_data+
    stx vic_io_save_x
    ldx vic_flash_cmd_pos
    cpx #3
    bcc !vfri_cmd_ok+
    lda #$0d
    bne !vfri_cmd_ret+
!vfri_cmd_ok:
    lda vic_flash_dos0,x
    inc vic_flash_cmd_pos
!vfri_cmd_ret:
    ldx vic_io_save_x
    rts

!vfri_data:
    lda vic_fs_rem_lo
    ora vic_fs_rem_hi
    bne !vfri_read+
    lda #$40                        // EOF only after last valid byte consumed
    sta vic_fs_eof
    lda #0
    rts
!vfri_read:
    jsr vic_read_flash_byte_ptr
    inc vic_fs_ptr_lo
    bne !vfri_ptr_ok+
    inc vic_fs_ptr_hi
!vfri_ptr_ok:
    pha
    lda vic_fs_rem_lo
    bne !vfri_dec_lo+
    dec vic_fs_rem_hi
!vfri_dec_lo:
    dec vic_fs_rem_lo
    lda #0
    sta vic_fs_eof
    pla
    rts

vic_flash_chrout:
    sta vic_io_save_a
    lda vic_fs_ptr_hi
    cmp #>BANKED_DATA_END + 1
    bcc !vfro_write+
    lda #$02                        // Out of 8 KB Flash sector budget
    sta vic_fs_eof
    lda #$37
    sta vic_flash_dos0
    sta disk_error_dos0
    lda #$32
    sta vic_flash_dos1
    sta disk_error_dos1
    lda #72
    sta disk_status
    lda vic_io_save_a
    rts
!vfro_write:
    lda vic_io_save_a
    jsr vic_write_savebuf_byte_ptr
    inc vic_fs_ptr_lo
    bne !vfro_ptr_ok+
    inc vic_fs_ptr_hi
!vfro_ptr_ok:
    inc vic_fs_len_lo
    bne !vfro_len_ok+
    inc vic_fs_len_hi
!vfro_len_ok:
    lda vic_io_save_a
    rts

// ============================================================
// Virtual Flash CLOSE ($FFC3 equivalent) — commits staged SRAM -> Flash on write
// ============================================================
vic_flash_close:
    stx vic_io_save_x
    sty vic_io_save_y
    cmp #hal_storage_cmd_channel
    bne !vfc_chk_data+
    lda #0
    sta vic_flash_cmd_pos
    sta vic_active_ch
    clc
    jmp !vfc_ret+

!vfc_chk_data:
    ldx vic_fs_active
    beq !vfc_done+
    cmp vic_fs_lfn
    beq !vfc_match+
    clc
    jmp !vfc_ret+
!vfc_match:
    lda vic_fs_mode
    beq !vfc_done+
    lda vic_fs_eof
    bne !vfc_done+
    lda vic_fs_len_lo
    ora vic_fs_len_hi
    beq !vfc_done+

    // Compute end_page ($A1..$C0) and pad remainder of partial final page with $FF
    lda vic_fs_ptr_lo
    beq !vfc_aligned+
    lda vic_fs_ptr_hi
    clc
    adc #1
    bne !vfc_chk_page+
!vfc_aligned:
    lda vic_fs_ptr_hi
!vfc_chk_page:
    cmp #>(BANKED_DATA_END + 1) + 1
    bcc !vfc_page_ok+
    lda #>(BANKED_DATA_END + 1)
!vfc_page_ok:
    sta vic_fs_end_page

    lda vic_fs_ptr_lo
    beq !vfc_wr_len+
    lda #$ff
!vfc_pad:
    jsr vic_write_savebuf_byte_ptr
    inc vic_fs_ptr_lo
    bne !vfc_pad-

!vfc_wr_len:
    lda #<$a008
    sta vic_fs_ptr_lo
    lda #>$a008
    sta vic_fs_ptr_hi
    lda vic_fs_len_lo
    jsr vic_write_savebuf_byte_ptr
    inc vic_fs_ptr_lo
    lda vic_fs_len_hi
    jsr vic_write_savebuf_byte_ptr

    // Erase 64 KB Flash sector then program active 256-byte pages [$A0..end_page-1]
    lda vic_fs_bank
    jsr vic_flash_erase_sector_body
    bcs !vfc_fail+
    ldx #>BANKED_DATA_BASE
!vfc_prog_loop:
    cpx vic_fs_end_page
    bcs !vfc_prog_done+
    lda #VIC_SRAM_SAVEBUF
    jsr vic_sram_read_page_body
    lda vic_fs_bank
    jsr vic_flash_prog_page_body
    bcs !vfc_fail+
    inx
    bne !vfc_prog_loop-
!vfc_prog_done:
    jsr vic_set_flash_dos_ok_body

!vfc_done:
    lda #0
    sta vic_fs_active
    sta vic_active_ch
    clc
!vfc_ret:
    ldx vic_io_save_x
    ldy vic_io_save_y
    rts
!vfc_fail:
    jsr vic_set_flash_dos_25
    lda #0
    sta vic_fs_active
    sta vic_active_ch
    sec
    bcs !vfc_ret-

// ============================================================
// Virtual Flash command status & media marker hooks
// ============================================================
vic_flash_read_command_status:
    lda #0
    sta vic_cdrs_lost
    sta disk_error_readst
    lda vic_flash_dos0
    sta disk_error_dos0
    ldx vic_flash_dos1
    stx disk_error_dos1
    jmp vic_classify_dos_to_disk_status

vic_flash_marker_present:
    lda vic_flash_ready
    beq !vfmp_no+
    lda #0
    sta disk_status
    clc
    rts
!vfmp_no:
    jsr vic_set_flash_dos_26
    sec
    rts
