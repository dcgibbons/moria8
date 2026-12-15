#importonce
// VIC-20 UltiMem Cartridge + optional IEC .d64 storage HAL policy.

.const hal_storage_save_file_num = 2
.const hal_storage_check_file_num = 3
.const hal_storage_save_sec_write = 2
.const hal_storage_save_sec_read = 2
.const hal_storage_check_sec_read = hal_storage_save_sec_read
.const hal_storage_cmd_channel = 15
#define HAL_STORAGE_SAVE_PROBE_ASKS_DRIVE
#define HAL_STORAGE_SCORE_PROBES_FILE
.const hal_storage_marker_file_num = 6
.const hal_storage_marker_sec_read = 2
.const hal_storage_marker_sec_write = 2
.const hal_storage_program_file_num = 7
.const hal_storage_disk_setup_supports_other_drive = 1
.const hal_storage_disk_setup_detail_command_status = 0
.const hal_storage_disk_setup_detail_dos_drive = 0
.const hal_storage_disk_setup_detail_status_phase = 0
.const hal_storage_disk_setup_marker_write_status_required = 1
.const hal_storage_disk_setup_done_value = 2
.const hal_storage_disk_setup_commit_sets_ui_ok = 0
// $23 (Save Format V3): normalized 8-byte "M8SV" header + schema validation.
.const hal_storage_save_version = $23
.const hal_storage_platform_id = 10
.const hal_storage_layout_id = 1

#define HAL_STORAGE_RETURN_LOCAL_STATUS
#define HAL_STORAGE_SAVE_CHECKS_DOS_STATUS
#define HAL_STORAGE_FRIENDLY_STATUS_MESSAGES
#define HAL_STORAGE_COMMAND_STATUS_FROM_ERROR_DIAG
#define HAL_STORAGE_STREAM_STATUS_HELPERS
#define HAL_STORAGE_CLOSE_SAVE_FILE_BEFORE_LOAD
#define HAL_STORAGE_RECALL_CUSTOM
#define HAL_STORAGE_PROGRAM_MEDIA_ALWAYS_AVAILABLE
