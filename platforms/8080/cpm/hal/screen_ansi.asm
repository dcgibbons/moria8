; screen_ansi.asm — Pure Intel 8080 80x24 dual-shadow ADM-3A / ANSI diff renderer.
;
; Requires main.asm to INCLUDE "memory.inc", "defs.inc", "state.inc",
; "cpu_helpers.asm", "bdos_io.asm", and "huffman.asm" (sgr_lut).
; Assembled with sjasmplus v1.24.0 (pure 0xNN hex syntax).

    EXPORT screen_init
    EXPORT screen_hard_clear
    EXPORT screen_clear
    EXPORT screen_clear_row
    EXPORT screen_put_char
    EXPORT screen_put_str
    EXPORT screen_flush
    EXPORT screen_set_cursor
    EXPORT busy_corner_begin
    EXPORT busy_corner_tick
    EXPORT busy_corner_end

BUSY_CORNER_ROW     EQU 23
BUSY_CORNER_COL     EQU 78

SCREEN_DEFAULT_ATTR EQU COL_LGREY   ; 0x0F logical light grey (ANSI SGR 0 fg 37)

; ---------------------------------------------------------------------------
; screen_init — Clear shadow buffers cleanly and invalidate cursor/SGR cache.
; Clobbers: AF, BC, DE, HL
; ---------------------------------------------------------------------------
screen_init:
    CALL _screen_fill_shadows_clean
    XOR  A
    LD   (screen_cursor_valid), A
    INC  A
    LD   (busy_screen_ready), A
    LD   A, 0xFF
    LD   (screen_emit_sgr), A
    RET

