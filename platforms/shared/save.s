#importonce
// save.s — Save/Load game system
//
// Module ownership:
//   owner:
//     !SAVE_IN_STORAGE_OVERLAY: resident/banked main on C64/Plus4/C128/Atari8;
//       StorageOverlay on Apple II / CX16 / BBC Master.
//     SAVE_IN_STORAGE_OVERLAY: StorageOverlay (`ovl.storage`) for the save/load
//       engine (`save_game_impl`, `load_game_impl`), with persistent state kept
//       in `:SaveStateResidentSegment()` and external probe/slot helpers kept in
//       `:SaveProbeResidentSegment()`.
//   lifetime:
//     !SAVE_IN_STORAGE_OVERLAY: permanent resident (or StorageOverlay on A2/CX16/BBC).
//     SAVE_IN_STORAGE_OVERLAY: transient StorageOverlay on save/load; state &
//       probe segments stay permanently resident.
//   callers:
//     - !SAVE_IN_STORAGE_OVERLAY: `save_game`, `load_game` directly.
//     - SAVE_IN_STORAGE_OVERLAY: port resident `save_game` / `load_game`
//       trampolines load `OVL_STORAGE`, call `save_game_impl` / `load_game_impl`,
//       and restore the caller overlay/bank on return.
//     - Always resident when SAVE_IN_STORAGE_OVERLAY: `save_block_lo`..`rle_lit_buf`
//       (`save_active_*_name_len`), `save_magic`, `storage_status.s`,
//       `c64_restore_vic_bank0_after_serial`, `save_version_supported`,
//       `save_file_exists`, `storage_file_exists`, `save_restore_channels`.
//
// Writes all game state to a sequential file on 1541 disk via KERNAL I/O.
// Load restores state without consuming the savefile.
// Uses 16-bit additive complement checksum for integrity.
// Map data is written raw (`MAP_SIZE` bytes). RLE compressor is kept for tests only.
//
// KERNAL calls: SETNAM($FFBD), SETLFS($FFBA), OPEN($FFC0), CLOSE($FFC3),
//   CHKOUT($FFC9), CHKIN($FFC6), CLRCHN($FFCC), CHROUT($FFD2),
//   CHRIN($FFCF), READST($FFB7)

#if !SAVE_STATE_SEGMENT_CUSTOM
.macro SaveStateResidentSegment() {}
.macro SaveStateRestoreSegment() {}
#endif
#if !SAVE_PROBE_SEGMENT_CUSTOM
.macro SaveProbeResidentSegment() {}
.macro SaveProbeRestoreSegment() {}
#endif

// ============================================================
// Constants
// ============================================================
.const SAVE_MAGIC_SIZE  = 8
.const SAVE_VERSION     = hal_storage_save_version
.const SAVE_VERSION_V2  = $22
.const SAVE_V2_MAX_MONSTERS = 32
.const SAVE_PLATFORM_ID = hal_storage_platform_id
.const SAVE_LAYOUT_ID   = hal_storage_layout_id
.assert "Save Format V3 version is $23", SAVE_VERSION, $23
.const LOAD_RESULT_OK        = 0
.const LOAD_RESULT_NOTFOUND  = 1
.const LOAD_RESULT_CORRUPT   = 2
.const LOAD_RESULT_IOERR     = 3
.const LOAD_RESULT_UNSUPPORTED = 4

// ZP game state range to save ($40–$5f = 32 bytes)
// Coverage: player struct fields ($2B-$3F) saved via player_sync_from_zp.
//   ZP $40-$5F saved directly (turn counter, effect timers, game flags).
//   ZP $1A-$1D saved directly (RNG state).
// NOT saved (intentionally):
//   $13-$19: zp_ui_dirty/zp_msg_flags — reset by msg_init/status_draw on load.
//   $60-$8F: viewport/sound/combat scratch — recalculated or transient.
.const ZP_STATE_START = $40
.const ZP_STATE_SIZE  = 32      // $40–$5f inclusive

// RNG state ($1a–$1d = 4 bytes)
.const ZP_RNG_START   = $1a
.const ZP_RNG_SIZE    = 4

// RLE packet encoding
.const RLE_LITERAL_MAX = 128    // Max literal run length
.const RLE_REPEAT_MIN  = 3     // Minimum repeat run
.const RLE_REPEAT_MAX  = 130    // Max repeat run length

.const SAVE_SETNAM = hal_storage_setnam
.const SAVE_SETLFS = hal_storage_setlfs
.const SAVE_OPEN   = hal_storage_open
.const SAVE_CLOSE  = hal_storage_close
.const SAVE_CHKOUT = hal_storage_chkout
.const SAVE_CHKIN  = hal_storage_chkin
.const SAVE_CLRCHN = hal_storage_clrchn
.const SAVE_CHROUT = hal_storage_chrout
.const SAVE_CHRIN  = hal_storage_chrin
.const SAVE_READST = hal_storage_readst

#if HAL_STORAGE_STREAM_CHUNKED
.const SAVE_IO_CHUNK_SIZE = 128
#endif

#import "save_slot_policy.s"

.const SAVE_SLOT_COUNT = 4
#if HAL_STORAGE_SAVE_SLOT_ASCII_CHARS
.const SAVE_SLOT_CHAR_A = $41
.const SAVE_SLOT_CHAR_C = $43
.const SAVE_SLOT_CHAR_D = $44
.const SAVE_SLOT_CHAR_S = $53
.const SAVE_SLOT_CHAR_E = $45
.const SAVE_SLOT_CHAR_L = $4c
.const SAVE_SLOT_CHAR_M = $4d
.const SAVE_SLOT_CHAR_O = $4f
.const SAVE_SLOT_CHAR_P = $50
.const SAVE_SLOT_CHAR_T = $54
.const SAVE_SLOT_CHAR_V = $56
.const SAVE_SLOT_CHAR_Y = $59
#else
.const SAVE_SLOT_CHAR_A = $01
.const SAVE_SLOT_CHAR_C = $03
.const SAVE_SLOT_CHAR_D = $04
.const SAVE_SLOT_CHAR_S = $13
.const SAVE_SLOT_CHAR_E = $05
.const SAVE_SLOT_CHAR_L = $0c
.const SAVE_SLOT_CHAR_M = $0d
.const SAVE_SLOT_CHAR_O = $0f
.const SAVE_SLOT_CHAR_P = $10
.const SAVE_SLOT_CHAR_T = $14
.const SAVE_SLOT_CHAR_V = $16
.const SAVE_SLOT_CHAR_Y = $19
#endif
.const SAVE_SLOT_TITLE_ROW = 9
.const SAVE_SLOT_FIRST_ROW = 11
.const SAVE_SLOT_SELECT_ROW = 16
.const SAVE_SLOT_TITLE_COL = (SCREEN_COLS - 11) / 2
.const SAVE_SLOT_LINE_COL = (SCREEN_COLS - 20) / 2
.const SAVE_SLOT_PROMPT_COL = (SCREEN_COLS - 15) / 2
.const SAVE_SLOT_NAME_LEN = 16

// ============================================================
// Scratch variables (before code so BRK is last in tests)
// ============================================================
#if SAVE_IN_STORAGE_OVERLAY
    :SaveStateResidentSegment()
#endif
save_block_lo:  .byte 0         // Source address lo for save_write_block
save_block_hi:  .byte 0         // Source address hi
save_count_lo:  .byte 0         // Byte count lo
save_count_hi:  .byte 0         // Byte count hi
save_cksum_lo:  .byte 0         // Running checksum lo
save_cksum_hi:  .byte 0         // Running checksum hi
save_magic_buf: .fill SAVE_MAGIC_SIZE, 0  // Load-time header scratch
#if SAVE_TEST_RLE
rle_size_lo:    .byte 0         // Compressed map size lo
rle_size_hi:    .byte 0         // Compressed map size hi
rle_run_byte:   .byte 0         // Current run byte value
rle_run_len:    .byte 0         // Current run length
rle_lit_len:    .byte 0         // Literal buffer length
#endif
save_io_error:  .byte 0         // I/O error flag
load_result:    .byte LOAD_RESULT_IOERR
#if !SAVE_SLOT_INDEX_EXTERNAL
save_slot_index: .byte $ff       // $ff until a slot is selected; then 0-3
#endif
#if PLUS4_TEST_SCRIPTED_LOAD_RESUME_PRODUCT || PLUS4_TEST_SCRIPTED_SAVE_WRITE_PRODUCT
plus4_test_file_cksum_lo: .byte 0
plus4_test_file_cksum_hi: .byte 0
plus4_test_read_count_lo: .byte 0
plus4_test_read_count_hi: .byte 0
#endif
#if HAL_STORAGE_STREAM_CHUNKED
save_chunk_len: .byte 0
save_chunk_idx: .byte 0
save_chunk_status: .byte 0
save_stage_buf:
    .fill SAVE_IO_CHUNK_SIZE, 0
save_stage_buf_end:
#endif
#if SAVE_TEST_RLE
rle_work_lo:    .byte <CREATURE_BASE  // RLE workspace pointer lo (default CREATURE_BASE)
rle_work_hi:    .byte >CREATURE_BASE  // RLE workspace pointer hi

// Literal buffer for RLE (max 128 bytes)
rle_lit_buf:    .fill 128, 0
#endif
#if SAVE_IN_STORAGE_OVERLAY
save_active_read_name_len:  .byte hal_storage_save_read_name_len
save_active_write_name_len: .byte hal_storage_save_write_name_len
save_active_probe_name_len: .byte hal_storage_save_probe_name_len
    :SaveStateRestoreSegment()
    :SaveProbeResidentSegment()
#endif

save_magic:
    .byte $4d, $38, $53, $56                      // "M8SV"
    .byte SAVE_PLATFORM_ID, SAVE_LAYOUT_ID
    .byte MAX_MONSTERS
    .byte SAVE_VERSION                          // Version byte ($23)
.assert "Magic is 8 bytes", * - save_magic, SAVE_MAGIC_SIZE

#import "storage_status.s"
#if SAVE_IN_STORAGE_OVERLAY
    :SaveProbeRestoreSegment()
#endif

save_magic_v2:
.if (SAVE_PLATFORM_ID == 3) {
    .byte $4d, $4f, $52, $49, $41, $2b, $34, SAVE_VERSION_V2  // "MORIA+4" + $22
} else {
    .byte $4d, $4f, $52, $49, $41, $30, $31, SAVE_VERSION_V2  // "MORIA01" + $22
}
.assert "Legacy V2 magic is 8 bytes", * - save_magic_v2, SAVE_MAGIC_SIZE

// save_check_header — Validate 8-byte header in save_magic_buf[0..7].
// Accepts exact V3 ("M8SV" + platform + layout + max_monsters + $23) or
// legacy V2 ("MORIA01" + $22, or "MORIA+4" + $22 on Plus/4).
// Output: A = 0 (Z=1) OK; A = LOAD_RESULT_UNSUPPORTED or LOAD_RESULT_CORRUPT (Z=0).
save_check_header:
    ldx #0
!sch_v3:
    lda save_magic_buf,x
    cmp save_magic,x
    bne !sch_v3_diff+
    inx
    cpx #SAVE_MAGIC_SIZE
    bcc !sch_v3-
    lda #0
    rts
!sch_v3_diff:
    cpx #4
    bcs !sch_unsup+
    ldx #0
!sch_v2:
    lda save_magic_buf,x
    cmp save_magic_v2,x
    bne !sch_v2_diff+
    inx
    cpx #SAVE_MAGIC_SIZE
    bcc !sch_v2-
    lda #0
    rts
!sch_v2_diff:
    cpx #SAVE_MAGIC_SIZE - 1
    bcs !sch_unsup+
    lda #LOAD_RESULT_CORRUPT
    rts
