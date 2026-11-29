#importonce
// Shared capability-gated HAL macros imported by platform mmu_macros.s files.
// Dispatches solely on capability flags (MSG_HISTORY_IN_AUX,
// HAL_PLATFORM_AUX_PERSISTENT_DATA, HAL_LAYOUT_DUNGEON_GEN_ROW_BATCHED_MAP).

// Message history ring-buffer write through zp_ptr1 + Y.
#if MSG_HISTORY_IN_AUX && HAL_MSG_HIST_FALLBACK_DEFINED
    .error "MSG_HISTORY_IN_AUX must be defined before importing ui_messages.s"
#endif
#if !HAL_MSG_HIST_WRITE_DEFINED
#define HAL_MSG_HIST_WRITE_DEFINED
#if MSG_HISTORY_IN_AUX
#define HAL_MMU_SAW_MSG_HIST_AUX
.macro MsgHistWrite_ptr1_y() {
    jsr mmu_safe_map_write_ptr1
}
#else
.macro MsgHistWrite_ptr1_y() {
    sta (zp_ptr1),y
}
#endif
#endif

// Persistent monster recall reads/writes through zp_ptr1 + Y.
#if HAL_PLATFORM_AUX_PERSISTENT_DATA
#define HAL_MMU_SAW_RECALL_AUX
.macro RecallRead_ptr1_y() {
    jsr mmu_safe_map_read_ptr1
}
.macro RecallWrite_ptr1_y() {
    jsr mmu_safe_map_write_ptr1
}
#else
.macro RecallRead_ptr1_y() {
    lda (zp_ptr1),y
}
.macro RecallWrite_ptr1_y() {
    sta (zp_ptr1),y
}
#endif

// Dungeon generation / place_secrets row-batched scratch-row HAL macros.
// Row-batched targets batch full-row reads/writes through Bank 0 SCREEN_RAM
// via common-RAM helpers; direct-map targets fall through to :MapRead_ptr0_y / :MapWrite_ptr0_y.
.var hal_row_and_mask_val = $ff
.macro HalMapRowAndMaskSet(mask) {
#if HAL_LAYOUT_DUNGEON_GEN_ROW_BATCHED_MAP
    lda #mask
    sta mmu_common_row_mask
#else
    .eval hal_row_and_mask_val = mask
#endif
}
#if HAL_LAYOUT_DUNGEON_GEN_ROW_BATCHED_MAP
#define HAL_MMU_SAW_ROW_BATCHED
.macro HalMapRowCopyToScratch() {
    lda #MAP_COLS
    jsr mmu_common_copy_map_row
}
.macro HalMapRowStoreFromScratch() {
    lda #MAP_COLS
    jsr mmu_common_store_map_row
}
.macro HalMapRowScratchReadY() {
    lda SCREEN_RAM,y
}
.macro HalMapRowScratchWriteY() {
    sta SCREEN_RAM,y
}
.macro HalMapRowScratchSyncY() {
    sta SCREEN_RAM,y
}
.macro HalMapRowAndSpan(start_col, end_col) {
    ldy start_col
    lda end_col
    jsr mmu_common_and_map_span
}
#else
.macro HalMapRowCopyToScratch() {
}
.macro HalMapRowStoreFromScratch() {
}
.macro HalMapRowScratchReadY() {
    :MapRead_ptr0_y()
}
.macro HalMapRowScratchWriteY() {
    :MapWrite_ptr0_y()
}
.macro HalMapRowScratchSyncY() {
}
.macro HalMapRowAndSpan(start_col, end_col) {
    ldy start_col
!and_col_loop:
    :MapRead_ptr0_y()
    and #hal_row_and_mask_val
    :MapWrite_ptr0_y()
    cpy end_col
    beq !and_col_done+
    iny
    jmp !and_col_loop-
!and_col_done:
}
#endif
