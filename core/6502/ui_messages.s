#importonce
// ui_messages.s — Message line management
//
// Top of screen (rows 0-1) displays game messages.
// Two-line message area reduces -MORE- frequency:
// messages fill row 0 then row 1, -MORE- only when
// a 3rd message arrives while both rows are occupied.
// Message history buffer holds last 8 messages.
//
// Messages are screen-code strings, null-terminated.

#import "platform_services_api.s"
#if MSG_HISTORY_IN_AUX
#import "mmu_macros.s"
#if !HAL_MMU_SAW_MSG_HIST_AUX
    .error "MSG_HISTORY_IN_AUX must be defined before importing mmu_macros.s"
#endif
#elif !HAL_MSG_HIST_WRITE_DEFINED
#define HAL_MSG_HIST_WRITE_DEFINED
#define HAL_MSG_HIST_FALLBACK_DEFINED
.macro MsgHistWrite_ptr1_y() {
    sta (zp_ptr1),y
}
#endif

// Message flags (zp_msg_flags)
.const MSG_PENDING   = $01  // Row 0 has an unread message
.const MSG_FULL      = $02  // Row 1 also has an unread message (both rows occupied)

// History buffer (8 messages x screen width chars max each)
.const MSG_HIST_COUNT = 8
.const MSG_HIST_LEN   = SCREEN_COLS
.const MSG_HIST_BYTES = MSG_HIST_COUNT * MSG_HIST_LEN
.const MSG_MORE_LEN = 7
.const MSG_MORE_MAX_COL = SCREEN_COLS - MSG_MORE_LEN
.const MSG_MORE_OVERFLOW_CMP = MSG_MORE_MAX_COL + 1
#if !MSG_HISTORY_IN_AUX
.macro MsgHistorySegment() {}
.macro MsgHistoryRestoreSegment() {}
#endif
:MsgHistorySegment()
msg_history:
    .fill MSG_HIST_COUNT * MSG_HIST_LEN, 0
:MsgHistoryRestoreSegment()
msg_hist_idx:
    .byte 0                 // Current write index (0–7, wraps)
msg_hist_ptr_lo:
    .byte <msg_history      // Current write pointer (lo)
msg_hist_ptr_hi:
    .byte >msg_history      // Current write pointer (hi)
msg_row1_col:
    .byte 0                 // Cursor column after printing on row 1
msg_src_lo:
    .byte 0                 // Stable copy of source string pointer (lo)
msg_src_hi:
    .byte 0                 // Stable copy of source string pointer (hi)

// ============================================================
// Subroutines
// ============================================================

// msg_init — Clear message system
msg_init:
    lda #0
    sta zp_msg_flags
    sta msg_hist_idx
    sta msg_row1_col
    lda #<msg_history
    sta msg_hist_ptr_lo
    lda #>msg_history
    sta msg_hist_ptr_hi
    lda #$20                // Space (screen code)
    sta zp_temp2
    lda #<msg_history
    sta zp_ptr1
    lda #>msg_history
    sta zp_ptr1_hi
    lda #<MSG_HIST_BYTES
    sta zp_temp0
    lda #>MSG_HIST_BYTES
    sta zp_temp1
!clr:
    lda zp_temp0
    ora zp_temp1
    beq !done+
    ldy #0
    lda zp_temp2
    :MsgHistWrite_ptr1_y()
    inc zp_ptr1
    bne !dec+
    inc zp_ptr1_hi
!dec:
    sec
    lda zp_temp0
    sbc #1
    sta zp_temp0
    lda zp_temp1
    sbc #0
    sta zp_temp1
    jmp !clr-
!done:
    rts

// screen_put_string_ay — hal_screen_put_string with A/Y = pointer (lo/hi):
// call sites load two registers instead of zp_ptr0 (4 bytes saved a call)
screen_put_string_ay:
    sta zp_ptr0
    sty zp_ptr0_hi
    jmp hal_screen_put_string