!sch_unsup:
    lda #LOAD_RESULT_UNSUPPORTED
    rts

#if HAL_STORAGE_STREAM_STATUS_HELPERS || STORAGE_STREAM_STATUS_HELPER
// save_stream_status
// Output: A = HAL_STORAGE_STATUS_* for the most recent save-record stream.
save_stream_status:
    lda save_io_error
    beq !ok+
    lda #HAL_STORAGE_STATUS_UNKNOWN
    rts
!ok:
    lda #HAL_STORAGE_STATUS_OK
    rts

// load_stream_status
// Output: A = HAL_STORAGE_STATUS_* for the most recent load-record stream.
load_stream_status:
    lda load_result
    cmp #LOAD_RESULT_OK
    bne !not_ok+
    lda #HAL_STORAGE_STATUS_OK
    rts
!not_ok:
    cmp #LOAD_RESULT_NOTFOUND
    bne !unsupported+
    lda #HAL_STORAGE_STATUS_NOT_FOUND
    rts
!unsupported:
    cmp #LOAD_RESULT_UNSUPPORTED
    bne !unknown+
    lda #HAL_STORAGE_STATUS_UNSUPPORTED
    rts
!unknown:
    lda #HAL_STORAGE_STATUS_UNKNOWN
    rts

// save_stream_status_message
// Input: A = HAL_STORAGE_STATUS_*.
// Output: X = HSTR_* message id for the save stream failure.
save_stream_status_message:
    ldx #HSTR_SAVE_IOERR
    rts

// load_stream_status_message
// Input: A = HAL_STORAGE_STATUS_*.
// Output: X = HSTR_* message id for the load stream failure.
load_stream_status_message:
    cmp #HAL_STORAGE_STATUS_NOT_FOUND
    bne !unsupported+
    ldx #HSTR_SAVE_NOTFOUND
    rts
!unsupported:
    cmp #HAL_STORAGE_STATUS_UNSUPPORTED
    bne !ioerr+
    ldx #HSTR_SAVE_UNSUPPORTED
    rts
!ioerr:
    ldx #HSTR_SAVE_IOERR
    rts
#endif

#if HAL_STORAGE_SAVE_CHECKS_DOS_STATUS
// A = HAL_STORAGE_STATUS_* for the drive's answer to hal_storage_read_command_status.
.macro SaveDriveStatus() {
#if HAL_STORAGE_COMMAND_STATUS_FROM_DISK_DIAG || HAL_STORAGE_COMMAND_STATUS_FROM_ERROR_DIAG
    jsr hal_storage_command_status
#elif HAL_STORAGE_COMMAND_STATUS_FROM_DOS_CODE
    jsr hal_storage_dos_code_status
#else
    lda disk_status             // 0 = DOS status 00/01
#endif
}

// save_query_drive_status
// Queries save_device's CBM DOS command channel and returns A = HAL_STORAGE_STATUS_*
// (Z set iff HAL_STORAGE_STATUS_OK). On Plus/4 (HAL_STORAGE_APPEND_DISK_DETAIL),
// preserves any non-zero stream READST in disk_error_readst for fallback detail.
save_query_drive_status:
#if HAL_STORAGE_APPEND_DISK_DETAIL
    lda disk_error_readst       // preserve stream failure READST for fallback detail
    pha
#endif
    jsr hal_storage_read_command_status
#if HAL_STORAGE_APPEND_DISK_DETAIL
    pla
    beq !sqds_keep_readst+      // prior stream READST was 0; keep any READST set by command-channel read
    sta disk_error_readst
!sqds_keep_readst:
#endif
    :SaveDriveStatus()          // ends loading A: Z = OK
    rts
#endif

#if HAL_STORAGE_APPEND_DISK_DETAIL
// save_record_error_phase
// Input: A = stream READST or KERNAL error code, X = DISK_ERR_* phase byte.
save_record_error_phase:
    pha
    txa
    jsr disk_error_set_phase
    pla
    sta disk_error_readst
    rts
#endif

#if HAL_STORAGE_FRIENDLY_STATUS_MESSAGES
// save_print_storage_status
// Input: A = HAL_STORAGE_STATUS_*.
// Prints a friendly direct storage-status message when the semantic status is
// known; otherwise prints the existing compressed generic disk error.
save_print_storage_status:
    // Compressed like the other save messages: the C64 had no room for them
    // as plain text.
    ldx #HSTR_SAVE_WRITE_PROTECTED
    cmp #HAL_STORAGE_STATUS_WRITE_PROTECTED
    beq !print+
    ldx #HSTR_SAVE_DISK_FULL
    cmp #HAL_STORAGE_STATUS_DISK_FULL
    beq !print+
    ldx #HSTR_SAVE_NOT_READY
    cmp #HAL_STORAGE_STATUS_DEVICE_NOT_READY
    beq !print+
    ldx #HSTR_SAVE_IOERR
    jsr huff_print_msg
#if HAL_STORAGE_APPEND_DISK_DETAIL
    jsr save_append_disk_detail_plus4
#endif
    rts
!print:
    jmp huff_print_msg
#endif

// ============================================================
// Macros for concise block I/O
// ============================================================

.macro save_block(addr, size) {
    lda #<addr
    sta save_block_lo
    lda #>addr
    sta save_block_hi
    lda #<size
    sta save_count_lo
    lda #>size
    sta save_count_hi
    jsr save_write_block
}

.macro load_block(addr, size) {
    lda #<addr
    sta zp_ptr0
    lda #>addr
    sta zp_ptr0_hi
    lda #<size
    sta save_count_lo
    lda #>size
    sta save_count_hi
    jsr load_read_block
}

.macro save_block_desc(addr, size) {
    .word addr
    .word size
}

.const SAVE_BLOCK_DESC_SIZE = 4

save_block_table_pre_inventory:
    :save_block_desc(player_data, PL_STRUCT_SIZE)
    :save_block_desc(player_background, 160)
    :save_block_desc(ZP_STATE_START, ZP_STATE_SIZE)
    :save_block_desc(eff_fear_timer, 1)
    :save_block_desc(ZP_RNG_START, ZP_RNG_SIZE)
    // Inventory/equipment: the 8 inventory arrays as one contiguous block
    // (`8 * TOTAL_INV_SLOTS`). Kept as the final entry so callers can inspect
    // or adjust inventory blocks independently if needed.
save_block_desc_inventory:
    :save_block_desc(inv_item_id, 8 * TOTAL_INV_SLOTS)
save_block_table_pre_inventory_end:

save_block_table_post_known:
    :save_block_desc(potion_shuffle, FLAVOUR_COUNT)
    // The eight store arrays as one block (`8 * STORE_TOTAL_SLOTS`, including
    // `si_meta_hi` immediately after `si_meta` in store_inventory_data.s).
    :save_block_desc(si_item_id, 8 * STORE_TOTAL_SLOTS)
    :save_block_desc(stairs_up_x, 7)
    :save_block_desc(room_count, 1)
    :save_block_desc(room_x, MAX_ROOMS * 6)
    :save_block_desc(trap_count, 1 + (MAX_TRAPS * 3))
save_block_desc_monsters:
    :save_block_desc(monster_table, MAX_MONSTERS * MONSTER_ENTRY_SIZE)
save_block_table_post_known_end:

// Door-state and dungeon creature-species block (written & read unconditionally
// in V2).
save_block_table_door_state:
    :save_block_desc(door_state_count, 1 + (MAX_DOOR_STATES * 3))
#if HAL_PLATFORM_MONSTER_CATALOG
    // The species in each dungeon creature slot (monster_catalog.s).
    :save_block_desc(cat_slot_id_lo, cat_slot_id_end - cat_slot_id_lo)
#endif
save_block_table_door_state_end:

save_block_table_post_floor:
#if !HAL_STORAGE_RECALL_CUSTOM
    :save_block_desc(recall_data_start, RECALL_DATA_SIZE)
#endif
#if !HAL_STORAGE_MAP_BANKED
    :save_block_desc(MAP_BASE, MAP_SIZE)
#endif
save_block_table_post_floor_end:

save_block_table_floor_items_direct:
    :save_block_desc(fi_item_id, MAX_FLOOR_ITEMS)
    :save_block_desc(fi_x, MAX_FLOOR_ITEMS)
    :save_block_desc(fi_y, MAX_FLOOR_ITEMS)
    :save_block_desc(fi_qty, MAX_FLOOR_ITEMS)
    :save_block_desc(fi_meta_hi, MAX_FLOOR_ITEMS)
    :save_block_desc(fi_meta, MAX_FLOOR_ITEMS)
    :save_block_desc(fi_to_hit, MAX_FLOOR_ITEMS)
    :save_block_desc(fi_to_dam, MAX_FLOOR_ITEMS)
    :save_block_desc(fi_to_ac, MAX_FLOOR_ITEMS)
save_block_table_floor_items_direct_end:

.const SAVE_BLOCK_PRE_INVENTORY_COUNT = (save_block_table_pre_inventory_end - save_block_table_pre_inventory) / SAVE_BLOCK_DESC_SIZE
.const SAVE_BLOCK_POST_KNOWN_COUNT = (save_block_table_post_known_end - save_block_table_post_known) / SAVE_BLOCK_DESC_SIZE
.const SAVE_BLOCK_DOOR_STATE_COUNT = (save_block_table_door_state_end - save_block_table_door_state) / SAVE_BLOCK_DESC_SIZE
.const SAVE_BLOCK_POST_FLOOR_COUNT = (save_block_table_post_floor_end - save_block_table_post_floor) / SAVE_BLOCK_DESC_SIZE
.const SAVE_BLOCK_FLOOR_ITEMS_DIRECT_COUNT = (save_block_table_floor_items_direct_end - save_block_table_floor_items_direct) / SAVE_BLOCK_DESC_SIZE
.const SAVE_BLOCK_FLOOR_ITEMS_HEAD_COUNT = 5
.const SAVE_BLOCK_FLOOR_ITEMS_STAT_COUNT = 4
.const SAVE_BLOCK_FLOOR_ITEMS_STAT_TABLE = save_block_table_floor_items_direct + (SAVE_BLOCK_FLOOR_ITEMS_HEAD_COUNT * SAVE_BLOCK_DESC_SIZE)
.assert "Pre-inventory save block table entries are 4 bytes", SAVE_BLOCK_PRE_INVENTORY_COUNT * SAVE_BLOCK_DESC_SIZE, save_block_table_pre_inventory_end - save_block_table_pre_inventory
.assert "Inventory descriptor is the last pre-inventory entry", save_block_table_pre_inventory_end - save_block_desc_inventory, SAVE_BLOCK_DESC_SIZE
.assert "Monster descriptor is the last post-known entry", save_block_table_post_known_end - save_block_desc_monsters, SAVE_BLOCK_DESC_SIZE
.assert "Inventory arrays contiguous in save stream order", inv_qty == inv_item_id + TOTAL_INV_SLOTS && inv_p1 == inv_item_id + 2 * TOTAL_INV_SLOTS && inv_to_hit == inv_item_id + 3 * TOTAL_INV_SLOTS && inv_to_dam == inv_item_id + 4 * TOTAL_INV_SLOTS && inv_to_ac == inv_item_id + 5 * TOTAL_INV_SLOTS && inv_flags == inv_item_id + 6 * TOTAL_INV_SLOTS && inv_ego == inv_item_id + 7 * TOTAL_INV_SLOTS, true
.assert "Inventory array offsets fit the 8-bit load offset", 7 * TOTAL_INV_SLOTS < 256, true
.assert "Post-known save block table entries are 4 bytes", SAVE_BLOCK_POST_KNOWN_COUNT * SAVE_BLOCK_DESC_SIZE, save_block_table_post_known_end - save_block_table_post_known
.assert "The store block covers all eight store arrays", store_inventory_data_end - si_item_id, 8 * STORE_TOTAL_SLOTS
.assert "Store slot count fits 7-bit signed aux loop", STORE_TOTAL_SLOTS <= 128, true
.assert "Item page 1 covers all items through ITEM_TYPE_COUNT", (2 * ITEM_PAGE_SIZE) >= ITEM_TYPE_COUNT, true
.assert "FI_EMPTY is not a valid Page-1 offset", (ITEM_TYPE_COUNT - ITEM_PAGE_SIZE) <= FI_EMPTY, true
.assert "Post-floor save block table entries are 4 bytes", SAVE_BLOCK_POST_FLOOR_COUNT * SAVE_BLOCK_DESC_SIZE, save_block_table_post_floor_end - save_block_table_post_floor
.assert "Floor-item direct save block table entries are 4 bytes", SAVE_BLOCK_FLOOR_ITEMS_DIRECT_COUNT * SAVE_BLOCK_DESC_SIZE, save_block_table_floor_items_direct_end - save_block_table_floor_items_direct
.assert "Stair coordinates and entry direction stay contiguous", level_entry_dir - stairs_up_x + 1, 7
.assert "Room save arrays stay contiguous", room_type - room_x + MAX_ROOMS, MAX_ROOMS * 6
.assert "Trap save arrays stay contiguous", trap_type - trap_count + MAX_TRAPS, 1 + (MAX_TRAPS * 3)
.assert "Door-state save arrays stay contiguous", door_state_val - door_state_count + MAX_DOOR_STATES, 1 + (MAX_DOOR_STATES * 3)
.assert "Floor-item direct save block table count is stable", SAVE_BLOCK_FLOOR_ITEMS_DIRECT_COUNT, SAVE_BLOCK_FLOOR_ITEMS_HEAD_COUNT + SAVE_BLOCK_FLOOR_ITEMS_STAT_COUNT
.assert "Pre-inventory save block table count fits in one page", SAVE_BLOCK_PRE_INVENTORY_COUNT < 64, true
.assert "Post-known save block table count fits in one page", SAVE_BLOCK_POST_KNOWN_COUNT < 64, true
.assert "Post-floor save block table count fits in one page", SAVE_BLOCK_POST_FLOOR_COUNT < 64, true

