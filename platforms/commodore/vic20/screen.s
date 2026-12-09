#importonce
// screen.s — VIC-20 VIC-I 160x192 bitmap screen driver (40x24 via 4x8 glyphs)
//
// Hardware setup:
//   $9005 = $CC : Screen Matrix at $1000-$10EF (20x12), Bitmap at $1100-$1FFF
//   $9002 = $14 : 20 columns, bit 7 = 0 (VA9 = 0 for $1000 matrix)
//   $9003 = $19 : 12 rows, 8x16 double-height cells (bit 0 = 1)
//   $9400-$94EF : 20x12 Hardware Color RAM (initialized once to White $01)
//
// Shadow buffer (always 1:1 with bitmap):
//   SCREEN_RAM ($0600-$09BF) : 40x24 screen-code shadow (vic_char_shadow)
//
// Screen layout (40x24):
//   Rows  0-1  : Message area
//   Rows  2-19 : 38x18 Dungeon/Town viewport (cols 1..38)
//   Row  20    : Input prompt line
//   Rows 21-23 : 3-line bottom status HUD

#import "vic_palette_consts.s"
#import "hal/layout.s"

.const SCREEN_COLS = hal_layout_screen_cols
.const SCREEN_ROWS = hal_layout_screen_rows
.const VIEWPORT_X  = hal_layout_viewport_x
.const VIEWPORT_Y  = hal_layout_viewport_y
.const VIEWPORT_W  = hal_layout_viewport_w
.const VIEWPORT_H  = hal_layout_viewport_h
.const MSG_ROW     = hal_layout_msg_row
.const STATUS_ROW  = hal_layout_status_row
.const INPUT_ROW   = hal_layout_input_row

.const hal_screen_full_clear_uses_bulk = false
.const hal_screen_full_clear_uses_blanked_bulk = false
.const hal_screen_box_vertical_char = $7c
.const hal_screen_help_line_uses_api = true
.const hal_screen_help_line_uses_color_map = false
.const hal_screen_spell_bolt_flash_sets_color = false
#define HAL_SCREEN_HELP_LINE_USES_API

.const SC_SPACE = $20

// VIC-I registers
.const VIC_CR0 = $9000
.const VIC_CR1 = $9001
.const VIC_CR2 = $9002
.const VIC_CR3 = $9003
.const VIC_CR4 = $9004
.const VIC_CR5 = $9005
.const VIC_CRF = $900f

.const VIC_COLS_VALUE     = $14   // 20 cols, VA9=0 ($1000 matrix)
.const VIC_ROWS_VALUE     = $19   // 12 rows, 8x16 cells
.const VIC_ROWS_BLANK     = $01   // 0 rows (blank display), bit 0 preserved
.const VIC_NTSC_HORIZ     = 7
.const VIC_NTSC_VERT      = 20
.const VIC_PAL_HORIZ      = 14
.const VIC_PAL_VERT       = 32
#if VIC20_P3DCR
.const VIC_NAT_COLS       = 24
.const VIC_NAT_COLS_VALUE = $18   // 24 cols, VA9=0 ($1000 matrix)
.const VIC_NAT_ROWS_VALUE = $30   // 24 rows, 8x8 cells (bit 0 = 0)
.const VIC_NAT_CR5_VALUE  = $c2   // Matrix $1000, Char ROM $8800 (lower/upper)
.const VIC_NAT_NTSC_HORIZ = 3
.const VIC_NAT_PAL_HORIZ  = 10
#endif

// ============================================================
// Screen Vector Table & HAL Exports
// ============================================================
screen_vectors:
    jmp screen_put_char
    jmp screen_put_string

.label hal_screen_init = screen_init
.label hal_screen_clear = screen_clear
#if VIC20_P3DCR
.label hal_screen_clear_native = vic_screen_clear_native
#endif
.label hal_screen_clear_row = screen_clear_row
#if HAL_LAYOUT_EQUIPMENT_WRAP
.label hal_screen_put_char = screen_vectors
.label hal_screen_put_string = screen_vectors + 3
#else
.label hal_screen_put_char = screen_put_char
.label hal_screen_put_string = screen_put_string
#endif
.label hal_screen_put_char_at = screen_put_char_at
.label hal_screen_set_cursor = screen_set_cursor
.label hal_screen_set_color = screen_set_color
.label hal_screen_blank = screen_blank
.label hal_screen_unblank = screen_unblank
.label hal_screen_begin_bulk = screen_noop
.label hal_screen_end_bulk = screen_noop

screen_noop:
    rts

// ============================================================
// Lookup Tables
// ============================================================
screen_row_lo:
    .fill SCREEN_ROWS, <(SCREEN_RAM + i * SCREEN_COLS)
screen_row_hi:
    .fill SCREEN_ROWS, >(SCREEN_RAM + i * SCREEN_COLS)

// Bitmap base address per text row (24 rows -> $1100 + (row>>1)*320 + (row&1)*8)
bmp_row_lo:
    .fill SCREEN_ROWS, <(VIC_BITMAP_BASE + floor(i / 2) * 320 + (i & 1) * 8)
