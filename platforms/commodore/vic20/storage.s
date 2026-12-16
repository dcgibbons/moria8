#importonce
// storage.s — VIC-20 dual persistence router (UltiMem Flash default + optional IEC .d64)
//
// Imported inside VicBlk3Main. Places shared state in Default, small banked callers in
// VicBlk3Main (~170 B), and the full Flash/IEC backends + compact disk_* helpers in
// VicBlk3Aux (Bank 18). Routes all hal_storage_* stream & status hooks to
// storage_flash.s when vic_save_backend == 0, or storage_iec.s when vic_save_backend != 0.

// ============================================================
// Shared Storage State (always mapped in Default $2400-$5FFF)
// ============================================================
.segment Default
disk_mode:          .byte 0
program_device:     .byte 0
save_device:        .byte 8
disk_setup_done:    .byte 0
disk_status:        .byte 0
disk_temp:          .byte 0
disk_prompt_device: .byte 8
disk_error_phase:   .byte 0
disk_error_readst:  .byte 0
disk_error_dos0:    .byte $ff
disk_error_dos1:    .byte $ff
disk_error_device:  .byte 8
vic_cdrs_lost:      .byte 0
vic_io_name_len:    .byte 0
vic_io_name_lo:     .byte 0
vic_io_name_hi:     .byte 0
vic_io_lfn:         .byte 0
vic_io_dev:         .byte 0
vic_io_sec:         .byte 0
vic_io_save_a:      .byte 0
vic_io_save_x:      .byte 0
vic_io_save_y:      .byte 0

#import "hal/storage_policy.s"

// ============================================================
// Resident Callers in VicBlk3Main (Bank 3)
// ============================================================
.segment VicBlk3Main
#if VIC20_P3DCR
// Direct IEC KERNAL wrappers in VicBlk3Main (avoid 60-page BankedBlk3Call overhead per KERNAL call)
vic_kernal_setnam:
    sta vic_io_name_len
    stx vic_io_name_lo
    sty vic_io_name_hi
    jmp $ffbd
vic_kernal_setlfs:
    sta vic_io_lfn
    stx vic_io_dev
    sty vic_io_sec
    jmp $ffba
vic_kernal_open:
    lda vic_io_lfn
    cmp #hal_storage_cmd_channel
    beq !vko_direct+
    lda vic_io_name_len
    cmp #5
    bcc !vko_direct+
    lda vic_io_name_lo
    sta vic_kernal_open_peek + 1
    lda vic_io_name_hi
    sta vic_kernal_open_peek + 2
vic_kernal_open_peek:
    lda $ffff                       // 3-byte absolute SMC operand patched above (never ZP $0000)
vic_kernal_open_peek_end:
    .assert "vic_kernal_open SMC peek is 3-byte absolute LDA", vic_kernal_open_peek_end - vic_kernal_open_peek, 3
    cmp #$40                        // '@' scratch-before-overwrite slow path -> VicBlk3Aux
    bne !vko_direct+
    jsr vic_call_blk3_aux
    .word vic_kernal_open_body
    rts
!vko_direct:
    jsr $ffc0
    sei
    bcc !vko_ok+
    pha
    lda VIC_KERNAL_LA
    jsr vic_kernal_close
    pla
    sec
!vko_ok:
    rts
vic_kernal_close:
    clc
    jsr $ffc3
    sei
    rts
vic_kernal_chkin:
    jsr $ffc6
    sei
    rts
vic_kernal_chkout:
    jsr $ffc9
    sei
    rts
vic_kernal_chrin:
    stx vic_io_save_x
    sty vic_io_save_y
    jsr $ffcf
    sei
    ldx vic_io_save_x
    ldy vic_io_save_y
    ora #0
    rts
vic_kernal_chrout:
    stx vic_io_save_x
    sty vic_io_save_y
    jsr $ffd2
    sei
    ldx vic_io_save_x
    ldy vic_io_save_y
    rts
vic_kernal_clrchn:
    stx vic_io_save_x
    sty vic_io_save_y
    pha
    jsr $ffcc
    sei
    pla
    ldx vic_io_save_x
    ldy vic_io_save_y
    rts