// ============================================================
// save_game — Top-level save routine
// Syncs ZP→struct, writes all blocks + raw map + checksum, closes
// Clobbers: A, X, Y, all scratch
// ============================================================
#if HAL_STORAGE_SAVE_CONFIRM_OVERWRITE_PROBE
save_confirm_overwrite:
save_confirm_probe_len:
#if SAVE_IN_STORAGE_OVERLAY
    lda save_active_probe_name_len
#else
    lda #hal_storage_save_probe_name_len
#endif
    sta save_count_lo
    lda #<hal_storage_save_probe_name
    sta save_block_lo
    lda #>hal_storage_save_probe_name
    sta save_block_hi
    jsr save_file_exists
    bcc !save_confirm_done+
    ldx #HSTR_SAVE_OVERWRITE
    jsr huff_print_msg
#if PLUS4_TEST_SCRIPTED_SAVE_WRITE_PRODUCT
plus4_test_save_overwrite_prompt:
#endif
#if HAL_STORAGE_RETURN_DIRECT
    jsr input_prepare_followup_key
#endif
!save_confirm_loop:
    jsr hal_input_get_key
    cmp #$59                // Y
    beq !save_confirm_yes+
    cmp #$4e                // N
    beq !save_confirm_no+
    bne !save_confirm_loop-
!save_confirm_yes:
save_confirm_write_len:
#if SAVE_IN_STORAGE_OVERLAY
    lda save_active_write_name_len
#else
    lda #hal_storage_save_write_name_len
#endif
    sta save_count_lo
    lda #<hal_storage_save_write_name
    sta save_block_lo
    lda #>hal_storage_save_write_name
    sta save_block_hi
!save_confirm_done:
    sec
    rts
!save_confirm_no:
    clc
    rts
#else
save_select_output_name_c64:
    jsr save_file_exists
    bcc !save_select_ok+
    ldx #HSTR_SAVE_OVERWRITE
    jsr huff_print_msg
!save_select_loop:
    jsr hal_input_get_key
    cmp #$59                // Y
    beq !save_select_yes+
    cmp #$4e                // N
    bne !save_select_loop-
    clc
    rts
!save_select_yes:
!save_select_ok:
    sec
    rts
#endif

#if SAVE_IN_STORAGE_OVERLAY
save_game_impl:
#else
save_game:
#endif
#if HAL_STORAGE_MEDIA_STATE_TRACKING
    lda c128_media_state
    cmp #C128_MEDIA_SAVE
    beq !save_media_ok+
#endif
    jsr disk_require_save_media
    bcc !save_media_ok+
    ldx #HSTR_SAVE_NEED_SAVE
    lda disk_setup_done
    beq !save_media_fail+
!save_wrong_media:
#if HAL_STORAGE_MEDIA_STATE_TRACKING
    lda c128_media_state
    cmp #C128_MEDIA_SAVE
    beq !save_media_ok+
    lda c128_media_state
    cmp #C128_MEDIA_PROGRAM
    beq !save_bad_media+
    jsr disk_program_media_present
    bcc !save_bad_media+
#endif
    jsr hal_storage_save_media_status
    cmp #HAL_STORAGE_STATUS_WRONG_MEDIA
    beq !save_bad_media+
#if HAL_STORAGE_SAVE_MEDIA_STATUS_LEGACY
    tax                         // the status, for the message below
    lda save_device
    cmp program_device
    bne !save_legacy_done+
    lda disk_status
    cmp #3
    beq !save_bad_media+
!save_legacy_done:
    txa
#endif
    jmp !save_not_bad_media+
!save_bad_media:
    jsr tramp_disk_prepare_selected
    bcc !save_media_ok+
    jmp save_return_fail
!save_not_bad_media:
#if HAL_STORAGE_FRIENDLY_STATUS_MESSAGES
    jsr save_print_storage_status
    jmp !save_media_after_print+
#else
    ldx #HSTR_SAVE_IOERR
#endif
!save_media_fail:
#if HAL_STORAGE_APPEND_DISK_DETAIL && !HAL_STORAGE_FRIENDLY_STATUS_MESSAGES
    txa
    pha
#endif
    jsr huff_print_msg
#if HAL_STORAGE_APPEND_DISK_DETAIL && !HAL_STORAGE_FRIENDLY_STATUS_MESSAGES
    pla
    tax
    cpx #HSTR_SAVE_IOERR
    bne !save_media_no_detail+
    jsr save_append_disk_detail_plus4
!save_media_no_detail:
#endif
!save_media_after_print:
#if C64_TEST_SCRIPTED_SAVE_MEDIA_FAIL_PRODUCT
c64_test_after_save_media_fail:
#endif
#if PLUS4_TEST_SCRIPTED_SAVE_MEDIA_FAIL_PRODUCT
plus4_test_after_save_media_fail:
#endif
    jsr input_get_modal_dismiss_key
save_return_fail:
#if HAL_STORAGE_CPU_PORT_RESTORE_AFTER_IO
    clc
save_return_c64_with_carry:
    lda #BANK_NO_BASIC
    sta hal_memory_cpu_port
    rts
#else
    clc
    rts
#endif

!save_media_ok:
#if HAL_STORAGE_CPU_PORT_RESTORE_AFTER_IO
    lda #BANK_NO_BASIC
    sta hal_memory_cpu_port
#endif
#if !BYPASS_SLOT_PROMPT
    lda save_slot_index
    bpl !save_slot_ready+
    jsr save_select_slot_prompt
!save_slot_ready:
#endif
#if HAL_STORAGE_SAVE_CONFIRM_OVERWRITE_PROBE
    jsr save_confirm_overwrite
    bcc save_return_fail
#else
    jsr save_select_output_name_c64
    bcc save_return_fail
    jsr SAVE_SETNAM
#endif

    // Show "SAVING GAME..." message
    ldx #HSTR_SAVE_SAVING
    jsr huff_print_msg

    // Sync ZP fields back to player struct
    jsr player_sync_from_zp
    jsr player_search_clear_transient_state

    // Reset checksum
    lda #0
    sta save_cksum_lo
    sta save_cksum_hi
    sta save_io_error
#if PLUS4_TEST_SCRIPTED_LOAD_RESUME_PRODUCT || PLUS4_TEST_SCRIPTED_SAVE_WRITE_PRODUCT
    sta plus4_test_read_count_lo
    sta plus4_test_read_count_hi
#endif
#if HAL_STORAGE_APPEND_DISK_DETAIL
    jsr disk_error_clear
#endif

    // Open file for writing
    // SETNAM
#if HAL_STORAGE_SAVE_CONFIRM_OVERWRITE_PROBE
    lda save_count_lo
    ldx save_block_lo
    ldy save_block_hi
#else
save_open_write_len:
#if SAVE_IN_STORAGE_OVERLAY
    lda save_active_write_name_len
#else
    lda #hal_storage_save_write_name_len
#endif
    ldx #<hal_storage_save_write_name
    ldy #>hal_storage_save_write_name
#endif
    jsr SAVE_SETNAM
    // SETLFS: file#2, device 8/9, secondary 2
    lda #hal_storage_save_file_num
    ldx save_device
    ldy #hal_storage_save_sec_write
    jsr SAVE_SETLFS
    jsr SAVE_OPEN
    bcc !save_open_ok+
#if HAL_STORAGE_APPEND_DISK_DETAIL
    ldx #$a1                    // DISK_ERR_SAVE_OPEN
    jsr save_record_error_phase
#endif
    jmp !save_error+
!save_open_ok:

    // Direct output to file
    ldx #hal_storage_save_file_num
    jsr SAVE_CHKOUT
    bcc !save_chkout_ok+
#if HAL_STORAGE_APPEND_DISK_DETAIL
    ldx #$a2                    // DISK_ERR_SAVE_CHKOUT
    jsr save_record_error_phase
#endif
    jmp !save_error_close+
!save_chkout_ok:

    // --- Write blocks in order ---

    // 1. Magic header (8 bytes)
    :save_block(save_magic, SAVE_MAGIC_SIZE)

    // 2. Regular resident state, then inventory/equipment (last entry).
    lda #<save_block_table_pre_inventory
    sta zp_ptr1
    lda #>save_block_table_pre_inventory
    sta zp_ptr1_hi
    lda #SAVE_BLOCK_PRE_INVENTORY_COUNT
    jsr save_write_block_table

    // 3. Known-item bitset (ID_KNOWN_BYTES).
    jsr save_write_known_items

    // 4. Remaining resident state through monster table.
    lda #<save_block_table_post_known
    sta zp_ptr1
    lda #>save_block_table_post_known
    sta zp_ptr1_hi
    lda #SAVE_BLOCK_POST_KNOWN_COUNT
    jsr save_write_block_table

    // 4b. Door-state and species table.
    jsr save_write_door_state

    // 16. Floor items (serialized with 9-bit paged ID + 6-bit ego metadata)
    jsr save_write_floor_items

    // 16b-17. Recall data plus non-banked map data.
#if HAL_STORAGE_RECALL_CUSTOM
    jsr save_write_recall_custom
#endif
#if !HAL_STORAGE_RECALL_CUSTOM || !HAL_STORAGE_MAP_BANKED
    lda #<save_block_table_post_floor
    sta zp_ptr1
    lda #>save_block_table_post_floor
    sta zp_ptr1_hi
    lda #SAVE_BLOCK_POST_FLOOR_COUNT
    jsr save_write_block_table
#endif
#if HAL_STORAGE_MAP_BANKED
    jsr save_write_map_banked