bmp_row_hi:
    .fill SCREEN_ROWS, >(VIC_BITMAP_BASE + floor(i / 2) * 320 + (i & 1) * 8)

// Byte offset within cell row for cell column 0..19 (cc * 16)
cell_col_off_lo:
    .fill 20, <(i * 16)
cell_col_off_hi:
    .fill 20, >(i * 16)

// ============================================================
// Cold screen entrypoints (execute via VicRuntime Bank 5)
// ============================================================
screen_init:
#if VIC20_P3DCR
    jsr vic_call_blk3_aux
#else
    jsr vic_call_runtime
#endif
    .word vic_screen_init_rt
    rts

screen_clear:
#if VIC20_P3DCR
    jsr vic_call_blk3_aux
    .word vic_screen_clear_rt
    rts

vic_screen_clear_native:
    jsr vic_call_blk3_aux
    .word vic_enter_native_clear_rt
    rts
#else
    jsr vic_call_runtime
    .word vic_screen_clear_rt
    rts
#endif

// ============================================================
// screen_blank / screen_unblank
// ============================================================
screen_blank:
#if VIC20_P3DCR
    lda #$80
    sta vic_screen_blanked
    lda #0
    sta VIC_CR2
    rts
#else
    lda #VIC_ROWS_BLANK
    sta VIC_CR3
    rts
#endif

screen_unblank:
#if VIC20_P3DCR
    lda #0
    sta vic_screen_blanked
    lda #VIC_COLS_VALUE
    bit vic_native_mode
    bpl !su_bmp+
    lda #VIC_NAT_COLS_VALUE
!su_bmp:
    sta VIC_CR2
    rts
#else
    lda #VIC_ROWS_VALUE
    sta VIC_CR3
    rts
#endif

vic_blit_x:        .byte 0
vic_blit_y:        .byte 0
vic_str_start_col: .byte 0
vic_str_end_col:   .byte 0
vic_str_new_cursor: .byte 0
#if VIC20_P3DCR
vic_native_mode:   .byte 0        // $00 = 40x24 bitmap, $80 = 24x24 native color chars
.label hal_screen_native_flag = vic_native_mode
vic_screen_blanked: .byte 0       // $80 while explicit hal_screen_blank is active
#endif

// ============================================================
// screen_set_cursor — Update zp_screen_lo/hi for (row, col)
// ============================================================
screen_set_cursor:
    ldx zp_cursor_row
    cpx #SCREEN_ROWS
    bcc !row_ok+
    ldx #SCREEN_ROWS - 1
    stx zp_cursor_row
!row_ok:
    lda screen_row_lo,x
    clc
    adc zp_cursor_col
    sta zp_screen_lo
    lda screen_row_hi,x
    adc #0
    sta zp_screen_hi
    rts

// ============================================================
// vic_blit_pair — Blit 2 horizontally-paired 4x8 glyphs from vic_char_shadow
// Input: X = text col (0..39; uses X & $FE pair), Y = text row (0..23)
// Clobbers: A, Y, zp_vol_0..zp_vol_7
// Preserves: X
// ============================================================
vic_blit_pair:
#if VIC20_P3DCR
    jmp vic_blit_pair_body
#else
    jsr vic_call_blk3_main
    .word vic_blit_pair_body
    rts
#endif

// ============================================================
// screen_put_char — Write A screen code at (zp_cursor_row, zp_cursor_col)
// Preserves: X
// ============================================================
screen_put_char:
#if VIC20_P3DCR
    bit vic_native_mode
    bmi !spc_nat+
    jmp screen_put_char_body
!spc_nat:
    jsr vic_call_blk3_main
    .word vic_native_put_char
    rts
#else
    jsr vic_call_blk3_main
    .word screen_put_char_body
    rts
#endif

// ============================================================
// screen_put_string — Write 0-terminated string at (zp_cursor_row, zp_cursor_col)
// ============================================================
screen_put_string:
#if VIC20_P3DCR
    bit vic_native_mode
    bpl !sps_bmp+
    jsr vic_call_blk3_main
    .word vic_native_put_string
    rts
!sps_bmp:
#endif
    lda zp_cursor_row
    cmp #SCREEN_ROWS
    bcc !sps_row_ok+
    rts
!sps_row_ok:
    lda zp_cursor_col
    cmp #SCREEN_COLS
    bcc !sps_col_ok+
    rts
!sps_col_ok:
    sta vic_str_start_col
    jsr screen_set_cursor
    ldy #0
    ldx zp_cursor_col
!sps_loop:
    lda (zp_ptr0),y
    beq !sps_done+
    sta (zp_screen_lo),y
    iny
    inx
    cpx #SCREEN_COLS
    bne !sps_loop-
!sps_done:
    tya
    beq !sps_rts+
    dex
    stx vic_str_end_col
    tya
    clc
    adc vic_str_start_col
    sta vic_str_new_cursor