vic_kernal_readst:
    stx vic_io_save_x
    sty vic_io_save_y
    jsr $ffb7
    ldx vic_io_save_x
    ldy vic_io_save_y
    ora #0
    rts
.label vic_storage_read_command_status = vic_iec_read_command_status_body
.label vic_open_empty_cmd_channel      = vic_iec_open_empty_cmd_channel_body
.label vic_read_open_cmd_status        = vic_iec_read_open_cmd_status_body
.label vic_close_cmd_channel           = vic_iec_close_cmd_channel_body
.label disk_command_status             = disk_command_status_body
.label vic_marker_present              = vic_require_program_media
.assert "vic_storage_read_command_status resident below $8000", vic_storage_read_command_status < $8000, true
#else
vic_storage_init:                :BankedBlk3Call(vic_storage_init_body)
vic_kernal_setnam:               :BankedBlk3Call(vic_kernal_setnam_body)
vic_kernal_setlfs:               :BankedBlk3Call(vic_kernal_setlfs_body)
vic_kernal_open:                 :BankedBlk3Call(vic_kernal_open_body)
vic_kernal_close:                :BankedBlk3Call(vic_kernal_close_body)
vic_kernal_chkin:                :BankedBlk3Call(vic_kernal_chkin_body)
vic_kernal_chkout:               :BankedBlk3Call(vic_kernal_chkout_body)
vic_kernal_chrin:                :BankedBlk3Call(vic_kernal_chrin_body)
vic_kernal_chrout:               :BankedBlk3Call(vic_kernal_chrout_body)
vic_kernal_clrchn:               :BankedBlk3Call(vic_kernal_clrchn_body)
vic_kernal_readst:               :BankedBlk3Call(vic_kernal_readst_body)
vic_storage_read_command_status: :BankedBlk3Call(vic_storage_read_command_status_body)
vic_open_empty_cmd_channel:      :BankedBlk3Call(vic_open_empty_cmd_channel_body)
vic_read_open_cmd_status:        :BankedBlk3Call(vic_read_open_cmd_status_body)
vic_close_cmd_channel:           :BankedBlk3Call(vic_close_cmd_channel_body)
vic_marker_present:              :BankedBlk3Call(vic_marker_present_body)
vic_iec_marker_present:          :BankedBlk3Call(vic_iec_marker_present_body)
vic_iec_marker_write_resident:   :BankedBlk3Call(vic_iec_marker_write_resident_body)
vic_set_flash_dos_ok:            :BankedBlk3Call(vic_set_flash_dos_ok_body)
disk_command_status:             :BankedBlk3Call(disk_command_status_body)
#endif
vic_storage_probe_media:         :BankedBlk3Call(vic_iec_probe_media_body)
.label vic_iec_probe_media = vic_storage_probe_media
vic_storage_init_selected_drive: :BankedBlk3Call(vic_storage_init_selected_drive_body)
vic_iec_init_selected_drive:     :BankedBlk3Call(vic_iec_init_selected_drive_body)
disk_require_save_media:         :BankedBlk3Call(disk_require_save_media_body)
disk_save_media_status:          :BankedBlk3Call(disk_save_media_status_body)
disk_setup_status:               :BankedBlk3Call(disk_setup_status_body)

// Cartridge program media is always mounted in ROM/Flash; swap prompts are no-ops.
vic_require_program_media:
disk_prompt_game:
disk_prompt_save:
    clc
    rts
vic_kernal_load:
    sec
    rts

// ============================================================
// Banked Storage Backends & Compact Disk Helpers (VicBlk3Aux Bank 18;
// status classifier + command-channel helpers stay in VicBlk3Main on VIC20_P3DCR)
// ============================================================
#if VIC20_P3DCR
.segment VicBlk3Main
#else
.segment VicBlk3Aux
#endif
#import "../../../core/6502/storage_status.s"

vic_dos_status_codes:
    .fill HAL_STORAGE_STATUS_DEVICE_NOT_READY + 1, i == HAL_STORAGE_STATUS_OK ? 0 : i == HAL_STORAGE_STATUS_NOT_FOUND ? 1 : i == HAL_STORAGE_STATUS_WRITE_PROTECTED ? 26 : i == HAL_STORAGE_STATUS_DISK_FULL ? 72 : i == HAL_STORAGE_STATUS_DEVICE_NOT_READY ? 74 : 2