#endif

    // Check for I/O errors
    lda save_io_error
    beq !save_io_ok+
    jmp !save_error_close+
!save_io_ok:

    // 19. Write checksum (2 bytes, not accumulated)
    lda save_cksum_lo
    jsr save_write_byte_raw
    lda save_cksum_hi
    jsr save_write_byte_raw

    // Close and clean up
    jsr save_restore_channels
    lda #hal_storage_save_file_num
    jsr SAVE_CLOSE
#if HAL_STORAGE_VIC_BANK_RESTORE_AFTER_SERIAL || !HAL_STORAGE_SAVE_CHECKS_DOS_STATUS
#if !HAL_STORAGE_SAVE_CHECKS_DOS_STATUS
    lda save_io_error
    bne !save_error+
#endif
    jsr SAVE_READST
    and #$83
    bne !save_error+
#endif
#if HAL_STORAGE_SAVE_CHECKS_DOS_STATUS
    // CBM DOS reports a write-protected (26) or full (72) disk only on the
    // command channel, never in READST, so a save counts as written only
    // when the drive says so after the close.
    jsr save_query_drive_status // ends loading A: Z = OK
    beq !save_drive_ok+
#if HAL_STORAGE_FRIENDLY_STATUS_MESSAGES
    jsr save_print_storage_status   // A = the drive's HAL_STORAGE_STATUS_*
    jmp !save_error_after_print+
#else
    inc save_io_error
    jmp !save_error+
#endif
!save_drive_ok:
#elif HAL_STORAGE_VIC_BANK_RESTORE_AFTER_SERIAL
    jsr c64_restore_vic_bank0_after_serial
#endif

    // Show success
    ldx #HSTR_SAVE_DONE
    jsr huff_print_msg
#if HAL_STORAGE_CPU_PORT_RESTORE_AFTER_IO
    lda #BANK_NO_BASIC
    sta hal_memory_cpu_port
#endif
    sec
    rts

!save_error_close:
    jsr save_restore_channels
    lda #hal_storage_save_file_num
    jsr SAVE_CLOSE
#if HAL_STORAGE_VIC_BANK_RESTORE_AFTER_SERIAL
    jsr c64_restore_vic_bank0_after_serial
#endif
!save_error:
#if HAL_STORAGE_FRIENDLY_STATUS_MESSAGES
#if HAL_STORAGE_SAVE_CHECKS_DOS_STATUS
    // CBM DOS names a refused write's cause (26 write-protected, 72 full)
    // only on the command channel; the stream knows only that it failed.
    // Anything the drive does not name stays the generic message.
    jsr save_query_drive_status
#else
    jsr hal_storage_save_stream_status
#endif
    jsr save_print_storage_status
#else
    ldx #HSTR_SAVE_IOERR
#if HAL_STORAGE_APPEND_DISK_DETAIL
    txa
    pha
#endif
    jsr huff_print_msg
#if HAL_STORAGE_APPEND_DISK_DETAIL
    pla
    tax
    cpx #HSTR_SAVE_IOERR
    bne !save_error_no_detail+
    jsr save_append_disk_detail_plus4
!save_error_no_detail:
#endif
#endif
!save_error_after_print:
    jsr input_get_modal_dismiss_key
    jmp save_return_fail

// ============================================================
// load_game — Top-level load routine
// Opens file, verifies magic, reads all blocks + raw map,
// verifies checksum, syncs struct→ZP.
// Output: load_result = LOAD_RESULT_* status code.
//         carry set = success, carry clear = failure where preserved by platform exit path.
// Clobbers: A, X, Y, all scratch
// ============================================================

#if SAVE_IN_STORAGE_OVERLAY
load_game_impl:
#else
load_game:
#endif
    lda #LOAD_RESULT_IOERR
    sta load_result
    jsr disk_require_save_media
    bcc !load_media_ok+
    ldx #HSTR_SAVE_NEED_SAVE
    lda disk_setup_done
    beq !load_media_fail+
!load_wrong_media:
#if !HAL_STORAGE_LOAD_PROGRAM_MEDIA_PROBE
    lda save_device
    cmp program_device
    beq !load_program_media+
!load_not_shared_program_device:
#else
    jsr disk_program_media_present
    bcc !load_program_media+
#endif
    jsr hal_storage_save_media_status
    cmp #HAL_STORAGE_STATUS_WRONG_MEDIA
    beq !load_bad_media+
#if HAL_STORAGE_FRIENDLY_STATUS_MESSAGES
    jsr save_print_storage_status
    jmp !load_media_after_print+
#else
    ldx #HSTR_SAVE_IOERR
    jmp !load_media_fail+
#endif
!load_program_media:
    jsr tramp_disk_prepare_selected
    bcc !load_media_ok+
    jmp !load_media_after_print+
!load_bad_media:
#if HAL_STORAGE_LOAD_ALLOW_UNMARKED_SAVE
    jsr disk_kernal_enter
    jsr save_file_exists
    jsr disk_kernal_exit
    bcs !load_media_ok+
#endif
    ldx #HSTR_SAVE_BAD_SAVE
!load_media_fail:
#if PLUS4_TEST_SCRIPTED_LOAD_WRONG_MEDIA_PRODUCT
plus4_test_load_media_fail:
#endif
    jsr huff_print_msg
!load_media_after_print:
    clc
    rts
!load_media_ok:
#if HAL_STORAGE_CPU_PORT_RESTORE_AFTER_IO
    lda #BANK_NO_BASIC
    sta hal_memory_cpu_port
#endif

    // Show "LOADING GAME..." message
    ldx #HSTR_SAVE_LOADING
    jsr huff_print_msg

    // Reset checksum
    lda #0
    sta save_cksum_lo
    sta save_cksum_hi
    sta save_io_error
#if HAL_STORAGE_APPEND_DISK_DETAIL
    jsr disk_error_clear
#endif

#if HAL_STORAGE_CLOSE_SAVE_FILE_BEFORE_LOAD
    jsr SAVE_CLRCHN
    lda #hal_storage_save_file_num
    jsr SAVE_CLOSE
#endif

    // Open save file for sequential read via CHKIN/CHRIN
#if HAL_STORAGE_SAVE_CHECKS_DOS_STATUS
    lda #3
    sta zp_temp2
!load_open_retry:
    jsr hal_storage_open_cmd_channel
#endif
load_open_read_len:
#if SAVE_IN_STORAGE_OVERLAY
    lda save_active_read_name_len
#else
    lda #hal_storage_save_read_name_len
#endif
    ldx #<hal_storage_save_read_name
    ldy #>hal_storage_save_read_name
    jsr SAVE_SETNAM
    lda #hal_storage_save_file_num
    ldx save_device
    ldy #hal_storage_save_sec_read
    jsr SAVE_SETLFS
    jsr SAVE_OPEN
    bcc !load_open_ok+
    // OPEN failed — file not found is the most common cause, but drive errors
    // (74 not ready, device not present) are classified on the command channel.
#if HAL_STORAGE_APPEND_DISK_DETAIL
    ldx #$b1                    // DISK_ERR_LOAD_OPEN
    jsr save_record_error_phase
#endif
#if HAL_STORAGE_VIC_BANK_RESTORE_AFTER_SERIAL
    jsr c64_restore_vic_bank0_after_serial
#endif
#if HAL_STORAGE_SAVE_CHECKS_DOS_STATUS
    jsr hal_storage_close_cmd_channel
#endif
    jmp !load_notfound+
!load_open_ok:
#if HAL_STORAGE_READST_AFTER_LOAD_OPEN
    jsr SAVE_READST
#if HAL_STORAGE_MASK_CHRIN_WRITE_TIMEOUT_STATUS
    and #$fe
#endif
    beq !load_open_status_ok+
#if HAL_STORAGE_APPEND_DISK_DETAIL
    ldx #$b1                    // DISK_ERR_LOAD_OPEN
    jsr save_record_error_phase
#endif
    jmp !load_close_notfound+
!load_open_status_ok:
#endif
#if HAL_STORAGE_SAVE_CHECKS_DOS_STATUS
    // Ask the drive on the already-open command channel BEFORE CHKIN:
    // on a file the drive refused (62 FILE NOT FOUND, 74 NOT READY), CHKIN
    // can wait forever in the KERNAL's talker turnaround. Keep channel 15
    // open while reading the file, because closing 15 closes all files on a 1541.
    jsr hal_storage_read_open_cmd_status
    lda hal_storage_status_lost
    beq !load_dos_answered+
    jsr load_close_file_restore
    dec zp_temp2
    bne !load_open_retry-
    lda #HAL_STORAGE_STATUS_UNKNOWN
    jmp !load_fail_status+
!load_dos_answered:
    :SaveDriveStatus()          // A = HAL_STORAGE_STATUS_* (0 = OK)
    beq !load_dos_ok+
    pha
    jsr load_close_file_restore
    pla
    cmp #HAL_STORAGE_STATUS_NOT_FOUND
    bne !load_not_found_fail+
    jmp !load_notfound_msg+
!load_not_found_fail:
    jmp !load_fail_status+
!load_dos_ok:
#endif
    ldx #hal_storage_save_file_num
    jsr SAVE_CHKIN
    bcc !load_chkin_ok+
    // CHKIN failed — close and bail
#if HAL_STORAGE_APPEND_DISK_DETAIL
    ldx #$b2                    // DISK_ERR_LOAD_CHKIN
    jsr save_record_error_phase
#endif
    jsr load_close_file_restore
    jmp !load_fail+
!load_chkin_ok:

    // --- Read and verify magic header ---
    // Read 8 bytes to temp area and compare
    :load_block(save_magic_buf, SAVE_MAGIC_SIZE)
#if PLUS4_TEST_SCRIPTED_LOAD_RESUME_PRODUCT || PLUS4_TEST_SCRIPTED_SAVE_WRITE_PRODUCT
plus4_test_after_load_magic:
#endif
    // Check STATUS after reading magic: file-not-found on 1541 causes OPEN to
    // succeed but first CHRINs return immediate EOF/timeout (STATUS = $42).
    // Any non-zero STATUS this early means the file doesn't exist or the drive
    // failed (classified via command channel under HAL_STORAGE_SAVE_CHECKS_DOS_STATUS).
    jsr SAVE_READST
#if HAL_STORAGE_MASK_CHRIN_WRITE_TIMEOUT_STATUS
    and #$fe                // Plus/4 KERNAL may leave write-timeout bit set after CHRIN
#endif
    beq !load_magic_check+
#if HAL_STORAGE_APPEND_DISK_DETAIL
    ldx #$b3                    // DISK_ERR_LOAD_READ
    jsr save_record_error_phase
#endif
    jmp !load_close_notfound+   // STATUS non-zero → classify missing file vs drive error
!load_magic_check:
    jsr save_check_header
    beq !load_version_ok+
    cmp #LOAD_RESULT_CORRUPT
    bne !load_unsupported_hdr+
    jmp !load_corrupt+
!load_unsupported_hdr:
    jmp !load_unsupported+
!load_version_ok:

    // --- Read all blocks in same order as save ---

    // 2. Regular resident state including inventory/equipment (`8 * TOTAL_INV_SLOTS`).
    lda #<save_block_table_pre_inventory
    sta zp_ptr1
    lda #>save_block_table_pre_inventory
    sta zp_ptr1_hi
    lda #SAVE_BLOCK_PRE_INVENTORY_COUNT
    jsr load_read_block_table
    jsr save_sanitize_inv_ids

    // 3. Known-item bitset (ID_KNOWN_BYTES).
    jsr load_read_known_items

    // 4. Remaining resident state through monster table.
    lda #<save_block_table_post_known
    sta zp_ptr1
    lda #>save_block_table_post_known
    sta zp_ptr1_hi
