#importonce
// generation_busy.s — shared visible progress indicator & bottom-right corner spinner
//
// Shows centered "GENERATING..." during dungeon generation and draws a 4-frame
// spinner ('-', '/', '+', '*') in the bottom-right screen corner across busy
// phases (generation, town entry/restock, disk overlay swaps, chargen, save/load).

#import "generation_busy_api.s"
#if !SMALL_PLAY_EXTERNAL
#import "ui_help_clear.s"
#endif

.encoding "screencode_mixed"

.const GEN_BUSY_MSG_LEN = 13
.const GEN_BUSY_ROW = 12
#if HAL_PLATFORM_GENERATION_BUSY_NATIVE
.const GEN_BUSY_COL = (24 - GEN_BUSY_MSG_LEN) / 2
#else
.const GEN_BUSY_COL = (SCREEN_COLS - GEN_BUSY_MSG_LEN) / 2
#endif
.const GEN_BUSY_BEGIN_HOLD = 16

generation_busy_begin:
    lda zp_text_color
    pha
    inc generation_busy_active_api
    // Hide the current gameplay/title frame before preparing the busy UI so
    // the player never sees partially cleared stale contents.
    jsr hal_screen_blank
    lda #COL_WHITE
    sta zp_text_color
#if HAL_PLATFORM_GENERATION_BUSY_NATIVE
    jsr hal_screen_clear_native
#else
    jsr hal_screen_clear
    jsr ui_clear_full_screen_safe
#endif
    lda #GEN_BUSY_COL
    sta zp_cursor_col
    lda #GEN_BUSY_ROW
    sta zp_cursor_row
    lda #<gen_busy_text
    ldy #>gen_busy_text
    jsr screen_put_string_ay
    jsr generation_busy_tick
    jsr hal_screen_unblank
    pla
    sta zp_text_color
    ldx #GEN_BUSY_BEGIN_HOLD
!gbh_outer:
    ldy #0
!gbh_inner:
    dey
    bne !gbh_inner-
    dex
    bne !gbh_outer-
    rts

generation_busy_tick:
    php                             // Preserve Carry (called between overlay_load and bcc)
    lda generation_busy_active_api
    beq !gbt_done+
    inc gen_busy_frame
    lda gen_busy_frame
    and #$03
    tax
    lda gen_busy_spin_chars,x
    sta gen_busy_spin_char          // Non-zero also records that a glyph is visible
    jsr gen_busy_put_corner
!gbt_done:
    plp
    rts

generation_busy_end:
    php                             // Preserve Carry for overlay/save/load callers
    lda generation_busy_active_api
    beq !gbe_done+
    dec generation_busy_active_api
    bne !gbe_done+
    lda gen_busy_spin_char          // Skip erase if no tick drew during this span
    beq !gbe_done+
    lda #0
    sta gen_busy_spin_char
    lda #$20                        // ' '
    jsr gen_busy_put_corner
!gbe_done:
    plp
    rts

// generation_busy_install — Patch the shared API shims to JMP into the
// real busy UI and reset the active flag.
// C64 keeps its own copy in the init-only tail past program_end (one-shot;
// the resident image funds the chest catalog and save hardening there).
#if !GENERATION_BUSY_INSTALL_EXTERNAL
.assert "generation_busy_api jump table is contiguous", generation_busy_active_api - generation_busy_begin_api == 9, true
generation_busy_install:
    ldx #9
!gbi_loop:
    lda gen_busy_jmp_table,x
    sta generation_busy_begin_api,x
    dex
    bpl !gbi_loop-
    lda #0
    sta gen_busy_spin_char
    rts

gen_busy_jmp_table:
    jmp generation_busy_begin
    jmp generation_busy_tick
    jmp generation_busy_end
    .byte 0
#endif

// gen_busy_put_corner — Draw screen code A at the bottom-right corner cell.
// Preserves: A, zp_text_color, zp_cursor_row, zp_cursor_col
// Clobbers: X, Y, zp_temp4 (on platforms whose hal_screen_put_char_at uses it)
gen_busy_put_corner:
    pha
    lda zp_text_color
    pha
    lda #COL_WHITE
    sta zp_text_color
    tsx
    lda $0102,x
    ldy #SCREEN_ROWS - 1
#if HAL_PLATFORM_GENERATION_BUSY_NATIVE
    ldx #SCREEN_COLS - 1
    bit hal_screen_native_flag
    bpl !gbpc_col+
    ldx #23
!gbpc_col:
#else
    ldx #SCREEN_COLS - 1
#endif
    jsr hal_screen_put_char_at
    pla
    sta zp_text_color
    pla
    rts

gen_busy_frame:
    .byte 0

gen_busy_spin_char:
    .byte 0

gen_busy_spin_chars:
    .byte $2d, $2f, $2b, $2a   // '-', '/', '+', '*'

gen_busy_text:
    .text "GENERATING..." ; .byte 0