#if VIC20_P3DCR
    jsr vic_put_string_finish_body
#else
    jsr vic_call_blk3_main
    .word vic_put_string_finish_body
#endif
!sps_rts:
    rts

// ============================================================
// screen_set_color — Set current text color
// Preserves: X, Y
// ============================================================
screen_set_color:
    sta zp_text_color
    rts

screen_clear_row:
#if VIC20_P3DCR
    bit vic_native_mode
    bmi !scr_nat+
    jsr vic_call_blk3_main
    .word vic_screen_clear_row_rt
    rts
!scr_nat:
    jsr vic_call_blk3_main
    .word vic_native_clear_row
    rts
#else
    jsr vic_call_runtime
    .word vic_screen_clear_row_rt
    rts
#endif

// ============================================================
// screen_put_char_at — Write A at (X=col, Y=row) without moving cursor
// ============================================================
screen_put_char_at:
#if VIC20_P3DCR
    bit vic_native_mode
    bmi !spca_nat+
    jmp screen_put_char_at_body
!spca_nat:
    jsr vic_call_blk3_main
    .word vic_native_put_char_at
    rts
#else
    jsr vic_call_blk3_main
    .word screen_put_char_at_body
    rts
#endif

// ============================================================
// Heavy Blit Helpers in VicBlk3Main (UltiMem) / VicLowTramp (P3DCR)
// ============================================================
#if VIC20_P3DCR
.segment VicLowTramp
#else
.segment VicBlk3Main
#endif

vic_blit_pair_body:
    cpy #SCREEN_ROWS
    bcc !vbp_y_ok+
    rts
!vbp_y_ok:
    cpx #SCREEN_COLS
    bcc !vbp_x_ok+
    rts
!vbp_x_ok:
    stx vic_blit_x
    sty vic_blit_y

    // Compute shadow row pointer -> zp_vol_0/1
    lda screen_row_lo,y
    sta zp_vol_0
    lda screen_row_hi,y
    sta zp_vol_0 + 1

    // Even col = X & $FE
    txa
    and #$fe
    tay

    // Scanline-major left glyph (even col): ptr = VIC_FONT_LEFT_BASE + code
    lda #0
    sta vic_blit_inv_mask
    lda (zp_vol_0),y
    bpl !no_inv_l+
    ldx #$f0
    stx vic_blit_inv_mask
!no_inv_l:
    and #$7f
    sta zp_vol_2
    lda #>VIC_FONT_LEFT_BASE
    sta zp_vol_2 + 1

    // Scanline-major right glyph (odd col = Y + 1): ptr = VIC_FONT_RIGHT_BASE + code
    iny
    lda (zp_vol_0),y
    bpl !no_inv_r+
    ldx vic_blit_inv_mask
    txa
    ora #$0f
    sta vic_blit_inv_mask
    lda (zp_vol_0),y
!no_inv_r:
    and #$7f
    sta zp_vol_4
    lda #>VIC_FONT_RIGHT_BASE
    sta zp_vol_4 + 1

    // Compute bitmap destination pointer -> zp_vol_6/7
    ldy vic_blit_y
    lda vic_blit_x
    lsr
    tax                             // cell_col (0..19)
    clc
    lda bmp_row_lo,y
    adc cell_col_off_lo,x
    sta zp_vol_6
    lda bmp_row_hi,y
    adc cell_col_off_hi,x
    sta zp_vol_6 + 1

    jsr vic_blit_pair_from_font
    ldx vic_blit_x
    ldy vic_blit_y
!vbp_done:
    rts

screen_put_char_at_body:
    cpy #SCREEN_ROWS
    bcs !spca_done+
    cpx #SCREEN_COLS
    bcs !spca_done+
    sta zp_temp4
    lda zp_cursor_row
    pha
    lda zp_cursor_col
    pha
    sty zp_cursor_row
    stx zp_cursor_col
    jsr screen_set_cursor
    lda zp_temp4
    ldy #0
    sta (zp_screen_lo),y
    ldx zp_cursor_col
    ldy zp_cursor_row
    jsr vic_blit_pair_body
    pla
    sta zp_cursor_col
    pla
    sta zp_cursor_row
!spca_done:
    rts

screen_put_char_body:
    pha
    txa
    pha
    lda zp_cursor_row
    cmp #SCREEN_ROWS
    bcs !spc_abort+
    lda zp_cursor_col
    cmp #SCREEN_COLS
    bcs !spc_abort+
    jsr screen_set_cursor
    tsx
    lda $0102,x
    ldy #0
    sta (zp_screen_lo),y
    ldx zp_cursor_col
    ldy zp_cursor_row
    jsr vic_blit_pair_body
    inc zp_cursor_col
!spc_abort:
    pla
    tax
    pla
    rts

vic_str_cur_pair:   .byte 0