.if (MAX_MONSTERS > SAVE_V2_MAX_MONSTERS) {
    lda #SAVE_BLOCK_POST_KNOWN_COUNT - 1
    jsr load_read_block_table
    lda save_magic_buf + SAVE_MAGIC_SIZE - 1
    cmp #SAVE_VERSION_V2
    bne !load_mon_v3+
    jsr monster_init_table      // Fill slots 32..MAX_MONSTERS-1 with EMPTY_SLOT ($FF)
    :load_block(monster_table, SAVE_V2_MAX_MONSTERS * MONSTER_ENTRY_SIZE)
    jmp !load_mon_done+
!load_mon_v3:
    :load_block(monster_table, MAX_MONSTERS * MONSTER_ENTRY_SIZE)
!load_mon_done:
} else {
    lda #SAVE_BLOCK_POST_KNOWN_COUNT
    jsr load_read_block_table
}

    // 4b. Door-state and species table.
    jsr load_read_door_state
    jsr save_sanitize_store_ids

    // 16. Floor items
    jsr load_read_floor_items

    // 16b-17. Recall data plus non-banked map data.
#if HAL_STORAGE_RECALL_CUSTOM
    jsr load_read_recall_custom
#endif
#if !HAL_STORAGE_RECALL_CUSTOM || !HAL_STORAGE_MAP_BANKED
    lda #<save_block_table_post_floor
    sta zp_ptr1
    lda #>save_block_table_post_floor
    sta zp_ptr1_hi
    lda #SAVE_BLOCK_POST_FLOOR_COUNT
    jsr load_read_block_table
#endif
#if HAL_STORAGE_MAP_BANKED
    jsr load_read_map_banked
#endif
    lda save_io_error
    beq !load_read_checksum+
    jmp !load_corrupt_nocl+

    // 19. Read stored checksum (2 bytes, NOT accumulated into save_cksum)
!load_read_checksum:
#if HAL_STORAGE_STREAM_CHUNKED
    jsr SAVE_CHRIN        // Stored checksum lo (not accumulated)
    sta zp_temp0
    jsr SAVE_READST
    beq !load_checksum_hi+
    jmp !load_corrupt_nocl+
!load_checksum_hi:
    jsr SAVE_CHRIN        // Stored checksum hi (not accumulated)
    sta zp_temp1
    jsr SAVE_READST
    beq !load_checksum_status_ok+
    cmp #$40                // EOI after final expected byte is valid
    beq !load_checksum_status_ok+
    jmp !load_corrupt_nocl+
!load_checksum_status_ok:
#else
    jsr SAVE_READST
#if HAL_STORAGE_MASK_CHRIN_WRITE_TIMEOUT_STATUS
    sta disk_error_readst
    and #$fe
#endif
    beq !load_checksum_lo+
    jmp !load_corrupt_nocl+
!load_checksum_lo:
    jsr SAVE_CHRIN        // Stored checksum lo (not accumulated)
    sta zp_temp0
#if PLUS4_TEST_SCRIPTED_LOAD_RESUME_PRODUCT || PLUS4_TEST_SCRIPTED_SAVE_WRITE_PRODUCT
    sta plus4_test_file_cksum_lo
#endif
    jsr SAVE_READST
#if HAL_STORAGE_MASK_CHRIN_WRITE_TIMEOUT_STATUS
    sta disk_error_readst
    and #$fe
#endif
    beq !load_checksum_hi+
    jmp !load_corrupt_nocl+
!load_checksum_hi:
    jsr SAVE_CHRIN        // Stored checksum hi (not accumulated)
    sta zp_temp1
#if PLUS4_TEST_SCRIPTED_LOAD_RESUME_PRODUCT || PLUS4_TEST_SCRIPTED_SAVE_WRITE_PRODUCT
    sta plus4_test_file_cksum_hi
#endif
    jsr SAVE_READST
#if HAL_STORAGE_MASK_CHRIN_WRITE_TIMEOUT_STATUS
    sta disk_error_readst
    and #$fe
#endif
    beq !load_checksum_status_ok+
    cmp #$40                // EOI after final expected byte is valid
    beq !load_checksum_status_ok+
    jmp !load_corrupt_nocl+
!load_checksum_status_ok:
#endif

    // Check for I/O errors during read
    lda save_io_error
    beq !load_io_ok+
    jmp !load_corrupt_nocl+
!load_io_ok:

    // Verify checksum
    lda save_cksum_lo
    cmp zp_temp0
    bne !load_cksum_bad+
    lda save_cksum_hi
    cmp zp_temp1
    beq !load_cksum_ok+
!load_cksum_bad:
    jmp !load_corrupt_nocl+
!load_cksum_ok:
#if PLUS4_TEST_SCRIPTED_LOAD_RESUME_PRODUCT || PLUS4_TEST_SCRIPTED_SAVE_WRITE_PRODUCT
plus4_test_load_success:
#endif
#if C128_TEST_SCRIPTED_SINGLE_DRIVE_LOAD_CORRUPT_PRODUCT
c128_test_load_corrupt_unexpected_success:
#endif
    // Close file after successful read
    jsr load_close_file_restore

    // Sync struct → ZP
    jsr player_search_clear_transient_state
    jsr player_sync_to_zp

    // Recount active entities from loaded tables
    jsr recount_monsters
    jsr recount_floor_items
#if ITEM_REFRESH_SAVE_TRAMPOLINE
    // Refresh fixed-known bits only after the save stream and sector buffer close,
    // so overlay trampolines on uncached disk builds (e.g. Atari 800XL) cannot
    // overwrite the open stream buffer mid-load.
    jsr tramp_item_refresh_fixed_known
#endif

    lda #LOAD_RESULT_OK
    sta load_result
#if HAL_STORAGE_RETURN_DIRECT
    sec
    rts
#else
    jmp !load_return_ok+
#endif

!load_corrupt:
!load_corrupt_nocl:
#if PLUS4_TEST_SCRIPTED_LOAD_RESUME_PRODUCT || PLUS4_TEST_SCRIPTED_SAVE_WRITE_PRODUCT
plus4_test_load_corrupt:
#endif
#if C128_TEST_SCRIPTED_SINGLE_DRIVE_LOAD_CORRUPT_PRODUCT
c128_test_load_corrupt_detected:
#endif
    lda #LOAD_RESULT_CORRUPT
    sta load_result
    // Close file (may still be open if corruption detected mid-read)
    jsr load_close_file_restore
    ldx #HSTR_SAVE_CORRUPT
    jsr huff_print_msg
#if HAL_STORAGE_RETURN_DIRECT
    clc
    rts
#else
    jmp !load_return_fail+
#endif

!load_unsupported:
#if PLUS4_TEST_SCRIPTED_LOAD_RESUME_PRODUCT || PLUS4_TEST_SCRIPTED_SAVE_WRITE_PRODUCT
plus4_test_load_unsupported:
#endif
    lda #LOAD_RESULT_UNSUPPORTED
    sta load_result
    jsr load_close_file_restore
#if HAL_STORAGE_STREAM_STATUS_HELPERS
    jsr hal_storage_load_stream_status
    jsr load_stream_status_message
#else
    ldx #HSTR_SAVE_UNSUPPORTED
#endif
    jsr huff_print_msg
#if HAL_STORAGE_RETURN_DIRECT
    clc
    rts
#else
    jmp !load_return_fail+
#endif

!load_close_notfound:
    // File was opened but returned no data — close before showing message
    jsr load_close_file_restore
!load_notfound:
    // OPEN-fail path also jumps here (file was never opened, no close needed)
#if HAL_STORAGE_FRIENDLY_STATUS_MESSAGES && HAL_STORAGE_SAVE_CHECKS_DOS_STATUS
    .assert "OK and NOT_FOUND are < 2", HAL_STORAGE_STATUS_OK == 0 && HAL_STORAGE_STATUS_NOT_FOUND == 1, true
    jsr save_query_drive_status // A = HAL_STORAGE_STATUS_*
    cmp #2                      // OK (0) or NOT_FOUND (1) -> missing save file
    bcs !load_fail_status+      // Drive/device failure -> friendly I/O error
#endif
!load_notfound_msg:
#if PLUS4_TEST_SCRIPTED_LOAD_RESUME_PRODUCT || PLUS4_TEST_SCRIPTED_LOAD_MISSING_SAVE_PRODUCT || PLUS4_TEST_SCRIPTED_SAVE_WRITE_PRODUCT
plus4_test_load_notfound:
#endif
    lda #LOAD_RESULT_NOTFOUND
    sta load_result
#if HAL_STORAGE_STREAM_STATUS_HELPERS
    jsr hal_storage_load_stream_status
    jsr load_stream_status_message
#else
    ldx #HSTR_SAVE_NOTFOUND
#endif
    jsr huff_print_msg
#if HAL_STORAGE_RETURN_DIRECT
    clc
    rts
#else
    jmp !load_return_fail+
#endif

!load_fail:
#if PLUS4_TEST_SCRIPTED_LOAD_RESUME_PRODUCT || PLUS4_TEST_SCRIPTED_SAVE_WRITE_PRODUCT
plus4_test_load_ioerr:
#endif
#if HAL_STORAGE_FRIENDLY_STATUS_MESSAGES && HAL_STORAGE_SAVE_CHECKS_DOS_STATUS
    jsr save_query_drive_status // A = HAL_STORAGE_STATUS_*
!load_fail_status:
    ldx #LOAD_RESULT_IOERR
    stx load_result
    jsr save_print_storage_status
#else
    lda #LOAD_RESULT_IOERR
    sta load_result
#if HAL_STORAGE_STREAM_STATUS_HELPERS
    jsr hal_storage_load_stream_status
    jsr save_print_storage_status
#else
    ldx #HSTR_SAVE_IOERR
    jsr huff_print_msg
#endif
#endif
!load_fail_after_print:
#if HAL_STORAGE_RETURN_DIRECT
    clc
    rts
#else
!load_return_fail:
#if !HAL_STORAGE_RETURN_LOCAL_STATUS
    jmp save_return_fail
!load_return_ok:
    sec
    jmp save_return_c64_with_carry
#else
    clc                     // Failure
    bcc !load_return_done+
!load_return_ok:
    sec                     // Success
!load_return_done:
    rts
#endif
#endif

// ============================================================
// Table-driven regular block I/O
// Input: zp_ptr1/hi = descriptor table, A = descriptor count
// Descriptor: .word address, .word size
// Clobbers: A, X, Y, zp_temp2, zp_ptr0/hi for load
// ============================================================
save_write_block_table:
    sta zp_temp2
    ldy #0
!swbt_loop:
    lda (zp_ptr1),y
    sta save_block_lo
    iny
    lda (zp_ptr1),y
    sta save_block_hi
    iny
    lda (zp_ptr1),y
    sta save_count_lo
    iny
    lda (zp_ptr1),y
    sta save_count_hi
    iny
    tya
    pha
    jsr save_write_block
    pla
    tay
    dec zp_temp2
    bne !swbt_loop-
    rts

load_read_block_table:
    sta zp_temp2
    ldy #0
!lrbt_loop:
    lda (zp_ptr1),y
    sta zp_ptr0
    iny
    lda (zp_ptr1),y
    sta zp_ptr0_hi
    iny
    lda (zp_ptr1),y
    sta save_count_lo
    iny
    lda (zp_ptr1),y
    sta save_count_hi
    iny
    tya
    pha
    jsr load_read_block
    pla
    tay
    dec zp_temp2
    bne !lrbt_loop-
    rts

// ============================================================
// save_write_block — Write N bytes from addr to file with checksum
// Input: save_block_lo/hi = source addr, save_count_lo/hi = byte count
// Clobbers: A, X, Y, zp_ptr0/hi
// ============================================================
load_close_file_restore:
    jsr save_restore_channels
    lda #hal_storage_save_file_num
    jsr SAVE_CLOSE