// msg_print — Display a message on the message area (rows 0-1)
// Input: zp_ptr0/zp_ptr0_hi = pointer to null-terminated screen code string
// State machine:
//   flags = $00: Both rows empty → print on row 0
//   flags = $01: Row 0 used → print on row 1
//   flags = $03: Both rows full → show -MORE-, clear, print on row 0
// Preserves: nothing
// msg_print_ay — The same with A/Y = pointer (lo/hi): call sites load two
// registers instead of zp_ptr0 (4 bytes saved a call)
msg_print_ay:
    sta zp_ptr0
    sty zp_ptr0_hi
msg_print:
    // Cache source pointer in static RAM so IRQ activity cannot clobber
    // low-ZP pointer bytes before/during message handling.
    lda zp_ptr0
    sta msg_src_lo
    lda zp_ptr0_hi
    sta msg_src_hi

// msg_print_cached — Display message using msg_src_lo/msg_src_hi as source.
// Used by C128 Huffman path to avoid a decode->print ZP pointer race.
msg_print_cached:
#if HAL_PLATFORM_MSG_PRINT_BANKED
    jmp hal_msg_print_cached_tramp
msg_print_cached_body:
#endif
#if HAL_PLATFORM_REASSERT_BEFORE_MESSAGE_RENDER
    // Message rendering is hit constantly during live gameplay; reassert
    // platform-selected runtime state here so leaked OS state can't persist
    // into the screen write path between overlay transitions.
    jsr hal_platform_vector_reassert
#endif

    lda zp_msg_flags
    cmp #MSG_PENDING | MSG_FULL
    bne !mpc_not_full+
    jmp !show_more+
!mpc_not_full:

    and #MSG_PENDING
    bne !use_row1+

    // --- State 0: both rows empty → print on row 0 ---
    lda #MSG_ROW
    jsr hal_screen_clear_row
    lda #MSG_ROW + 1
    jsr hal_screen_clear_row
#if HAL_PLATFORM_MSG_NATIVE_WRAP
    lda #0
    sta msg_row1_col
#endif

    lda #MSG_ROW
    jsr mpc_put_row
#if HAL_PLATFORM_MSG_NATIVE_WRAP
    lda msg_row1_col
    beq !mpc_r0_only+
    lda #MSG_PENDING | MSG_FULL
    bne !mpc_flags_save+        // Always (wrapped onto row 1)
!mpc_r0_only:
#endif
    lda #MSG_PENDING
    bne !mpc_flags_save+        // Always

!use_row1:
#if HAL_PLATFORM_MSG_NATIVE_WRAP
    // Row 1 cannot wrap in 24-col native mode; force -more- if incoming msg > 24 chars
    bit hal_screen_native_flag
    bpl !ur1_fits+
    lda msg_src_lo
    sta zp_ptr0
    lda msg_src_hi
    sta zp_ptr0_hi
    ldy #0
!ur1_len:
    lda (zp_ptr0),y
    beq !ur1_fits+
    iny
    cpy #25
    bcc !ur1_len-
    jmp !show_more+
!ur1_fits:
#endif
    // --- State 1: row 0 used → print on row 1 ---
    lda #MSG_ROW + 1
    jsr hal_screen_clear_row

    lda #MSG_ROW + 1
    jsr mpc_put_row

    lda zp_cursor_col
    sta msg_row1_col

    lda #MSG_PENDING | MSG_FULL
!mpc_flags_save:
    sta zp_msg_flags

    lda msg_src_lo
    sta zp_ptr0
    lda msg_src_hi
    sta zp_ptr0_hi
    jmp msg_save_history

// mpc_put_row — Print the cached message on row A from column 0 in the
// message colour (both rows shared one copy of this from 2026-11-07).
mpc_put_row:
    sta zp_cursor_row
    lda #0
    sta zp_cursor_col
    lda zp_text_color
    pha
    lda #COL_MSG_TEXT
    sta zp_text_color
    lda msg_src_lo
    sta zp_ptr0
    lda msg_src_hi
    sta zp_ptr0_hi
    jsr hal_screen_put_string
    pla
    sta zp_text_color
    rts