vic_put_string_finish_body:
#if VIC20_P3DCR
    php
    sei
    ldy zp_cursor_row
    lda screen_row_lo,y
    sta zp_screen_lo
    lda screen_row_hi,y
    sta zp_screen_hi
    lda bmp_row_lo,y
    sta zp_vol_6
    lda bmp_row_hi,y
    sta zp_vol_7
    lda vic_str_start_col
    and #$fe
    sta vic_str_cur_pair
    lda #0
    sta vic_blit_x
!sps_p3_stage:
    ldx vic_blit_x
    ldy vic_str_cur_pair
    lda #0
    sta P3_BLIT_INV,x
    lda (zp_screen_lo),y
    bpl !sps_p3_lok+
    and #$7f
    pha
    lda #$f0
    sta P3_BLIT_INV,x
    pla
!sps_p3_lok:
    sta P3_BLIT_L,x
    iny
    lda (zp_screen_lo),y
    bpl !sps_p3_rok+
    and #$7f
    pha
    lda P3_BLIT_INV,x
    ora #$0f
    sta P3_BLIT_INV,x
    pla
!sps_p3_rok:
    sta P3_BLIT_R,x
    tya
    lsr
    tay
    clc
    lda zp_vol_6
    adc cell_col_off_lo,y
    sta P3_BLIT_DLO,x
    lda zp_vol_7
    adc cell_col_off_hi,y
    sta P3_BLIT_DHI,x
    inc vic_blit_x
    lda vic_str_cur_pair
    clc
    adc #2
    sta vic_str_cur_pair
    lda vic_str_end_col
    and #$fe
    cmp vic_str_cur_pair
    bcs !sps_p3_stage-
    ldx vic_blit_x
    beq !sps_p3_ret+
    dex
    txa
    jsr p3_blit_span_direct
!sps_p3_ret:
    plp
    lda vic_str_new_cursor
    sta zp_cursor_col
    rts
#else
    lda vic_str_start_col
    and #$fe
    sta vic_str_cur_pair
!sps_blit_loop:
    ldx vic_str_cur_pair
    ldy zp_cursor_row
    jsr vic_blit_pair_body
    lda vic_str_cur_pair
    clc
    adc #2
    sta vic_str_cur_pair
    lda vic_str_end_col
    and #$fe
    cmp vic_str_cur_pair
    bcs !sps_blit_loop-

    lda vic_str_new_cursor
    sta zp_cursor_col
    rts
#endif

#if VIC20_P3DCR
// C64 palette index (0..15) -> VIC-20 3-bit hardware Color RAM index (0..7).
// Preserves dark contrast: DGREY ($0B) -> BLUE (6), BROWN ($09) -> RED (2), GREY/LGREY -> CYAN/WHITE.
vic_c64_to_vic20_col:
    .byte $01, $01, $02, $03, $04, $05, $06, $07
    .byte $07, $02, $02, $06, $03, $05, $03, $01

// Compute $1000 + row * 24 into zp_vol_0/1 and $9400 + row * 24 into zp_color_lo/hi for row in A (0..23).
// Clobbers: A, X. Preserves: Y.
vic_nat_row_ptr:
    asl
    asl
    asl                             // A = row*8 (0..184, C=0)
    tax
    asl                             // A = (row*16)&$ff, C = carry
    sta zp_vol_0
    lda #$10
    adc #0
    sta zp_vol_0 + 1
    txa
    adc zp_vol_0
    sta zp_vol_0
    sta zp_color_lo
    bcc !vnrp_ok+
    inc zp_vol_0 + 1
!vnrp_ok:
    lda zp_vol_0 + 1
    clc
    adc #$84
    sta zp_color_hi
    rts

// Write char X, VIC-20 color A (0..7) at col Y -> SCREEN_RAM (zp_screen_lo/hi), $1000 (zp_vol_0/1), $9400 (zp_color_lo/hi).
// Clobbers: A. Preserves: X, Y, zp_vol_0/1, zp_color_lo/hi.
vic_native_write_cell:
    sta (zp_color_lo),y
    txa
    sta (zp_screen_lo),y
    sta (zp_vol_0),y
    rts
#endif

.segment Default

#import "../../../core/6502/numeric_format.s"

screen_flash_at:
#if VIC20_P3DCR
    jsr vic_call_blk3_main
#else
    jsr vic_call_runtime
#endif
    .word vic_screen_flash_at_rt
    rts

.assert "Row table size", screen_row_hi - screen_row_lo, SCREEN_ROWS
.assert "Bitmap row table size", bmp_row_hi - bmp_row_lo, SCREEN_ROWS

// ============================================================
// Cold Screen Routines in VicRuntime (Bank 5 SRAM) / P3DCR places init & clear in VicBlk3Aux
// ============================================================
#if VIC20_P3DCR
.segment VicBlk3Aux
#else
.segment VicRuntime
#endif

vic_screen_init_rt:
    jsr vic_detect_ntsc_pal_rt
#if VIC20_P3DCR
    lda #COL_WHITE
    sta zp_text_color
    jmp vic_enter_native_clear_rt