#if HAL_STORAGE_SAVE_CHECKS_DOS_STATUS
    jsr hal_storage_close_cmd_channel
#endif
#if HAL_STORAGE_VIC_BANK_RESTORE_AFTER_SERIAL
    jsr c64_restore_vic_bank0_after_serial
#endif
    rts

#if HAL_STORAGE_VIC_BANK_RESTORE_AFTER_SERIAL
#if SAVE_IN_STORAGE_OVERLAY
    :SaveProbeResidentSegment()
#endif
c64_restore_vic_bank0_after_serial:
    lda hal_memory_vic_bank_select
    ora #hal_memory_vic_bank0_mask
    sta hal_memory_vic_bank_select
    rts
#if SAVE_IN_STORAGE_OVERLAY
    :SaveProbeRestoreSegment()
#endif
#endif

save_write_block:
#if HAL_STORAGE_STREAM_CHUNKED
    lda save_block_lo
    sta zp_ptr0
    lda save_block_hi
    sta zp_ptr0_hi
!swb_c128_loop:
    lda save_count_lo
    ora save_count_hi
    beq !swb_c128_done+
    jsr save_prepare_chunk_len_c128
    jsr save_stage_from_ptr0_c128
    jsr c128_save_stream_chunk
    jmp !swb_c128_loop-
!swb_c128_done:
    rts
#else
    lda save_block_lo
    sta zp_ptr0
    lda save_block_hi
    sta zp_ptr0_hi
#if HAL_STORAGE_SAVE_BLOCK_MODE_HOOK
    jsr hal_storage_save_block_mode
#endif
    ldy #0
!swb_loop:
    // Check if count == 0
    lda save_count_lo
    ora save_count_hi
    beq !swb_done+
    // Read byte from source
    :SaveByteRead_ptr0_y()
    pha
    // Accumulate checksum
    clc
    adc save_cksum_lo
    sta save_cksum_lo
    bcc !swb_no_carry+
    inc save_cksum_hi
!swb_no_carry:
    // Write byte
    pla
    jsr SAVE_CHROUT
    // Check status
    jsr SAVE_READST
    sta zp_temp0
    and #$03                // Timeout or error bits
    beq !swb_ok+
    inc save_io_error
#if HAL_STORAGE_APPEND_DISK_DETAIL
    lda zp_temp0
    ldx #$a3                    // DISK_ERR_SAVE_WRITE
    jsr save_record_error_phase
#endif
!swb_ok:
    // Advance pointer
    iny
    bne !swb_no_page+
    inc zp_ptr0_hi
!swb_no_page:
    // Decrement count
    lda save_count_lo
    sec
    sbc #1
    sta save_count_lo
    bcs !swb_loop-
    dec save_count_hi
    jmp !swb_loop-
!swb_done:
    rts
#endif

// ============================================================
// save_write_byte — Write single byte (in A) with checksum
// Input: A = byte to write
// Clobbers: flags
// ============================================================
save_write_byte:
    pha
    clc
    adc save_cksum_lo
    sta save_cksum_lo
    bcc !swby_no_carry+
    inc save_cksum_hi
!swby_no_carry:
    pla
save_write_byte_raw:
#if HAL_STORAGE_PRESERVE_X_DURING_BYTE_STREAM
    sta zp_temp0
    txa
    pha
    lda zp_temp0
#endif
    jsr SAVE_CHROUT
    pha
    jsr SAVE_READST
    sta zp_temp0
    and #$03
    beq !swbr_ok+
    inc save_io_error
#if HAL_STORAGE_APPEND_DISK_DETAIL
    lda zp_temp0
    ldx #$a3                    // DISK_ERR_SAVE_WRITE
    jsr save_record_error_phase
#endif
!swbr_ok:
    pla
#if HAL_STORAGE_PRESERVE_X_DURING_BYTE_STREAM
    sta zp_temp0
    pla
    tax
    lda zp_temp0
#endif
    rts

// ============================================================
// save_sanitize_id_table — Corrupt/newer-save hardening for paged 9-bit
// item IDs: any slot that is neither FI_EMPTY (with page bit clear) nor a
// valid catalog ID (< ITEM_TYPE_COUNT) resets lo = FI_EMPTY and hi = 0 so
// catalog table lookups can never run out of bounds.
// Input:  zp_ptr0/hi = slot_lo table, zp_ptr1/hi = meta_hi/ego table,
//         A = slot count (1..255)
// Clobbers: A, Y
// ============================================================
save_sanitize_id_table:
    tay
    beq !ssit_done+
!ssit_loop:
    dey
    lda (zp_ptr1),y
    and #ITEM_PAGE_BIT
    bne !ssit_page1+
    lda (zp_ptr0),y
    cmp #FI_EMPTY
    beq !ssit_next+
    cmp #ITEM_PAGE_SIZE
    bcc !ssit_next+
    bcs !ssit_clear+
!ssit_page1:
    lda (zp_ptr0),y
    cmp #(ITEM_TYPE_COUNT - ITEM_PAGE_SIZE)
    bcc !ssit_next+
!ssit_clear:
    lda #FI_EMPTY
    sta (zp_ptr0),y
    lda #0
    sta (zp_ptr1),y
!ssit_next:
    tya
    bne !ssit_loop-
!ssit_done:
    rts

save_sanitize_inv_ids:
    lda #<inv_item_id
    sta zp_ptr0
    lda #>inv_item_id
    sta zp_ptr0_hi
    lda #<inv_ego
    sta zp_ptr1
    lda #>inv_ego
    sta zp_ptr1_hi
    lda #TOTAL_INV_SLOTS
    jmp save_sanitize_id_table

save_sanitize_floor_ids:
    lda #<fi_item_id
    sta zp_ptr0
    lda #>fi_item_id
    sta zp_ptr0_hi
    lda #<fi_meta_hi
    sta zp_ptr1
    lda #>fi_meta_hi
    sta zp_ptr1_hi
    lda #MAX_FLOOR_ITEMS
    jmp save_sanitize_id_table

// save_sanitize_store_ids — Same paged-ID hardening for the store slot table.
// Platforms with HAL_PLATFORM_AUX_PERSISTENT_DATA (Apple IIe / CX16 / BBC
// Master 128) keep si_item_id/si_meta_hi in aux/banked RAM via AuxReadX.
save_sanitize_store_ids:
#if HAL_PLATFORM_AUX_PERSISTENT_DATA
    ldx #STORE_TOTAL_SLOTS - 1
!sssi_loop:
    :AuxReadX(si_meta_hi)
    and #ITEM_PAGE_BIT
    bne !sssi_page1+
    :AuxReadX(si_item_id)
    cmp #FI_EMPTY
    beq !sssi_next+
    cmp #ITEM_PAGE_SIZE
    bcc !sssi_next+
    bcs !sssi_clear+
!sssi_page1:
    :AuxReadX(si_item_id)
    cmp #(ITEM_TYPE_COUNT - ITEM_PAGE_SIZE)
    bcc !sssi_next+
!sssi_clear:
    lda #FI_EMPTY
    :AuxWriteX(si_item_id)
    lda #0
    :AuxWriteX(si_meta_hi)
!sssi_next:
    dex
    bpl !sssi_loop-
    rts
#else
    lda #<si_item_id
    sta zp_ptr0
    lda #>si_item_id
    sta zp_ptr0_hi
    lda #<si_meta_hi
    sta zp_ptr1
    lda #>si_meta_hi
    sta zp_ptr1_hi
    lda #STORE_TOTAL_SLOTS
    jmp save_sanitize_id_table
#endif

// ============================================================
// save_write_known_items / load_read_known_items
//
// V2 serializes the packed 47-byte `id_known_bits` bitset (`ID_KNOWN_BYTES`)
// covering all 361 catalog IDs (`0..360`). Fixed-description categories are
// defensively refreshed after load via `item_refresh_fixed_known`.
// ============================================================
save_write_known_items:
    :save_block(id_known_bits, ID_KNOWN_BYTES)
    rts

load_read_known_items:
    :load_block(id_known_bits, ID_KNOWN_BYTES)
#if ITEM_REFRESH_SAVE_TRAMPOLINE
    rts
#else
    jmp item_refresh_fixed_known
#endif

// ============================================================
// Door-state and species table (unconditional in V2)
// ============================================================
save_write_door_state:
    lda #<save_block_table_door_state
    sta zp_ptr1
    lda #>save_block_table_door_state
    sta zp_ptr1_hi
    lda #SAVE_BLOCK_DOOR_STATE_COUNT
    jmp save_write_block_table

load_read_door_state:
    lda #0
    sta door_state_count
    lda #<save_block_table_door_state
    sta zp_ptr1
    lda #>save_block_table_door_state
    sta zp_ptr1_hi
    lda #SAVE_BLOCK_DOOR_STATE_COUNT
    jsr load_read_block_table
    lda door_state_count
    cmp #MAX_DOOR_STATES + 1
    bcs !lrds_bad+
    lda room_count
    cmp #MAX_ROOMS + 1
    bcs !lrds_bad+
    lda trap_count
    cmp #MAX_TRAPS + 1
    bcc !lrds_done+
!lrds_bad:
    lda #0
    sta door_state_count         // Reject corrupt counts before runtime readers
    sta room_count
    sta trap_count
    inc save_io_error
!lrds_done:
    rts

// ============================================================
// save_write_floor_items — Serialize floor-item RAM (`MAX_FLOOR_ITEMS`
// slots): HEAD (fi_item_id, fi_x, fi_y, fi_qty, fi_meta_hi), qty_hi, p1,
// raw fi_meta flags, and STAT_TABLE (fi_to_hit, fi_to_dam, fi_to_ac).
// ============================================================
save_write_floor_items:
    lda #<save_block_table_floor_items_direct
    sta zp_ptr1
    lda #>save_block_table_floor_items_direct
    sta zp_ptr1_hi
    lda #SAVE_BLOCK_FLOOR_ITEMS_HEAD_COUNT
    jsr save_write_block_table

    ldx #0
!swfi_qty_hi:
    jsr floor_item_get_qty_hi_x
    jsr save_write_byte
    inx
    cpx #MAX_FLOOR_ITEMS
    bcc !swfi_qty_hi-

    ldx #0
!swfi_p1:
    jsr floor_item_get_p1_x
    jsr save_write_byte
    inx
    cpx #MAX_FLOOR_ITEMS
    bcc !swfi_p1-

!swfi_to_hit_start:
    lda #<SAVE_BLOCK_FLOOR_ITEMS_STAT_TABLE
    sta zp_ptr1
    lda #>SAVE_BLOCK_FLOOR_ITEMS_STAT_TABLE
    sta zp_ptr1_hi
    lda #SAVE_BLOCK_FLOOR_ITEMS_STAT_COUNT
    jsr save_write_block_table
!swfi_done:
    rts

// ============================================================
// load_read_block — Read N bytes from open sequential file to dest (zp_ptr0)
// Accumulates checksum. Advances zp_ptr0.
// Input: zp_ptr0/hi = dest addr, save_count_lo/hi = byte count
// Clobbers: A, X, Y
// ============================================================
load_read_block:
#if HAL_STORAGE_STREAM_CHUNKED
!lrb_c128_loop:
    lda save_io_error
    bne !lrb_c128_done+
    lda save_count_lo
    ora save_count_hi
    beq !lrb_c128_done+
    jsr save_prepare_chunk_len_c128
    jsr c128_load_stream_chunk
    lda save_io_error
    bne !lrb_c128_done+
    jsr load_unstage_to_ptr0_c128
    jmp !lrb_c128_loop-
!lrb_c128_done:
    rts
#else
#if HAL_STORAGE_SAVE_BLOCK_MODE_HOOK
    jsr hal_storage_save_block_mode
