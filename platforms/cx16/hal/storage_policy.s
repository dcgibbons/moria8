#importonce
// Commander X16 platform-owned storage policy: logical file numbers and
// secondary addresses for CX16 KERNAL / CMDR-DOS host-FS and SD card access.
// Save-format versions match the Commodore and Apple IIe ports.

.const hal_storage_save_file_num = 2
.const hal_storage_check_file_num = 3
.const hal_storage_save_sec_write = 1
.const hal_storage_save_sec_read = 0
.const hal_storage_check_sec_read = 0
.const hal_storage_cmd_channel = 15
.const hal_storage_marker_file_num = 6
.const hal_storage_marker_sec_read = 0
.const hal_storage_marker_sec_write = 1
.const hal_storage_program_file_num = 7
.const hal_storage_disk_setup_supports_other_drive = 0
.const hal_storage_disk_setup_detail_command_status = 0
.const hal_storage_disk_setup_detail_dos_drive = 0
.const hal_storage_disk_setup_detail_status_phase = 0
.const hal_storage_disk_setup_marker_write_status_required = 0
.const hal_storage_disk_setup_done_value = 1
.const hal_storage_disk_setup_commit_sets_ui_ok = 0
// $23 (Save Format V3): normalized 8-byte "M8SV" header + schema validation.
.const hal_storage_save_version = $23
.const hal_storage_platform_id = 5
.const hal_storage_layout_id = 2

#define HAL_STORAGE_MARKER_PRESENT_DIRECT
#define HAL_STORAGE_SAVE_CONFIRM_OVERWRITE_PROBE
#define HAL_STORAGE_FRIENDLY_STATUS_MESSAGES
#define HAL_STORAGE_STREAM_STATUS_HELPERS
#define HAL_STORAGE_RETURN_LOCAL_STATUS
#define HAL_STORAGE_SAVE_BLOCK_MODE_HOOK
// The map lives in RAM Banks 1-2: excluded from the generic save-block table
// and streamed by the platform map helpers (save_stream.s).
#define HAL_STORAGE_MAP_BANKED
#define HAL_STORAGE_NO_UNIT_TEST_STUBS
// All 21 RAM banks are preloaded on both SD/HostFS and cartridge builds
// (disk_prompt_save/disk_prompt_game are no-ops in platforms/cx16/main.s).
#define HAL_STORAGE_PROGRAM_MEDIA_ALWAYS_AVAILABLE

#if CX16_CARTRIDGE
#define HAL_STORAGE_ASSET_LOAD_INFALLIBLE
#else
#define HAL_STORAGE_LEGAL_BURST_READ
#endif