#else
    lda #$08                        // Black screen + black border
    sta VIC_CRF
    lda #$cc                        // Matrix=$1000, Bitmap=$1000
    sta VIC_CR5
    lda #VIC_COLS_VALUE             // 20 cols, VA9=0 ($1000)
    sta VIC_CR2
    lda #VIC_ROWS_VALUE             // 12 rows, 8x16 cells
    sta VIC_CR3
    lda vic_is_pal
    bne !init_pal+
    lda #VIC_NTSC_HORIZ
    sta VIC_CR0
    lda #VIC_NTSC_VERT
    jmp !set_vert+
!init_pal:
    lda #VIC_PAL_HORIZ
    sta VIC_CR0
    lda #VIC_PAL_VERT
!set_vert:
    sta VIC_CR1

    // Fill VIC screen matrix $1000-$10EF sequentially with char codes $10..$FF
    ldx #0
    lda #$10
!mat_loop:
    sta VIC_SCREEN_MATRIX,x
    clc
    adc #1
    inx
    cpx #240
    bne !mat_loop-

    // Initialize all 240 hardware Color RAM cells ($9400-$94EF) once to White ($01)
    lda #$01
    ldx #0
!col_init:
    sta VIC_HW_COLOR_RAM,x
    inx
    cpx #240
    bne !col_init-

    lda #COL_WHITE
    sta zp_text_color
    jmp vic_screen_clear_rt
#endif

#if VIC20_P3DCR
// Blank via VIC_CR2 = 0 and wait >2 PAL scanlines (~150 cycles) so VIC-I
// latches text_cols = 0 and finishes any active scanline fetch.
vic_p3_blank_scanline:
    lda #0
    sta VIC_CR2
    ldx #30                         // 30 * 5 = 150 cycles > 2 * 71 (PAL)
!vpbs_wait:
    dex
    bne !vpbs_wait-
    rts

// Wait until VIC-I passes raster line 0 ($9004 == 0) and enters line 2+
// ($9004 != 0, still in top vblank) so VIC_CR3 rows are latched at line 0
// cycle 2 and memptr/row_counter are reset before restoring VIC_CR2.
// Bounded timeouts prevent hanging if $9004 is static in mock harnesses.
vic_p3_wait_vblank_top:
    ldx #0
!vpwt_leave0:
    lda VIC_CR4
    bne !vpwt_wait0_init+
    dex
    bne !vpwt_leave0-
    rts
!vpwt_wait0_init:
    ldy #16                         // ~45,000 cycles (> 2 PAL frames)
    ldx #0
!vpwt_wait0:
    lda VIC_CR4
    beq !vpwt_past0_init+
    dex
    bne !vpwt_wait0-
    dey
    bne !vpwt_wait0-
    rts
!vpwt_past0_init:
    ldx #0
!vpwt_past0:
    lda VIC_CR4
    bne !vpwt_done+
    dex
    bne !vpwt_past0-
!vpwt_done:
    rts

// Enter native 24x24 full-color 8x8 character mode ($9005=$C2) and clear shadow/matrix/Color RAM.
vic_enter_native_clear_rt:
    bit vic_native_mode
    bmi !venc_clear+
    jsr vic_p3_blank_scanline
!venc_clear:
    jsr vic_clear_shadow_ram

    // Clear 576 bytes (24x24) of VIC screen matrix ($1000-$123F) to SC_SPACE
    lda #SC_SPACE
    ldx #0
!venc_mat:
    sta VIC_SCREEN_MATRIX,x
    sta VIC_SCREEN_MATRIX + $100,x
    inx
    bne !venc_mat-
    ldx #63
!venc_mat_tail:
    sta VIC_SCREEN_MATRIX + $200,x
    dex
    bpl !venc_mat_tail-

    // Initialize 576 bytes of hardware Color RAM ($9400-$963F) to White ($01)
    lda #$01
    ldx #0
!venc_col:
    sta VIC_HW_COLOR_RAM,x
    sta VIC_HW_COLOR_RAM + $100,x
    inx
    bne !venc_col-
    ldx #63
!venc_col_tail:
    sta VIC_HW_COLOR_RAM + $200,x
    dex
    bpl !venc_col_tail-

    bit vic_native_mode
    bmi !venc_dirty+
    lda #$08
    sta VIC_CRF
    lda #VIC_NAT_CR5_VALUE
    sta VIC_CR5
    lda vic_is_pal
    bne !venc_pal+
    lda #VIC_NAT_NTSC_HORIZ
    ldx #VIC_NTSC_VERT
    bne !venc_hv+
!venc_pal:
    lda #VIC_NAT_PAL_HORIZ
    ldx #VIC_PAL_VERT
!venc_hv:
    sta VIC_CR0
    stx VIC_CR1
    lda #VIC_NAT_ROWS_VALUE
    sta VIC_CR3
    lda #$80
    sta vic_native_mode
    jsr vic_p3_wait_vblank_top
    bit vic_screen_blanked
    bmi !venc_dirty+
    lda #VIC_NAT_COLS_VALUE
    sta VIC_CR2
