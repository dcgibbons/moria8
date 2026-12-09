#importonce
// VIC-20 storage HAL adapter (dual UltiMem Flash + optional IEC .d64 backend).

#import "storage_policy.s"
#import "storage_title_name.s"

.label hal_storage_enter_os = vic_kernal_enter
.label hal_storage_exit_os = vic_kernal_exit
.label hal_storage_probe_media = vic_storage_probe_media
.label hal_storage_init_selected_drive = vic_storage_init_selected_drive
.label hal_storage_require_program_media = vic_require_program_media
.label hal_storage_require_save_media = disk_require_save_media
.label hal_storage_marker_present = vic_marker_present
.label hal_storage_marker_init = disk_marker_init
.label hal_storage_save_media_status = disk_save_media_status
.label hal_storage_setup_status = disk_setup_status
.label hal_storage_save_stream_status = save_stream_status
.label hal_storage_load_stream_status = load_stream_status
.label hal_storage_setnam = vic_kernal_setnam
.label hal_storage_setlfs = vic_kernal_setlfs
.label hal_storage_open = vic_kernal_open
.label hal_storage_close = vic_kernal_close
.label hal_storage_chkin = vic_kernal_chkin
.label hal_storage_chkout = vic_kernal_chkout
.label hal_storage_chrin = vic_kernal_chrin
.label hal_storage_chrout = vic_kernal_chrout
.label hal_storage_clrchn = vic_kernal_clrchn
.label hal_storage_readst = vic_kernal_readst
.label hal_storage_load = vic_kernal_load
.label hal_storage_read_command_status = vic_storage_read_command_status
.label hal_storage_open_cmd_channel = vic_open_empty_cmd_channel
.label hal_storage_read_open_cmd_status = vic_read_open_cmd_status
.label hal_storage_close_cmd_channel = vic_close_cmd_channel
.label hal_storage_status_lost = vic_cdrs_lost
.label hal_storage_command_status = disk_command_status
.label hal_storage_diag_code = disk_status
.label hal_storage_diag_phase = disk_error_phase
.label hal_storage_diag_readst = disk_error_readst
.label hal_storage_diag_device = disk_error_device
.label hal_storage_diag_dos0 = disk_error_dos0
.label hal_storage_diag_dos1 = disk_error_dos1
.label hal_storage_save_record = save_game
.label hal_storage_load_record = load_game

// Resident PETSCII filenames & marker signatures (always mapped in Default $2400-$5FFF)
.segment Default
hal_storage_init_command:
    .byte $49, $30                              // "I0"

#if VIC20_P3DCR
.label hal_storage_marker_magic = vic_require_program_media
.const hal_storage_marker_magic_len = 0
.label hal_storage_marker_read_name = vic_require_program_media
.const hal_storage_marker_read_name_len = 0
.label hal_storage_marker_write_name = vic_require_program_media
.const hal_storage_marker_write_name_len = 0
.label hal_storage_marker_scratch_name = vic_require_program_media
.const hal_storage_marker_scratch_name_len = 0
#else
hal_storage_marker_magic:
    .byte $4d, $38, $53, $41, $56, $45          // "M8SAVE"
.label hal_storage_marker_magic_len = * - hal_storage_marker_magic

hal_storage_marker_read_name:
    .byte $30, $3a                              // "0:"
    .byte $4d, $4f, $52, $49, $41, $38, $2e, $49, $44 // "MORIA8.ID"
    .byte $2c, $53, $2c, $52                    // ",S,R"
.label hal_storage_marker_read_name_len = * - hal_storage_marker_read_name

hal_storage_marker_write_name:
    .byte $40, $30, $3a                         // "@0:"
    .byte $4d, $4f, $52, $49, $41, $38, $2e, $49, $44 // "MORIA8.ID"
    .byte $2c, $53, $2c, $57                    // ",S,W"
.label hal_storage_marker_write_name_len = * - hal_storage_marker_write_name

hal_storage_marker_scratch_name:
    .byte $53, $30, $3a                         // "S0:"
    .byte $4d, $4f, $52, $49, $41, $38, $2e, $49, $44 // "MORIA8.ID"
.label hal_storage_marker_scratch_name_len = * - hal_storage_marker_scratch_name
#endif

hal_storage_save_write_name:
    .byte $40, $30, $3a                         // "@0:"
    .byte $54, $48, $45, $2e, $47, $41, $4d, $45 // "THE.GAME"
    .byte $2c, $53, $2c, $57                    // ",S,W"
.label hal_storage_save_write_name_len = * - hal_storage_save_write_name
    .byte $57                                   // spare slot suffix byte ("THE.GAME2")
.label hal_storage_save_probe_name = hal_storage_save_write_name + 1
.label hal_storage_save_probe_name_len = hal_storage_save_write_name_len - 1

hal_storage_save_read_name:
    .byte $30, $3a                              // "0:"
    .byte $54, $48, $45, $2e, $47, $41, $4d, $45 // "THE.GAME"
    .byte $2c, $53, $2c, $52                    // ",S,R"
.label hal_storage_save_read_name_len = * - hal_storage_save_read_name
    .byte $52                                   // spare slot suffix byte

hal_storage_score_read_name:
    .byte $30, $3a                              // "0:"
    .byte $56, $43, $2e, $48, $41, $4c, $4c, $2e, $46, $41, $4d, $45 // "VC.HALL.FAME"
    .byte $2c, $53, $2c, $52                    // ",S,R"
.label hal_storage_score_read_name_len = * - hal_storage_score_read_name

hal_storage_score_write_name:
    .byte $40, $30, $3a                         // "@0:"
    .byte $56, $43, $2e, $48, $41, $4c, $4c, $2e, $46, $41, $4d, $45 // "VC.HALL.FAME"
    .byte $2c, $53, $2c, $57                    // ",S,W"
.label hal_storage_score_write_name_len = * - hal_storage_score_write_name

hal_storage_score_scratch_name:
    .byte $53, $30, $3a                         // "S0:"
    .byte $56, $43, $2e, $48, $41, $4c, $4c, $2e, $46, $41, $4d, $45 // "VC.HALL.FAME"
.label hal_storage_score_scratch_name_len = * - hal_storage_score_scratch_name
.segment VicBlk3Main