; ---------------------------------------------------------------------------
; screen_hard_clear — Reset terminal SGR (ESC[0m), clear screen, reset shadows
; to clean spaces with dirty=0, and reset emit cursor (0,0).
; Clobbers: AF, BC, DE, HL
; ---------------------------------------------------------------------------
screen_hard_clear:
    LD   A, (abi_term_mode)
    OR   A
    JP   Z, .hc_adm3a
    LD   HL, .str_hard_clear    ; ESC[0m MUST precede ESC[2J
    CALL bdos_puts_asciiz
    JP   .hc_shadows
.hc_adm3a:
    LD   A, 0x1A                ; ADM-3A clear screen + home cursor
    CALL bdos_rawio_putc
.hc_shadows:
    CALL _screen_fill_shadows_clean
    XOR  A
    LD   (busy_drawn), A
    LD   (screen_emit_row), A
    LD   (screen_emit_col), A
    LD   B, A
    INC  A
    LD   (screen_cursor_valid), A
    LD   A, (abi_monochrome)
    OR   A
    LD   A, B
    JP   NZ, .hc_sgr_set
    LD   A, SCREEN_DEFAULT_ATTR
.hc_sgr_set:
    LD   (screen_emit_sgr), A
    RET

.str_hard_clear:
    DB   KEY_ESC, "[0m", KEY_ESC, "[2J", KEY_ESC, "[H", 0

; Internal: fill cpm_char_shadow with ' ' and cpm_color_shadow with clean default attr.
_screen_fill_shadows_clean:
    LD   HL, CPM_CHAR_SHADOW_BASE
    LD   BC, CPM_CHAR_SHADOW_SIZE
    LD   A, ' '
    CALL memset_hl_bc_a
    LD   HL, CPM_COLOR_SHADOW_BASE
    LD   BC, CPM_COLOR_SHADOW_SIZE
    LD   A, SCREEN_DEFAULT_ATTR
    JP   memset_hl_bc_a

; ---------------------------------------------------------------------------
; screen_clear — Set every cell to (' ', SCREEN_DEFAULT_ATTR), marking changed
; cells with CPM_ATTR_DIRTY.
; Clobbers: AF, BC, DE, HL
; ---------------------------------------------------------------------------
screen_clear:
    LD   HL, CPM_CHAR_SHADOW_BASE
    LD   DE, CPM_COLOR_SHADOW_BASE
    LD   BC, SCREEN_CELLS
.clr_loop:
    LD   A, (HL)
    CP   ' '
    JP   NZ, .clr_mark
    LD   A, (DE)
    AND  0x7F
    CP   SCREEN_DEFAULT_ATTR
    JP   Z, .clr_next
.clr_mark:
    LD   (HL), ' '
    LD   A, SCREEN_DEFAULT_ATTR | CPM_ATTR_DIRTY
    LD   (DE), A
.clr_next:
    INC  HL
    INC  DE
    DEC  BC
    LD   A, B
    OR   C
    JP   NZ, .clr_loop
    RET

; ---------------------------------------------------------------------------
; screen_clear_row — Clear row B (0..23), marking changed cells CPM_ATTR_DIRTY.
; Input:  B = row (0..23)
; Clobbers: AF, BC, DE, HL
; ---------------------------------------------------------------------------
screen_clear_row:
    LD   A, B
    CP   SCREEN_ROWS
    RET  NC
    CALL _screen_calc_row_offset
    LD   DE, CPM_CHAR_SHADOW_BASE
    ADD  HL, DE
    PUSH HL
    LD   DE, CPM_CHAR_SHADOW_SIZE
    ADD  HL, DE
    EX   DE, HL                 ; DE = &cpm_color_shadow[row * 80]
    POP  HL                     ; HL = &cpm_char_shadow[row * 80]
    LD   B, SCREEN_COLS
.crow_loop:
    LD   A, (HL)
    CP   ' '
    JP   NZ, .crow_mark
    LD   A, (DE)
    AND  0x7F
    CP   SCREEN_DEFAULT_ATTR
    JP   Z, .crow_next
.crow_mark:
    LD   (HL), ' '
    LD   A, SCREEN_DEFAULT_ATTR | CPM_ATTR_DIRTY
    LD   (DE), A
.crow_next:
    INC  HL
    INC  DE
    DEC  B
    JP   NZ, .crow_loop
    RET

; ---------------------------------------------------------------------------
; screen_put_char — Write one cell if (char, attr & 0x7F) changed; sets dirty bit.
; Input:  B = row (0..23), C = col (0..79), A = ASCII char, E = attr (0..0x7F)
; Clobbers: AF, BC, DE, HL
; ---------------------------------------------------------------------------
screen_put_char:
    PUSH AF
    LD   A, B
    CP   SCREEN_ROWS
    JP   NC, .put_oob
    LD   A, C
    CP   SCREEN_COLS
    JP   NC, .put_oob
    LD   A, B
    CALL _screen_calc_row_offset
    LD   B, 0
    ADD  HL, BC
    LD   BC, CPM_CHAR_SHADOW_BASE
    ADD  HL, BC                 ; HL = &cpm_char_shadow[idx]
    LD   A, E
    AND  0x7F
    LD   C, A                   ; C = attr & 0x7F
    POP  AF
    LD   B, A                   ; B = char
    LD   DE, CPM_CHAR_SHADOW_SIZE
    LD   A, (HL)
    CP   B
    JP   NZ, .put_changed
    ADD  HL, DE                 ; HL = &cpm_color_shadow[idx]
    LD   A, (HL)
    AND  0x7F
    CP   C
    RET  Z
    LD   A, C
    OR   CPM_ATTR_DIRTY
    LD   (HL), A
    RET
.put_changed:
    LD   (HL), B
    ADD  HL, DE
    LD   A, C
    OR   CPM_ATTR_DIRTY
    LD   (HL), A
    RET
.put_oob:
    POP  AF
    RET

; ---------------------------------------------------------------------------
; screen_put_str — Write NUL-terminated string starting at (B, C), clipped at col 79.
; Input:  B = row (0..23), C = col (0..79), E = attr (0..0x7F), HL = NUL string
; Clobbers: AF, BC, DE, HL
; ---------------------------------------------------------------------------
screen_put_str:
    LD   A, B
    CP   SCREEN_ROWS
    RET  NC
    LD   A, C
    CP   SCREEN_COLS
    RET  NC
    PUSH HL                     ; [str]
    LD   A, B
    CALL _screen_calc_row_offset
    LD   B, 0
    ADD  HL, BC                 ; HL = row * 80 + col
    LD   A, SCREEN_COLS
    SUB  C
    LD   (pstr_rem), A
    LD   A, E
    AND  0x7F
    LD   (pstr_attr), A
    LD   DE, CPM_CHAR_SHADOW_BASE
    ADD  HL, DE                 ; HL = &cpm_char_shadow[idx]
    LD   D, H
    LD   E, L                   ; DE = char_shadow
    LD   BC, CPM_CHAR_SHADOW_SIZE
    ADD  HL, BC
    EX   DE, HL                 ; HL = char_shadow, DE = color_shadow
    POP  BC                     ; BC = str
.pstr_loop:
    LD   A, (BC)
    OR   A
    RET  Z
    CP   (HL)
    JP   NZ, .pstr_diff
    LD   A, (DE)
    AND  0x7F
    PUSH HL
    LD   HL, pstr_attr
    CP   (HL)
    POP  HL
    JP   Z, .pstr_next
    LD   A, (pstr_attr)
    OR   CPM_ATTR_DIRTY
    LD   (DE), A
    JP   .pstr_next
.pstr_diff:
    LD   (HL), A
    LD   A, (pstr_attr)
    OR   CPM_ATTR_DIRTY
    LD   (DE), A
.pstr_next:
    INC  HL
    INC  DE
    INC  BC
    LD   A, (pstr_rem)
    DEC  A
    LD   (pstr_rem), A
    JP   NZ, .pstr_loop
    RET

; ---------------------------------------------------------------------------
; screen_flush — Differential ANSI/ADM-3A flush of all dirty shadow cells.
; Clobbers: AF, BC, DE, HL
; ---------------------------------------------------------------------------
screen_flush:
    LD   HL, CPM_COLOR_SHADOW_BASE
    LD   D, 0                   ; D = row (0..23)
.fl_row_loop:
    LD   B, SCREEN_COLS         ; B = 80..1 (col = 80 - B)
.fl_col_loop:
    LD   A, (HL)
    OR   A                      ; test bit 7 (dirty flag)
    JP   M, .fl_dirty
.fl_clean:
    INC  HL
    DEC  B
    JP   NZ, .fl_col_loop
    INC  D
    LD   A, D
    CP   SCREEN_ROWS
    JP   NZ, .fl_row_loop
    RET

.fl_dirty:
    LD   C, A                   ; C = raw color byte (bit 7 = 1)
    AND  0x7F
    LD   (HL), A                ; clear dirty bit
    PUSH HL                     ; [color_ptr]
    PUSH DE                     ; [color_ptr, row]
    PUSH BC                     ; [color_ptr, row, B=rem / C=raw]
    LD   A, SCREEN_COLS
    SUB  B
    LD   E, A                   ; D = row, E = col
    LD   A, C
    AND  0x7F
    PUSH AF                     ; save attr & 0x7F
    LD   BC, -CPM_CHAR_SHADOW_SIZE
    ADD  HL, BC                 ; HL = &cpm_char_shadow[idx]
    LD   B, (HL)                ; B = char byte
    POP  AF
    LD   C, A                   ; C = attr & 0x7F

    ; Clamp char to printable ASCII [0x20..0x7E]
    LD   A, B
    CP   0x20
    JP   C, .fl_bad_ch
    CP   0x7F
    JP   C, .fl_ch_ok
.fl_bad_ch:
    LD   B, ' '
.fl_ch_ok:

    ; Check if cursor is already tracked at (D, E)
    LD   A, (screen_cursor_valid)
    OR   A
    JP   Z, .fl_need_cup
    LD   A, (screen_emit_row)
    CP   D
    JP   NZ, .fl_need_cup
    LD   A, (screen_emit_col)
    CP   E
    JP   Z, .fl_cur_ok
.fl_need_cup:
    PUSH BC
    LD   B, D
    LD   C, E
    CALL _screen_emit_cup
    POP  BC
.fl_cur_ok:

    ; ADM-3A emits no SGR/attribute escapes
    LD   A, (abi_term_mode)
    OR   A
    JP   Z, .fl_sgr_ok

    LD   A, (abi_monochrome)
    OR   A
    JP   Z, .fl_color_attr
    LD   A, C
    AND  CPM_ATTR_BOLD | CPM_ATTR_REVERSE
    JP   .fl_chk_sgr
.fl_color_attr:
    LD   A, C
    AND  CPM_ATTR_COLOR_MASK | CPM_ATTR_BOLD | CPM_ATTR_REVERSE
.fl_chk_sgr:
    LD   HL, screen_emit_sgr
    CP   (HL)
    JP   Z, .fl_sgr_ok
    LD   H, (HL)                ; H = previous SGR state
    LD   (screen_emit_sgr), A
    CALL _screen_emit_sgr       ; A = new_attr, H = prev_sgr
.fl_sgr_ok:

    LD   A, B
    CALL bdos_rawio_putc

    ; Update cursor tracker; invalidate after col 79 (VT100 xenl deferred wrap)
    LD   A, E
    CP   SCREEN_COLS - 1
    JP   Z, .fl_col79
    INC  A
    LD   (screen_emit_col), A
    LD   A, D
    LD   (screen_emit_row), A
    LD   A, 1
    LD   (screen_cursor_valid), A
    JP   .fl_next_cell
.fl_col79:
    XOR  A
    LD   (screen_cursor_valid), A
.fl_next_cell:
    POP  BC
    POP  DE
    POP  HL
    JP   .fl_clean

; ---------------------------------------------------------------------------
; screen_set_cursor — Position physical terminal cursor for prompt placement.
; Input:  B = row (0..23), C = col (0..79)
; Clobbers: AF, HL
; ---------------------------------------------------------------------------
screen_set_cursor:
    LD   A, B
    CP   SCREEN_ROWS
    RET  NC
    LD   A, C
    CP   SCREEN_COLS
    RET  NC
    CALL _screen_emit_cup
    LD   A, B
    LD   (screen_emit_row), A
    LD   A, C
    LD   (screen_emit_col), A
    LD   A, 1
    LD   (screen_cursor_valid), A
    RET

; ---------------------------------------------------------------------------
; Internal Helpers
; ---------------------------------------------------------------------------

; Input: A = row (0..23). Output: HL = row * 80. Preserves: BC, DE
_screen_calc_row_offset:
    PUSH DE
    LD   L, A
    LD   H, 0
    ADD  HL, HL
    ADD  HL, HL
    ADD  HL, HL
    ADD  HL, HL
    LD   E, L
    LD   D, H                   ; DE = row * 16
    ADD  HL, HL
    ADD  HL, HL                 ; HL = row * 64
    ADD  HL, DE                 ; HL = row * 80
    POP  DE
    RET

_screen_emit_csi:
    LD   A, KEY_ESC
    CALL bdos_rawio_putc
    LD   A, '['
    JP   bdos_rawio_putc

; Emit cursor positioning for B = row (0..23), C = col (0..79).
; Preserves: BC, DE, HL
_screen_emit_cup:
    LD   A, (abi_term_mode)
    OR   A
    JP   NZ, .cup_ansi
    LD   A, KEY_ESC
    CALL bdos_rawio_putc
    LD   A, '='
    CALL bdos_rawio_putc
    LD   A, B
    ADD  A, 0x20
    CALL bdos_rawio_putc
    LD   A, C
    ADD  A, 0x20
    JP   bdos_rawio_putc
.cup_ansi:
    CALL _screen_emit_csi
    LD   A, B
    INC  A
    CALL _screen_emit_dec_u8
    LD   A, ';'
    CALL bdos_rawio_putc
    LD   A, C
    INC  A
    CALL _screen_emit_dec_u8
    LD   A, 'H'
    JP   bdos_rawio_putc

; Emit ANSI SGR for A = new_eff_attr, H = old_eff_sgr (0xFF if unknown).
; Preserves: BC, DE
_screen_emit_sgr:
    PUSH BC
    LD   L, A
    CALL _screen_emit_csi
    LD   A, (abi_monochrome)
    OR   A
    JP   Z, .sgr_color

    LD   A, L
    OR   A
    JP   NZ, .sgr_mono_nonzero
    LD   A, '0'
    CALL bdos_rawio_putc
    JP   .sgr_end
.sgr_mono_nonzero:
    CP   CPM_ATTR_REVERSE
    JP   NZ, .sgr_mono_full
    LD   A, H
    OR   A
    JP   NZ, .sgr_mono_full
    LD   A, '7'
    CALL bdos_rawio_putc
    JP   .sgr_end
.sgr_mono_full:
    LD   A, '0'
    CALL bdos_rawio_putc
    JP   .sgr_mods

.sgr_color:
    LD   A, H
    CP   0xFF
    JP   Z, .sgr_reset_prefix
    OR   L
    AND  CPM_ATTR_BOLD | CPM_ATTR_REVERSE
    JP   Z, .sgr_emit_fg
.sgr_reset_prefix:
    LD   A, '0'
    CALL bdos_rawio_putc
    LD   A, ';'
    CALL bdos_rawio_putc
.sgr_emit_fg:
    LD   A, L
    AND  CPM_ATTR_COLOR_MASK
    PUSH HL
    LD   H, 0
    LD   L, A
    LD   BC, sgr_lut
    ADD  HL, BC
    LD   A, (HL)
    POP  HL
    CALL _screen_emit_dec_u8
.sgr_mods:
    LD   A, L
    AND  CPM_ATTR_BOLD
    JP   Z, .sgr_chk_rev
    LD   A, ';'
    CALL bdos_rawio_putc
    LD   A, '1'
    CALL bdos_rawio_putc
.sgr_chk_rev:
    LD   A, L
    AND  CPM_ATTR_REVERSE
    JP   Z, .sgr_end
    LD   A, ';'
    CALL bdos_rawio_putc
    LD   A, '7'
    CALL bdos_rawio_putc
.sgr_end:
    LD   A, 'm'
    CALL bdos_rawio_putc
    POP  BC
    RET

; Emit unsigned byte A (0..99) as 1 or 2 ASCII digits. Preserves: BC, DE, HL
_screen_emit_dec_u8:
    PUSH BC
    LD   C, '0'
.dec_tens:
    CP   10
    JP   C, .dec_ones
    SUB  10
    INC  C
    JP   .dec_tens
.dec_ones:
    PUSH AF
    LD   A, C
    CP   '0'
    JP   Z, .dec_skip_tens
    CALL bdos_rawio_putc
.dec_skip_tens:
    POP  AF
    ADD  A, '0'
    CALL bdos_rawio_putc
    POP  BC
    RET

; ---------------------------------------------------------------------------
; Bottom-right corner busy spinner (23, 78). Never touches shadow buffers or
; terminal col 79 (avoids VT100 xenl wrap / ADM-3A auto-scroll).
; Pure Intel 8080 instructions. Preserves: AF, BC, DE, HL.
; ---------------------------------------------------------------------------
busy_corner_begin:
    PUSH AF
    PUSH HL
    LD   HL, busy_depth
    INC  (HL)
    POP  HL
    POP  AF
    RET

busy_corner_tick:
    PUSH AF
    LD   A, (busy_screen_ready)
    OR   A
    JP   Z, .bct_ret
    LD   A, (busy_depth)
    OR   A
    JP   Z, .bct_ret
    PUSH HL
    PUSH DE
    PUSH BC
    LD   HL, busy_frame
    LD   A, (HL)
    INC  A
    AND  0x03
    LD   (HL), A
    LD   E, A
    LD   D, 0
    LD   HL, .spin_chars
    ADD  HL, DE
    LD   A, (HL)
    LD   (busy_drawn), A
    CALL _busy_emit_corner
    POP  BC
    POP  DE
    POP  HL
.bct_ret:
    POP  AF
    RET
.spin_chars:
    DB   "-\\|/"

busy_corner_end:
    PUSH AF
    LD   A, (busy_depth)
    OR   A
    JP   Z, .bce_ret
    DEC  A
    LD   (busy_depth), A
    JP   NZ, .bce_ret
    LD   A, (busy_drawn)
    OR   A
    JP   Z, .bce_ret
    XOR  A
    LD   (busy_drawn), A
    LD   A, (busy_screen_ready)
    OR   A
    JP   Z, .bce_ret
    PUSH HL
    PUSH DE
    PUSH BC
    LD   A, ' '
    CALL _busy_emit_corner
    POP  BC
    POP  DE
    POP  HL
.bce_ret:
    POP  AF
    RET

_busy_emit_corner:
    PUSH AF
    LD   A, (abi_term_mode)
    OR   A
    JP   Z, .bec_cup
    LD   A, (abi_monochrome)
    OR   A
    LD   B, 0x00
    JP   NZ, .bec_chk_sgr
    LD   B, SCREEN_DEFAULT_ATTR
.bec_chk_sgr:
    LD   A, (screen_emit_sgr)
    CP   B
    JP   Z, .bec_cup
    LD   A, B
    LD   (screen_emit_sgr), A
    CALL _screen_emit_csi
    LD   A, '0'
    CALL bdos_rawio_putc
    LD   A, 'm'
    CALL bdos_rawio_putc
.bec_cup:
    LD   B, BUSY_CORNER_ROW
    LD   C, BUSY_CORNER_COL
    CALL _screen_emit_cup
    POP  AF
    CALL bdos_rawio_putc
    XOR  A
    LD   (screen_cursor_valid), A
    RET