!venc_dirty:
    lda zp_ui_dirty
    ora #%10000001                  // Force next status_draw to repaint
    sta zp_ui_dirty
    rts

// Restore VIC-I 40x24 bitmap mode ($9005=$CC, $9003=$19) while keeping VIC_CR2=0 until clear completes.
vic_restore_bitmap_vic_regs:
    jsr vic_p3_blank_scanline
    lda #0
    sta vic_native_mode
    lda #$08
    sta VIC_CRF
    lda #$cc
    sta VIC_CR5
    lda vic_is_pal
    bne !vrb_pal+
    lda #VIC_NTSC_HORIZ
    ldx #VIC_NTSC_VERT
    bne !vrb_hv+
!vrb_pal:
    lda #VIC_PAL_HORIZ
    ldx #VIC_PAL_VERT
!vrb_hv:
    sta VIC_CR0
    stx VIC_CR1
    lda #VIC_ROWS_VALUE
    sta VIC_CR3

    ldx #0
    lda #$10
!vrb_mat:
    sta VIC_SCREEN_MATRIX,x
    clc
    adc #1
    inx
    cpx #240
    bne !vrb_mat-

    lda #$01
    ldx #0
!vrb_col:
    sta VIC_HW_COLOR_RAM,x
    inx
    cpx #240
    bne !vrb_col-
    rts
#endif

// Detect PAL (max $9004 >= 140) vs NTSC (max $9004 <= ~130)
// Timed with a bounded 16-bit fallback so mock environments cannot hang.
vic_detect_ntsc_pal_rt:
    lda #0
    sta vic_is_pal
    sta vic_raster_max
    lda #$ff
    sta zp_vol_0
    lda #$20
    sta zp_vol_1
!wait_zero:
    lda VIC_CR4
    beq !in_frame+
    dec zp_vol_0
    bne !wait_zero-
    dec zp_vol_1
    bne !wait_zero-
    rts
!in_frame:
    lda #$ff
    sta zp_vol_0
    lda #$40
    sta zp_vol_1
!wait_active:
    lda VIC_CR4
    cmp #10
    bcs !sample+
    dec zp_vol_0
    bne !wait_active-
    dec zp_vol_1
    bne !wait_active-
    rts
!sample:
    lda VIC_CR4
    beq !done+
    cmp vic_raster_max
    bcc !next+
    sta vic_raster_max
!next:
    dec zp_vol_0
    bne !sample-
    dec zp_vol_1
    bne !sample-
!done:
    lda vic_raster_max
    cmp #140
    bcc !is_ntsc+
    lda #1
    sta vic_is_pal
!is_ntsc:
    rts

vic_raster_max: .byte 0

vic_clear_shadow_ram:
    // Clear 960 bytes of SCREEN_RAM ($0600-$09BF) to $20
    lda #SC_SPACE
    ldx #0
!clr_sh:
    sta SCREEN_RAM,x
    sta SCREEN_RAM + $100,x
    sta SCREEN_RAM + $200,x
    inx
    bne !clr_sh-
    ldx #192
!clr_sh_tail:
    dex
    sta SCREEN_RAM + $300,x
    bne !clr_sh_tail-
    rts

vic_screen_clear_rt:
#if VIC20_P3DCR
    bit vic_native_mode
    bpl !vscr_bmp_ready+
    jsr vic_restore_bitmap_vic_regs
!vscr_bmp_ready:
#endif
    jsr vic_clear_shadow_ram

    // Clear 3,840 bytes ($1100-$1FFF = 15 pages) of VIC bitmap to $00
    lda #>VIC_BITMAP_BASE
    sta zp_vol_0 + 1
    lda #0
    sta zp_vol_0
    tay
!clr_bmp_page:
    sta (zp_vol_0),y
    iny
    bne !clr_bmp_page-
    inc zp_vol_0 + 1
    ldx zp_vol_0 + 1
    cpx #$20
    bne !clr_bmp_page-

#if VIC20_P3DCR
    lda #VIC_ROWS_VALUE
    sta VIC_CR3
    lda VIC_CR2
    bne !vscr_cols_ok+
    jsr vic_p3_wait_vblank_top
    bit vic_screen_blanked
    bmi !vscr_cols_ok+
    lda #VIC_COLS_VALUE
    sta VIC_CR2
!vscr_cols_ok:
#endif
    lda zp_ui_dirty
    ora #%10000001                  // Force next status_draw to repaint
    sta zp_ui_dirty
    rts

#if VIC20_P3DCR
.segment VicBlk3Main
#endif

vic_screen_clear_row_rt:
    cmp #SCREEN_ROWS
    bcs !scr_done+
    stx vic_blit_x
    sta vic_blit_y
    tax
    lda screen_row_lo,x
    sta zp_screen_lo
    lda screen_row_hi,x
    sta zp_screen_hi
    lda #SC_SPACE
    ldy #SCREEN_COLS - 1