!show_more:
    // --- State 2: both rows full, 3rd message arriving ---
    jsr msg_show_more
#if HAL_INPUT_MORE_WAITS_RELEASE
    jsr hal_input_wait_release
#endif
    jsr hal_input_get_key

    // Clear state and restart from the cached source pointer.
    lda #0
    sta zp_msg_flags
    sta msg_row1_col
#if HAL_PLATFORM_MSG_PRINT_BANKED
    jmp msg_print_cached_body
#else
    jmp msg_print_cached
#endif

// msg_print_current_ptr — Print the string currently addressed by zp_ptr0.
// Platforms whose message rendering can be interrupted by pointer-clobbering
// work cache the pointer first, using the same policy as Huffman printing.
msg_print_current_ptr:
#if HAL_HUFFMAN_PRINT_USES_CACHED_MSG
    php
    sei
    lda zp_ptr0
    sta msg_src_lo
    lda zp_ptr0_hi
    sta msg_src_hi
    plp
    jmp msg_print_cached
#else
    jmp msg_print
#endif

// msg_clear — Clear the message area and reset flags
// Called at the start of each player turn.
// Preserves: X, Y
msg_clear:
    lda zp_msg_flags
    beq !done+

    lda #MSG_ROW
    jsr hal_screen_clear_row
    lda #MSG_ROW + 1
    jsr hal_screen_clear_row

    lda #0
    sta zp_msg_flags
    sta msg_row1_col
!done:
    rts

// msg_show_more — Display " -MORE-" at end of row 1 message
// Preserves: nothing
msg_show_more:
    lda msg_row1_col
    cmp #MSG_MORE_OVERFLOW_CMP
    bcc !fits+
    lda #MSG_MORE_MAX_COL
!fits:
    sta zp_cursor_col
    lda #MSG_ROW + 1
    bcc !set_row+
    lda #MSG_ROW
!set_row:
    sta zp_cursor_row

    lda zp_text_color
    pha
    lda #COL_WHITE
    sta zp_text_color

    lda #<more_str
    ldy #>more_str
    jsr screen_put_string_ay

    pla
    sta zp_text_color
    rts

// msg_save_history — Save current message to history ring buffer
// Input: zp_ptr0 = original message pointer (still set from msg_print)
// Preserves: nothing
msg_save_history:
    // Keep history copy atomic so low-ZP pointer bytes used by
    // (zp_ptr0)/(zp_ptr1) cannot be clobbered mid-copy by IRQ paths.
    php
    sei
    lda msg_hist_ptr_lo
    sta zp_ptr1
    lda msg_hist_ptr_hi
    sta zp_ptr1_hi

    // Copy up to 39 chars from source to history
    ldy #0
!copy:
    lda (zp_ptr0),y
    beq !pad+               // Null terminator
    :MsgHistWrite_ptr1_y()
    iny
    cpy #MSG_HIST_LEN - 1
    bcc !copy-
!pad:
    // Null-terminate
    lda #0
    :MsgHistWrite_ptr1_y()

    // Advance history index (wrap at 8)
    lda msg_hist_idx
    clc
    adc #1
    and #MSG_HIST_COUNT - 1 // Wrap (8 = power of 2)
    sta msg_hist_idx
    beq !wrap_ptr+

    lda msg_hist_ptr_lo
    clc
    adc #<MSG_HIST_LEN
    sta msg_hist_ptr_lo
    lda msg_hist_ptr_hi
    adc #>MSG_HIST_LEN
    sta msg_hist_ptr_hi
    bne !done_ptr+

!wrap_ptr:
    lda #<msg_history
    sta msg_hist_ptr_lo
    lda #>msg_history
    sta msg_hist_ptr_hi
!done_ptr:
    plp
    rts

// ============================================================
// String data
// ============================================================
more_str:
    .text " -more-" ; .byte 0