#endif
!lrb_loop:
    lda save_io_error
    bne !lrb_done+
    // Check if count == 0
    lda save_count_lo
    ora save_count_hi
    beq !lrb_done+
    // Read byte from file (accumulates checksum)
    jsr load_read_byte
    // Store at destination
    ldy #0
    :SaveByteWrite_ptr0_y()
    // Advance dest pointer
    inc zp_ptr0
    bne !lrb_no_hi+
    inc zp_ptr0_hi
!lrb_no_hi:
    // Decrement count
    lda save_count_lo
    sec
    sbc #1
    sta save_count_lo
    bcs !lrb_loop-
    dec save_count_hi
    jmp !lrb_loop-
!lrb_done:
    rts
#endif

// ============================================================
// load_read_byte — Read single byte from open sequential file with checksum
// Output: A = byte read.
// Clobbers: A, flags
// ============================================================
load_read_byte:
#if HAL_STORAGE_PRESERVE_X_DURING_BYTE_STREAM
    txa
    pha
#endif
    jsr SAVE_CHRIN        // Read next byte from open sequential file
    pha
#if PLUS4_TEST_SCRIPTED_LOAD_RESUME_PRODUCT || PLUS4_TEST_SCRIPTED_SAVE_WRITE_PRODUCT
    inc plus4_test_read_count_lo
    bne !lrby_count_ok+
    inc plus4_test_read_count_hi
!lrby_count_ok:
#endif
    jsr SAVE_READST
#if HAL_STORAGE_STREAM_CHUNKED
    beq !lrby_status_ok+
    inc save_io_error
    jmp !lrby_status_done+
#else
#if HAL_STORAGE_MASK_CHRIN_WRITE_TIMEOUT_STATUS
    sta disk_error_readst
    and #$fe                // Plus/4 KERNAL may leave write-timeout ($01) set after CHRIN
#endif
    beq !lrby_status_ok+    // Any error ($01/$02/$80) or unexpected EOF/EOI ($40) sets save_io_error
    inc save_io_error
#endif
!lrby_status_ok:
!lrby_status_done:
    pla
    pha
    // Accumulate checksum
    clc
    adc save_cksum_lo
    sta save_cksum_lo
    bcc !lrby_no_carry+
    inc save_cksum_hi
!lrby_no_carry:
    pla                     // A = original byte
#if HAL_STORAGE_PRESERVE_X_DURING_BYTE_STREAM
    sta zp_temp0
    pla
    tax
    lda zp_temp0
#endif
    rts

#if HAL_STORAGE_STREAM_CHUNKED
// ============================================================
// C128 chunk staging helpers — keep game zero page out of open KERNAL windows.
// The low-memory streaming helpers enter KERNAL once per staged chunk.
// ============================================================
save_prepare_chunk_len_c128:
    lda save_count_hi
    bne !full+
    lda save_count_lo
    cmp #SAVE_IO_CHUNK_SIZE
    bcs !full+
    sta save_chunk_len
    rts
!full:
    lda #SAVE_IO_CHUNK_SIZE
    sta save_chunk_len
    rts

save_c128_step_cksum_ptr_count:
    clc
    adc save_cksum_lo
    sta save_cksum_lo
    bcc !no_carry+
    inc save_cksum_hi
!no_carry:
    inc zp_ptr0
    bne !ptr_ok+
    inc zp_ptr0_hi
!ptr_ok:
    lda save_count_lo
    sec
    sbc #1
    sta save_count_lo
    bcs !count_ok+
    dec save_count_hi
!count_ok:
    inx
    rts

save_stage_from_ptr0_c128:
    ldy #0
    ldx #0
!stage_loop:
    cpx save_chunk_len
    bcs !stage_done+
    lda (zp_ptr0),y
    sta save_stage_buf,x
    jsr save_c128_step_cksum_ptr_count
    jmp !stage_loop-
!stage_done:
    rts

load_unstage_to_ptr0_c128:
    ldy #0
    ldx #0
!unstage_loop:
    cpx save_chunk_len
    bcs !unstage_done+
    lda save_stage_buf,x
    sta (zp_ptr0),y
    jsr save_c128_step_cksum_ptr_count
    jmp !unstage_loop-
!unstage_done:
    rts
#endif

// ============================================================
// load_read_floor_items — Read V2 floor items into packed RAM (`MAX_FLOOR_ITEMS`
// slots): HEAD (fi_item_id, fi_x, fi_y, fi_qty, fi_meta_hi), qty_hi, p1, raw
// fi_meta flags, and STAT_TABLE (fi_to_hit, fi_to_dam, fi_to_ac), then sanitize.
// ============================================================
load_read_floor_items:
    jsr item_init_floor

    lda #<save_block_table_floor_items_direct
    sta zp_ptr1
    lda #>save_block_table_floor_items_direct
    sta zp_ptr1_hi
    lda #SAVE_BLOCK_FLOOR_ITEMS_HEAD_COUNT
    jsr load_read_block_table

    ldx #0
!lrfi_qty_hi:
    jsr load_read_byte
    pha
    .assert "All 20 gold types occupy Page 0 0..19", ITEM_GOLD_SMALL == 0 && ITEM_GOLD_MITHRIL == 19 && ITEM_PAGE_GOLD_MITHRIL == 0, true
    lda fi_meta_hi,x
    and #ITEM_PAGE_BIT
    bne !lrfi_qty_hi_skip+          // Page 1 items never match gold IDs 0..19
    lda fi_item_id,x
    cmp #(ITEM_SLOT_GOLD_MITHRIL + 1)
    bcs !lrfi_qty_hi_skip+
    pla
    sta fi_p1,x
    bcc !lrfi_qty_hi_next+
!lrfi_qty_hi_skip:
    pla
!lrfi_qty_hi_next:
    inx
    cpx #MAX_FLOOR_ITEMS
    bcc !lrfi_qty_hi-

    ldx #0
!lrfi_p1:
    jsr load_read_byte
    pha
    lda fi_meta_hi,x
    and #ITEM_PAGE_BIT
    bne !lrfi_p1_store+             // Page 1 items always keep loaded p1
    lda fi_item_id,x
    cmp #(ITEM_SLOT_GOLD_MITHRIL + 1)
    bcc !lrfi_p1_skip+
!lrfi_p1_store:
    pla
    sta fi_p1,x
    jmp !lrfi_p1_next+
!lrfi_p1_skip:
    pla
!lrfi_p1_next:
    inx
    cpx #MAX_FLOOR_ITEMS
    bcc !lrfi_p1-

!lrfi_stats:
    lda #<SAVE_BLOCK_FLOOR_ITEMS_STAT_TABLE
    sta zp_ptr1
    lda #>SAVE_BLOCK_FLOOR_ITEMS_STAT_TABLE
    sta zp_ptr1_hi
    lda #SAVE_BLOCK_FLOOR_ITEMS_STAT_COUNT
    jsr load_read_block_table
    jmp save_sanitize_floor_ids

#if HAL_STORAGE_RECALL_CUSTOM
// ============================================================
// save_write_recall_custom / load_read_recall_custom
//
// Stream monster recall (RECALL_DATA_SIZE bytes) byte-by-byte through
// hal_recall_read_byte / hal_recall_write_byte using 16-bit recall_off_lo/hi
// on platforms keeping recall under I/O or shadow RAM (e.g. C64 $D700,
// BBC Master LYNNE $3F80). Both hal_recall_* calls preserve X, while
// save_write_byte / load_read_byte leave recall_off_lo/hi untouched.
// ============================================================
save_write_recall_custom:
    lda #0
    sta recall_off_lo
    sta recall_off_hi
!swrc_loop:
    jsr hal_recall_read_byte
    jsr save_write_byte
    inc recall_off_lo
    bne !swrc_chk+
    inc recall_off_hi
!swrc_chk:
    lda recall_off_hi
    cmp #>RECALL_DATA_SIZE
    bcc !swrc_loop-
    bne !swrc_done+
    lda recall_off_lo
    cmp #<RECALL_DATA_SIZE
    bcc !swrc_loop-
!swrc_done:
    rts

load_read_recall_custom:
    lda #0
    sta recall_off_lo
    sta recall_off_hi
!lrrc_loop:
    jsr load_read_byte
    jsr hal_recall_write_byte
    inc recall_off_lo
    bne !lrrc_chk+
    inc recall_off_hi
!lrrc_chk:
    lda recall_off_hi
    cmp #>RECALL_DATA_SIZE
    bcc !lrrc_loop-
    bne !lrrc_done+
    lda recall_off_lo
    cmp #<RECALL_DATA_SIZE
    bcc !lrrc_loop-
!lrrc_done:
    rts
#endif

// ============================================================
// save_version_supported — Accept SAVE_VERSION ($23) and legacy V2 ($22);
// reject all older and future save versions with carry clear.
// Input: A = save version byte
// Output: carry set = supported, carry clear = unsupported
// ============================================================
#if SAVE_IN_STORAGE_OVERLAY
    :SaveProbeResidentSegment()
#endif
save_version_supported:
    cmp #SAVE_VERSION
    beq !svs_ok+
    cmp #SAVE_VERSION_V2
    clc
    bne !svs_done+
!svs_ok:
    sec
!svs_done:
    rts
#if SAVE_IN_STORAGE_OVERLAY
    :SaveProbeRestoreSegment()
#endif

#if HAL_STORAGE_STREAM_CHUNKED && HAL_STORAGE_MAP_BANKED
// ============================================================
// C128 map I/O helpers — MAP_BASE is in Bank 1 RAM on C128.
// Save/load all non-map blocks through normal bank0 pointers; map bytes
// must be read/written through explicit MMU bank switching.
// Apple II implements the same contract in platforms/apple2/save_stream.s
// (aux-RAM map through the p0 thunk instead of MMU banks).
// ============================================================
// save_map_span_c128 — zp_ptr0 = MAP_BASE, save_count = MAP_SIZE (both map
// streams start here).
save_map_span_c128:
    lda #<MAP_BASE
    sta zp_ptr0
    lda #>MAP_BASE
    sta zp_ptr0_hi
    lda #<MAP_SIZE
    sta save_count_lo
    lda #>MAP_SIZE
    sta save_count_hi
    rts

save_write_map_banked:
save_write_map_c128:
    jsr save_map_span_c128
!swm_loop:
    lda save_count_lo
    ora save_count_hi
    beq !swm_done+
    jsr save_prepare_chunk_len_c128
    jsr save_stage_map_c128
    jsr c128_save_stream_chunk
    jmp !swm_loop-
!swm_done:
    rts

load_read_map_banked:
load_read_map_c128:
    jsr save_map_span_c128
!lrm_loop:
    lda save_io_error
    bne !lrm_done+
    lda save_count_lo
    ora save_count_hi
    beq !lrm_done+
    jsr save_prepare_chunk_len_c128
    jsr c128_load_stream_chunk
    jsr load_unstage_map_c128
    jmp !lrm_loop-
!lrm_done:
    rts

save_stage_map_c128:
    ldy #0
    ldx #0
!stage_loop:
    cpx save_chunk_len
    bcs !stage_done+
    jsr mmu_safe_map_read_ptr0
    sta save_stage_buf,x
    jsr save_c128_step_cksum_ptr_count
    jmp !stage_loop-
!stage_done:
    rts

load_unstage_map_c128:
    ldy #0
    ldx #0
!unstage_loop:
    cpx save_chunk_len
    bcs !unstage_done+
    lda save_stage_buf,x
    jsr mmu_safe_map_write_ptr0
    lda save_stage_buf,x
    jsr save_c128_step_cksum_ptr_count
    jmp !unstage_loop-
!unstage_done:
    rts
#endif