!scr_sh:
    sta (zp_screen_lo),y
    dey
    bpl !scr_sh-

    // Zero 8 scanline bytes per cell across 20 cells (stride 16)
    ldx vic_blit_y
    lda bmp_row_lo,x
    sta zp_vol_0
    lda bmp_row_hi,x
    sta zp_vol_0 + 1
    ldx #20
!scr_cell:
    lda #0
    ldy #7
!scr_byte:
    sta (zp_vol_0),y
    dey
    bpl !scr_byte-
    clc
    lda zp_vol_0
    adc #16
    sta zp_vol_0
    bcc !scr_nc+
    inc zp_vol_0 + 1
!scr_nc:
    dex
    bne !scr_cell-
    ldx vic_blit_x
!scr_done:
    rts

#if VIC20_P3DCR
// Flash '*' at (X=row, Y=col) directly in native $1000/$9400 (0 BLK5 swaps).
vic_screen_flash_at_rt:
    cpx #SCREEN_ROWS
    bcs !sfa_ret+
    bit vic_native_mode
    bpl !sfa_ret+
    cpy #VIC_NAT_COLS
    bcc !sfa_nat_go+
!sfa_ret:
    rts
!sfa_nat_go:
    txa
    jsr vic_nat_row_ptr             // zp_vol_0/1 = $1000+row*24, zp_color_lo/hi = $9400+row*24
    lda (zp_vol_0),y
    pha                             // Save char
    lda (zp_color_lo),y
    pha                             // Save color
    lda #$03                        // Cyan
    sta (zp_color_lo),y
    lda #$2a                        // '*'
    sta (zp_vol_0),y
    tya
    pha                             // Preserve column Y across !sfa_delay
    jsr !sfa_delay+
    pla
    tay
    pla                             // Restore color
    sta (zp_color_lo),y
    pla                             // Restore char
    sta (zp_vol_0),y
    rts

!sfa_delay:
    ldx #$10
!sfa_outer:
    jsr hal_sound_update
    ldy #0
!sfa_inner:
    dey
    bne !sfa_inner-
    dex
    bne !sfa_outer-
    rts

// Clear A (0..23) in SCREEN_RAM (cols 0..39) and native $1000/$9400 (cols 0..23).
// Preserves: X, Y.
vic_native_clear_row:
    cmp #SCREEN_ROWS
    bcc !vncr_ok+
    rts
!vncr_ok:
    stx vic_blit_x
    sty vic_blit_y
    pha
    tax
    lda screen_row_lo,x
    sta zp_screen_lo
    lda screen_row_hi,x
    sta zp_screen_hi
    lda #SC_SPACE
    ldy #SCREEN_COLS - 1
!vncr_sh:
    sta (zp_screen_lo),y
    dey
    bpl !vncr_sh-
    pla
    jsr vic_nat_row_ptr
    ldx #SC_SPACE
    ldy #VIC_NAT_COLS - 1
!vncr_nat:
    lda #$01                        // White default Color RAM
    jsr vic_native_write_cell
    dey
    bpl !vncr_nat-
    ldx vic_blit_x
    ldy vic_blit_y
    rts

// Write A at (X=col, Y=row) without moving cursor in 24x24 native mode.
vic_native_put_char_at:
    cpy #SCREEN_ROWS
    bcs !vnpca_done+
    cpx #VIC_NAT_COLS
    bcs !vnpca_done+
    sta zp_temp4
    lda zp_cursor_row
    pha
    lda zp_cursor_col
    pha
    sty zp_cursor_row
    stx zp_cursor_col
    lda zp_temp4
    jsr vic_native_put_char
    pla
    sta zp_cursor_col
    pla
    sta zp_cursor_row
!vnpca_done:
    rts

// Set zp_screen_lo/hi = SCREEN_RAM + zp_cursor_row*40 and zp_vol_0/1 = $1000 + zp_cursor_row*24.
// Clobbers: A, X. Preserves: Y.
vic_nat_cursor_row_ptrs:
    ldx zp_cursor_row
    lda screen_row_lo,x
    sta zp_screen_lo
    lda screen_row_hi,x
    sta zp_screen_hi
    txa
    jmp vic_nat_row_ptr

// Write A at (zp_cursor_row, zp_cursor_col) and advance zp_cursor_col in 24x24 native mode.
// Preserves: X.
vic_native_put_char:
    pha
    txa
    pha
    lda zp_cursor_row
    cmp #SCREEN_ROWS
    bcs !vnpc_done+
    lda zp_cursor_col
    cmp #VIC_NAT_COLS
    bcs !vnpc_done+
    jsr vic_nat_cursor_row_ptrs
    lda zp_text_color
    and #$0f
    tax
    lda vic_c64_to_vic20_col,x
    pha
    tsx
    lda $0103,x                     // Original char A
    tax
    pla                             // VIC-20 color
    ldy zp_cursor_col
    jsr vic_native_write_cell
    inc zp_cursor_col
!vnpc_done:
    pla
    tax
    pla
    rts