// Classify ASCII digits A/X -> disk_status (0, 1, 26, 72, 74, or 2).
vic_classify_dos_to_disk_status:
    jsr storage_status_from_dos_digits
    bmi !vcd_unk+
    tax
    lda vic_dos_status_codes,x
    .byte $2c
!vcd_unk:
    lda #2
    sta disk_status
    rts

.segment VicBlk3Aux
#if !VIC20_P3DCR
#import "storage_flash.s"
#else
vic_flash_name_byte_y:
    lda vic_io_name_lo
    sta !vfnb_lda+ + 1
    lda vic_io_name_hi
    sta !vfnb_lda+ + 2
!vfnb_lda:
    lda $0000,y
    rts
#endif
#import "storage_iec.s"

vic_storage_init_body:
#if VIC20_P3DCR
    lda #1
    sta vic_save_backend            // Penultimate+3dcr: SD2IEC / IEC default
    sta disk_mode
    lda #0
    sta disk_status
    sta disk_error_phase
    sta disk_error_readst
    sta vic_cdrs_lost
    lda #hal_storage_disk_setup_done_value
    sta disk_setup_done             // Auto-ready boot SD2IEC device (0-swap loose files or .d64)
    lda #$ff
    sta disk_error_dos0
    sta disk_error_dos1
    lda p3_boot_dev
    sta save_device
    sta disk_prompt_device
    sta disk_error_device
    lda #0
    sta program_device
    rts
#else
    lda #0
    sta vic_save_backend            // Default to UltiMem Flash (diskless)
    sta disk_status
    sta disk_error_phase
    sta disk_error_readst
    sta vic_cdrs_lost
    sta vic_fs_active
    sta vic_active_ch
    sta vic_fs_eof
    sta vic_flash_cmd_pos
    lda #$ff
    sta disk_error_dos0
    sta disk_error_dos1
    lda #$30
    sta vic_flash_dos0
    sta vic_flash_dos1
    lda #8
    sta save_device
    sta disk_error_device
    lda #0
    sta program_device
    lda #1
    sta disk_mode
    lda vic_flash_ready
    beq !vsi_no_flash+
    lda #hal_storage_disk_setup_done_value
!vsi_no_flash:
    sta disk_setup_done             // Ready only if Flash probe succeeded
    rts
#endif

// ============================================================
// Dual-Backend Stream & Channel Routers
// ============================================================
#if !VIC20_P3DCR
vic_kernal_setnam_body:
    sta vic_io_name_len
    stx vic_io_name_lo
    sty vic_io_name_hi
    lda vic_save_backend
    beq !vsn_done+
    lda vic_io_name_len
    jmp vic_iec_setnam
!vsn_done:
    lda vic_io_name_len
    rts

vic_kernal_setlfs_body:
    sta vic_io_lfn
    stx vic_io_dev
    sty vic_io_sec
    lda vic_save_backend
    beq !vsl_done+
    lda vic_io_lfn
    jmp vic_iec_setlfs
!vsl_done:
    lda vic_io_lfn
    rts
#endif

vic_kernal_open_body:
#if VIC20_P3DCR
    jmp vic_iec_open_stream
#else
    lda vic_save_backend
    bne !vko_iec+
    jmp vic_flash_open
!vko_iec:
    jmp vic_iec_open_stream
#endif

#if !VIC20_P3DCR
vic_kernal_close_body:
    pha
    lda vic_save_backend
    bne !vkc_iec+
    pla
    jmp vic_flash_close
!vkc_iec:
    pla
    jmp vic_iec_close

vic_kernal_chkin_body:
    lda vic_save_backend
    bne !vkci_iec+
    jmp vic_flash_chkin
!vkci_iec:
    jmp vic_iec_chkin

vic_kernal_chkout_body:
    lda vic_save_backend
    bne !vkco_iec+
    jmp vic_flash_chkout
!vkco_iec:
    jmp vic_iec_chkout

vic_kernal_chrin_body:
    lda vic_save_backend
    bne !vki_iec+
    jmp vic_flash_chrin
!vki_iec:
    jmp vic_iec_chrin