// ============================================================
// save_file_exists — Probe whether the platform save record exists.
// Output: carry set = file exists, carry clear = file not present
// Clobbers: A, X, Y
// ============================================================
#if SAVE_IN_STORAGE_OVERLAY
    :SaveProbeResidentSegment()
#endif
save_file_exists:
save_file_exists_read_len:          // save_slot_apply_name patches the length
#if SAVE_IN_STORAGE_OVERLAY
    lda save_active_read_name_len
#else
    lda #hal_storage_save_read_name_len
#endif
    ldx #<hal_storage_save_read_name
    ldy #>hal_storage_save_read_name
#if HAL_STORAGE_SAVE_PROBE_ASKS_DRIVE
// storage_file_exists — The same for any file (A = name length, X/Y = name):
// the save-disk marker's readers use it so that no CHKIN reaches a file the
// drive refused (docs/BACKLOG.md). Leaves the status reader's results behind
// (disk_status, and the DOS digits where the port keeps them).
storage_file_exists:            // on the save drive
    sta sfe_len + 1             // the name, kept in the retry's own operands
    stx sfe_name_lo + 1
    sty sfe_name_hi + 1
    lda #hal_storage_check_file_num // a file left open would make the KERNAL
    jsr SAVE_CLOSE                  // refuse the OPEN without asking the drive
    lda #3
    sta sfe_tries
!sfe_try:
sfe_len:
    lda #0
sfe_name_lo:
    ldx #0
sfe_name_hi:
    ldy #0
#endif
    jsr SAVE_SETNAM
    lda #hal_storage_check_file_num
    ldx save_device
    ldy #hal_storage_check_sec_read
    jsr SAVE_SETLFS
#if HAL_STORAGE_SAVE_PROBE_ASKS_DRIVE
    jsr SAVE_OPEN
    bcs !sfe_refused+
    // No CHKIN: on a file the drive refused, one can wait forever in the
    // KERNAL's talker turnaround (docs/BACKLOG.md). The drive's status after
    // the OPEN says whether the file is there.
    jsr hal_storage_read_command_status
    lda hal_storage_status_lost
    beq !sfe_answered+
    // The status byte was lost on the bus: ask again with a fresh OPEN
    // (reading the channel again would go on mid-message).
    lda #hal_storage_check_file_num
    jsr SAVE_CLOSE
    dec sfe_tries
    bne !sfe_try-
    beq !sfe_absent+
!sfe_refused:
    // The KERNAL refused the OPEN (no drive): read the status anyway, so the
    // reader's results say the drive gave no answer (no digits).
    jsr hal_storage_read_command_status
!sfe_absent:
    clc
    bcc !sfe_cleanup+
!sfe_answered:
    :SaveDriveStatus()          // Z: the drive opened it
    clc
    bne !sfe_cleanup+
#else
    jsr SAVE_OPEN
    bcc !sfe_open_ok+
    clc
    bcc !sfe_cleanup+
!sfe_open_ok:
    ldx #hal_storage_check_file_num
    jsr SAVE_CHKIN
    bcs !sfe_cleanup+
!sfe_chkin_ok:
    jsr SAVE_CHRIN
    jsr SAVE_READST
    beq !sfe_exists+
    clc
    bcc !sfe_close+
#endif
!sfe_exists:
    sec
!sfe_close:
!sfe_cleanup:
    php
    lda #hal_storage_check_file_num
    jsr SAVE_CLOSE
    jsr save_restore_channels
#if HAL_STORAGE_RESTORE_VIC_BANK_AFTER_SAVE_PROBE
    lda hal_memory_vic_bank_select
    ora #hal_memory_vic_bank0_mask
    sta hal_memory_vic_bank_select
#endif
    plp
    rts
#if HAL_STORAGE_SAVE_PROBE_ASKS_DRIVE
sfe_tries: .byte 0
#endif

// ============================================================
// save_restore_channels — restore default KERNAL channels
// C128 workaround: avoid CLRCHN vector path; use explicit CHKIN/CHKOUT.
// C64 path keeps CLRCHN behavior.
// ============================================================
save_restore_channels:
#if HAL_STORAGE_KERNAL_ENTER_REQUIRED
    // Restore default channels through the resident C128 KERNAL wrapper before
    // returning to runtime/program-file LOADs.
    jmp w_clrchn
#else
    jsr SAVE_CLRCHN
    rts
#endif
#if SAVE_IN_STORAGE_OVERLAY
    :SaveProbeRestoreSegment()
#endif

// ============================================================
// recount_monsters — Scan monster_table, set zp_mon_count
// Clobbers: A, X
// ============================================================
recount_monsters:
    lda #0
    sta zp_mon_count
    ldx #0
!rcm_loop:
    cpx #MAX_MONSTERS
    bcs !rcm_done+
    jsr monster_get_ptr
    ldy #MX_TYPE
    lda (zp_ptr0),y
    cmp #EMPTY_SLOT
    beq !rcm_next+
    inc zp_mon_count
!rcm_next:
    inx
    jmp !rcm_loop-
!rcm_done:
    rts

// ============================================================
// recount_floor_items — Scan fi_item_id, set zp_item_count
// Clobbers: A, X
// ============================================================
recount_floor_items:
    lda #0
    sta zp_item_count
    ldx #0
!rcfi_loop:
    cpx #MAX_FLOOR_ITEMS
    bcs !rcfi_done+
    lda fi_item_id,x
    cmp #FI_EMPTY
    beq !rcfi_next+
    inc zp_item_count
!rcfi_next:
    inx
    jmp !rcfi_loop-
!rcfi_done:
    rts

// ============================================================
// Test-only map compressor retained for save round-trip coverage.
// Production save/load writes the map raw.
// ============================================================
#if SAVE_TEST_RLE
rle_compress_map:
    // Source pointer: MAP_BASE
    lda #<MAP_BASE
    sta zp_ptr0
    lda #>MAP_BASE
    sta zp_ptr0_hi

    // Dest pointer: CREATURE_BASE
    lda rle_work_lo
    sta zp_ptr1
    lda rle_work_hi
    sta zp_ptr1_hi

    // Remaining bytes = MAP_SIZE
    lda #<MAP_SIZE
    sta save_count_lo
    lda #>MAP_SIZE
    sta save_count_hi

    // Output size = 0
    lda #0
    sta rle_size_lo
    sta rle_size_hi
    sta rle_lit_len

!rle_c_loop:
    // Check if done
    lda save_count_lo
    ora save_count_hi
    bne !rle_c_not_done+
    jmp !rle_c_flush_lit+
!rle_c_not_done:

    // Read current byte
    ldy #0
    lda (zp_ptr0),y
    sta rle_run_byte
    lda #1
    sta rle_run_len

    // Count run of same bytes
!rle_c_count:
    // Check if we've hit max repeat or end of input
    lda rle_run_len
    cmp #RLE_REPEAT_MAX
    bcs !rle_c_emit+

    // More input?
    // remaining - run_len > 0?
    lda save_count_lo
    sec
    sbc rle_run_len
    sta zp_temp0
    lda save_count_hi
    sbc #0
    ora zp_temp0
    beq !rle_c_emit+       // Exactly run_len bytes left

    // Check next byte
    ldy rle_run_len
    lda (zp_ptr0),y
    cmp rle_run_byte
    bne !rle_c_emit+
    inc rle_run_len
    jmp !rle_c_count-

!rle_c_emit:
    // If run >= 3, emit repeat packet
    lda rle_run_len
    cmp #RLE_REPEAT_MIN
    bcs !rle_c_repeat+

    // Run < 3: add to literal buffer
    ldy #0
!rle_c_add_lit:
    cpy rle_run_len
    bcs !rle_c_lit_added+
    ldx rle_lit_len
    lda rle_run_byte
    sta rle_lit_buf,x
    inc rle_lit_len
    // Flush literal buffer if full (128)
    lda rle_lit_len
    cmp #RLE_LITERAL_MAX
    bcc !rle_c_no_flush+
    jsr rle_flush_literals
!rle_c_no_flush:
    iny
    jmp !rle_c_add_lit-
!rle_c_lit_added:
    jmp !rle_c_advance+

!rle_c_repeat:
    // Flush any pending literals first
    lda rle_lit_len
    beq !rle_c_no_lit+
    jsr rle_flush_literals
!rle_c_no_lit:
    // Emit repeat packet: header = run_len + $7D, then the byte
    lda rle_run_len
    clc
    adc #$7d                // len + $7D (3→$80, 130→$FF)
    ldy #0
    sta (zp_ptr1),y
    iny
    lda rle_run_byte
    sta (zp_ptr1),y
    // Advance dest by 2
    lda zp_ptr1
    clc
    adc #2
    sta zp_ptr1
    bcc !rle_c_no_dp+
    inc zp_ptr1_hi
!rle_c_no_dp:
    // Update output size
    lda rle_size_lo
    clc
    adc #2
    sta rle_size_lo
    bcc !rle_c_advance+
    inc rle_size_hi

!rle_c_advance:
    // Advance source by run_len
    lda zp_ptr0
    clc
    adc rle_run_len
    sta zp_ptr0
    bcc !rle_c_no_sp+
    inc zp_ptr0_hi
!rle_c_no_sp:
    // Decrease remaining by run_len
    lda save_count_lo
    sec
    sbc rle_run_len
    sta save_count_lo
    bcs !rle_c_no_borrow+
    dec save_count_hi
!rle_c_no_borrow:
    jmp !rle_c_loop-

!rle_c_flush_lit:
    // Flush remaining literals
    lda rle_lit_len
    beq !rle_c_done+
    jsr rle_flush_literals
!rle_c_done:
    rts

// rle_flush_literals — Write literal packet from rle_lit_buf
// Packet: header byte = (len-1), then len data bytes
// Clobbers: A, X, Y
rle_flush_literals:
    lda rle_lit_len
    beq !rfl_done+
    // Header: len - 1
    sec
    sbc #1
    ldy #0
    sta (zp_ptr1),y
    iny
    // Copy literal bytes
    ldx #0
!rfl_copy:
    cpx rle_lit_len
    bcs !rfl_copied+
    lda rle_lit_buf,x
    sta (zp_ptr1),y
    inx
    iny
    // Handle dest page crossing (Y wrap from $FF→$00)
    // Currently dead code: max literal is 128, Y starts at 1, max Y=129.
    bne !rfl_copy-
    inc zp_ptr1_hi
    jmp !rfl_copy-
!rfl_copied:
    // Advance dest pointer: already at ptr1 + Y
    tya
    clc
    adc zp_ptr1
    sta zp_ptr1
    bcc !rfl_no_dp+
    inc zp_ptr1_hi
!rfl_no_dp:
    // Update output size: header(1) + data(lit_len)
    lda rle_size_lo
    clc
    adc rle_lit_len
    sta rle_size_lo
    bcc !rfl_no_c1+
    inc rle_size_hi
!rfl_no_c1:
    inc rle_size_lo         // +1 for header byte
    bne !rfl_no_c2+
    inc rle_size_hi
!rfl_no_c2:
    // Reset literal buffer
    lda #0
    sta rle_lit_len
!rfl_done:
    rts

// Helper: advance dest pointer by 1, check bounds (used by test decompressor)
rle_d_advance_dst:
    inc zp_ptr1
    bne !rdad_no+
    inc zp_ptr1_hi
!rdad_no:
    // Bounds check: dest must not exceed MAP_END.
    // After writing the final byte at MAP_END, ptr1 may advance to MAP_END+1.
    // That is still valid — only the I/O area and beyond is a true overflow.
    lda zp_ptr1_hi
    cmp #>(MAP_END + 1) + 1 // $D0 = into I/O area, truly past map
    bcc !rdad_ok+
    inc save_io_error       // Flag overflow — corrupt compressed data
!rdad_ok:
    rts
#endif