// Write 0-terminated string at (zp_cursor_row, zp_cursor_col) in 24x24 native mode.
// Row 0 col 0 strings > 24 chars word-wrap cleanly onto Row 1 and record msg_row1_col.
vic_native_put_string:
    lda zp_cursor_row
    cmp #SCREEN_ROWS
    bcc !vnps_rok+
    rts
!vnps_rok:
    cmp #1
    bne !vnps_chk0+
    lda zp_cursor_col
    cmp #18                         // Clamp Row 1 -more- into cols 17..23
    bcc !vnps_go+
    lda #17
    sta zp_cursor_col
!vnps_go:
    jmp !vnps_single+
!vnps_chk0:
    tax
    bne !vnps_go-
    lda zp_cursor_col
    bne !vnps_go-
    ldy #0
!vnps_len:
    lda (zp_ptr0),y
    beq !vnps_gotlen+
    iny
    cpy #40
    bcc !vnps_len-
!vnps_gotlen:
    cpy #VIC_NAT_COLS + 1
    bcc !vnps_go-

    // Find last space in 12..24
    ldy #VIC_NAT_COLS
!vnps_sp:
    lda (zp_ptr0),y
    cmp #SC_SPACE
    beq !vnps_split_ok+
    dey
    cpy #12
    bcs !vnps_sp-
    ldy #VIC_NAT_COLS
!vnps_split_ok:
    sty zp_temp4
    jsr vic_nat_cursor_row_ptrs
    lda zp_text_color
    and #$0f
    tax
    lda vic_c64_to_vic20_col,x
    sta vic_blit_x
    ldy #0
!vnps_w0:
    cpy zp_temp4
    bcs !vnps_w0_done+
    lda (zp_ptr0),y
    tax
    lda vic_blit_x
    jsr vic_native_write_cell
    iny
    bne !vnps_w0-
!vnps_w0_done:
    lda (zp_ptr0),y
    cmp #SC_SPACE
    bne !vnps_r1+
    iny
!vnps_r1:
    lda zp_ptr0
    pha
    lda zp_ptr0_hi
    pha
    clc
    tya
    adc zp_ptr0
    sta zp_ptr0
    bcc !vnps_r1p+
    inc zp_ptr0_hi
!vnps_r1p:
    lda #1
    jsr vic_native_clear_row
    lda #1
    sta zp_cursor_row
    lda #0
    sta zp_cursor_col
    jsr !vnps_single+
    lda zp_cursor_col
    sta msg_row1_col
    pla
    sta zp_ptr0_hi
    pla
    sta zp_ptr0
    rts

!vnps_single:
    lda zp_cursor_col
    cmp #VIC_NAT_COLS
    bcc !vnps_sok+
    rts
!vnps_sok:
    jsr vic_nat_cursor_row_ptrs
    lda zp_text_color
    and #$0f
    tax
    lda vic_c64_to_vic20_col,x
    sta vic_blit_x
    ldy zp_cursor_col
    lda zp_ptr0
    sta zp_vol_2
    lda zp_ptr0_hi
    sta zp_vol_2 + 1
    // Adjust zp_vol_2 back by zp_cursor_col so Y indexes both source and screen row
    sec
    lda zp_vol_2
    sbc zp_cursor_col
    sta zp_vol_2
    bcs !vnps_lp+
    dec zp_vol_2 + 1
!vnps_lp:
    cpy #VIC_NAT_COLS
    bcs !vnps_done+
    lda (zp_vol_2),y
    beq !vnps_done+
    tax
    lda vic_blit_x
    jsr vic_native_write_cell
    iny
    bne !vnps_lp-
!vnps_done:
    sty zp_cursor_col
    rts
#else
vic_screen_flash_at_rt:
    cpx #SCREEN_ROWS
    bcc !sfa_row_ok+
    rts
!sfa_row_ok:
    cpy #SCREEN_COLS
    bcc !sfa_col_ok+
    rts
!sfa_col_ok:
    stx sfa_save_row
    sty sfa_save_col

    // Save shadow char
    lda screen_row_lo,x
    sta zp_ptr0
    lda screen_row_hi,x
    sta zp_ptr0_hi
    lda (zp_ptr0),y
    sta sfa_save_char

    // Draw '*' flash marker
    lda #$2a                        // '*'
    ldx sfa_save_col
    ldy sfa_save_row
    jsr screen_put_char_at

    // Brief visible delay (~20 ms)
    ldx #$10
!sfa_outer:
    ldy #0
!sfa_inner:
    dey
    bne !sfa_inner-
    dex
    bne !sfa_outer-

    // Restore shadow char and re-blit glyph pair
    ldx sfa_save_row
    lda screen_row_lo,x
    sta zp_ptr0
    lda screen_row_hi,x
    sta zp_ptr0_hi
    ldy sfa_save_col
    lda sfa_save_char
    sta (zp_ptr0),y
    ldx sfa_save_col
    ldy sfa_save_row
    jmp vic_blit_pair

sfa_save_row:   .byte 0
sfa_save_col:   .byte 0
sfa_save_char:  .byte 0
#endif

.segment Default