vic_kernal_chrout_body:
    pha
    lda vic_save_backend
    bne !vko_iec+
    pla
    jmp vic_flash_chrout
!vko_iec:
    pla
    jmp vic_iec_chrout

vic_kernal_clrchn_body:
    lda vic_save_backend
    bne !vkcc_iec+
    jmp vic_flash_clrchn
!vkcc_iec:
    jmp vic_iec_clrchn

vic_kernal_readst_body:
    lda vic_save_backend
    bne !vkrs_iec+
    jmp vic_flash_readst
!vkrs_iec:
    jmp vic_iec_readst

// ============================================================
// Dual-Backend Command Channel & Media Validation Routers
// ============================================================
vic_open_empty_cmd_channel_body:
    lda vic_save_backend
    bne !voecc_iec+
    lda #0
    sta vic_flash_cmd_pos
    clc
    rts
!voecc_iec:
    jmp vic_iec_open_empty_cmd_channel_body

vic_read_open_cmd_status_body:
    lda vic_save_backend
    bne !vrocs_iec+
    jmp vic_flash_read_command_status
!vrocs_iec:
    jmp vic_iec_read_open_cmd_status_body

vic_close_cmd_channel_body:
    lda vic_save_backend
    bne !vccc_iec+
    lda #0
    sta vic_active_ch
    clc
    rts
!vccc_iec:
    jmp vic_iec_close_cmd_channel_body

vic_storage_read_command_status_body:
    lda vic_save_backend
    bne !vsrcs_iec+
    jmp vic_flash_read_command_status
!vsrcs_iec:
    jmp vic_iec_read_command_status_body
#endif

vic_storage_init_selected_drive_body:
#if VIC20_P3DCR
    jmp vic_iec_init_selected_drive_body
#else
    lda vic_save_backend
    bne !vsisd_iec+
    lda #0
    sta disk_status
    clc
    rts
!vsisd_iec:
    jmp vic_iec_init_selected_drive_body
#endif

#if !VIC20_P3DCR
vic_marker_present_body:
    lda vic_save_backend
    bne !vmp_iec+
    jmp vic_flash_marker_present
!vmp_iec:
    jmp vic_iec_marker_present_body
#endif

// ============================================================
// Compact Disk Status & Diagnostics Helpers (replacing common/disk_swap.s)
// ============================================================
#if VIC20_P3DCR
.segment VicBlk3Main
#endif
disk_command_status_body:
    lda disk_error_dos0
    bne !dcs_digits+
    ldx disk_error_dos1
    bne !dcs_digits+
    lda #HAL_STORAGE_STATUS_OK
    rts
!dcs_digits:
    ldx disk_error_dos1
    jmp storage_status_from_dos_digits

.segment VicBlk3Aux
disk_setup_status_body:
    lda disk_error_dos0
    beq !dss_raw+
#if VIC20_P3DCR
    jsr vic_call_blk3_main
    .word disk_command_status_body
#else
    jsr disk_command_status_body
#endif
    cmp #HAL_STORAGE_STATUS_UNKNOWN
    bne !dss_done+
!dss_raw:
    lda disk_status
vic_setup_status_from_raw_a:
    ldx #HAL_STORAGE_STATUS_WRITE_PROTECTED
    cmp #26
    beq !dss_ret_x+
    ldx #HAL_STORAGE_STATUS_DISK_FULL
    cmp #72
    beq !dss_ret_x+
    ldx #HAL_STORAGE_STATUS_DEVICE_NOT_READY
    cmp #74
    beq !dss_ret_x+
    ldx #HAL_STORAGE_STATUS_UNKNOWN
!dss_ret_x:
    txa
!dss_done:
    rts

disk_save_media_status_body:
    lda disk_status
    cmp #2
    bcs vic_setup_status_from_raw_a
    lda #HAL_STORAGE_STATUS_WRONG_MEDIA
    rts

disk_require_save_media_body:
#if VIC20_P3DCR
    ldx save_device
    jmp vic_iec_probe_media_body
#else
    lda disk_setup_done
    bne !drsm_mode+
    sec
    rts
!drsm_mode:
    lda disk_mode
    bne !drsm_marker+
    sec
    rts
!drsm_marker:
    jmp vic_marker_present_body
#endif

.segment VicBlk3Main
