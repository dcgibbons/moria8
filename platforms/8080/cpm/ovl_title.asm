; ovl_title.asm — Moria8 CP/M 8080 Title Screen Overlay (OVL_TITLE, DAT slot 12).
;
; Pure Intel 8080 assembly (zero Z80-only instructions).
; Streams DAT_ID_TITLE_ART, displays version and [ADM-3A]/[Color]/[Mono] badge,
; handles M (3-way terminal mode toggle), A (nested OVL_LEGAL), and Q/ESC exit.

    DEVICE NOSLOT64K

    INCLUDE "memory.inc"
    INCLUDE "defs.inc"
    INCLUDE "dat_toc.inc"
    INCLUDE "main_exp.inc"

    ORG  OVL_WINDOW_BASE        ; 0x5600

ovl_start:
    JP   ovl_title_enter

ovl_title_enter:
    CALL ovl_title_draw_screen

ovl_title_loop:
    CALL input_get_key
    CP   KEY_ESC
    JP   Z, .do_quit

    CP   'a'
    JP   C, .chk_cmd
    CP   'z' + 1
    JP   NC, .chk_cmd
    AND  0xDF

.chk_cmd:
    CP   'Q'
    JP   Z, .do_quit
    CP   'A'
    JP   Z, .do_legal
    CP   'M'
    JP   Z, .do_mono_toggle
    CP   'N'
    JP   Z, .do_new_game
    CP   'L'
    JP   Z, .do_load_game
    CP   'D'
    JP   Z, .do_disk_setup
    JP   ovl_title_loop

.do_quit:
    XOR  A
    RET

.do_legal:
    XOR  A
    LD   (legal_entry_mode), A
    CALL tramp_legal_viewer
    JP   C, .legal_err
    JP   .toggle_redraw

.legal_err:
    LD   B, INPUT_ROW
    CALL screen_clear_row
    LD   B, INPUT_ROW
    LD   C, (SCREEN_COLS - (ovl_title_legal_err_end - ovl_title_legal_err_msg)) / 2
    LD   E, COL_RED
    LD   HL, ovl_title_legal_err_msg
    CALL screen_put_str
    CALL screen_flush
    LD   B, INPUT_ROW
    LD   C, 54
    CALL screen_set_cursor
    JP   ovl_title_loop

.do_mono_toggle:
    LD   A, (abi_term_mode)
    OR   A
    JP   Z, .toggle_to_color
    LD   A, (abi_monochrome)
    OR   A
    JP   Z, .toggle_to_mono
    XOR  A
    LD   (abi_term_mode), A
    LD   A, 1
    LD   (abi_monochrome), A
    JP   .toggle_redraw
.toggle_to_color:
    LD   A, 1
    LD   (abi_term_mode), A
    XOR  A
    LD   (abi_monochrome), A
    JP   .toggle_redraw
.toggle_to_mono:
    LD   A, 1
    LD   (abi_monochrome), A
.toggle_redraw:
    CALL screen_hard_clear
    JP   ovl_title_enter

.do_new_game:
    CALL sound_bell
    LD   A, 1
    OR   A
    RET

.do_load_game:
    CALL sound_bell
    LD   A, 2
    OR   A
    RET

.do_disk_setup:
    CALL tramp_disk_setup
    JP   .toggle_redraw

ovl_title_draw_screen:
    CALL screen_clear

    CALL ovl_title_draw_art

    ; Decode Huffman greeting check on row 17 (exercises pure-8080 Huffman LRU)
    LD   A, 0
    LD   DE, line_buf
    CALL huff_decode_string

    LD   B, 18
    LD   C, (SCREEN_COLS - (ovl_title_menu_end - ovl_title_menu_str)) / 2
    LD   E, COL_WHITE
    LD   HL, ovl_title_menu_str
    CALL screen_put_str

    LD   A, (disk_setup_done)
    OR   A
    JP   Z, .skip_save_drv
    LD   B, 21
    LD   C, 35
    LD   E, COL_CYAN
    LD   HL, ovl_title_save_ind_pfx
    CALL screen_put_str
    LD   A, (abi_save_drive)
    ADD  A, 'A'
    LD   B, 21
    LD   C, 42
    LD   E, COL_CYAN
    CALL screen_put_char
    LD   B, 21
    LD   C, 43
    LD   E, COL_CYAN
    LD   HL, ovl_title_save_ind_sfx
    CALL screen_put_str
.skip_save_drv:

    LD   B, 23
    LD   C, 24
    LD   E, COL_DGREY
    LD   HL, ovl_title_sysinfo_pfx
    CALL screen_put_str

    LD   A, (abi_program_drive)
    ADD  A, 'A'
    LD   B, 23
    LD   C, 44
    LD   E, COL_DGREY
    CALL screen_put_char

    LD   B, 23
    LD   C, 45
    LD   E, COL_DGREY
    LD   HL, ovl_title_drv_sep
    CALL screen_put_str

    LD   A, (abi_term_mode)
    OR   A
    JP   NZ, .draw_ansi_badge
    LD   HL, ovl_title_badge_adm3a
    JP   .draw_badge
.draw_ansi_badge:
    LD   A, (abi_monochrome)
    OR   A
    JP   NZ, .draw_mono_badge
    LD   HL, ovl_title_badge_color
    JP   .draw_badge
.draw_mono_badge:
    LD   HL, ovl_title_badge_mono
.draw_badge:
    LD   B, 23
    LD   C, 48
    LD   E, COL_DGREY | CPM_ATTR_REVERSE
    CALL screen_put_str

    CALL screen_flush
    LD   B, INPUT_ROW
    LD   C, 40
    JP   screen_set_cursor

ovl_title_draw_art:
    LD   A, DAT_ID_TITLE_ART
    CALL dat_get_cold_byte_len
    JP   C, .art_err
    LD   A, H
    OR   L
    JP   Z, .art_err

    LD   (ovl_title_bytes_rem), HL
    LD   HL, 0
    LD   (ovl_title_cur_rec), HL
    LD   A, CPM_RECORD_SIZE
    LD   (ovl_title_rec_pos), A

.art_seg_loop:
    CALL ovl_title_next_art_byte
    RET  C
    CP   0xFF
    RET  Z
    LD   (ovl_title_seg_row), A

    CALL ovl_title_next_art_byte
    RET  C
    LD   (ovl_title_seg_col), A

    CALL ovl_title_next_art_byte
    RET  C
    LD   (ovl_title_seg_colr), A

    CALL ovl_title_next_art_byte
    RET  C
    OR   A
    JP   Z, .art_seg_loop
    LD   (ovl_title_seg_len), A

.art_char_loop:
    CALL ovl_title_next_art_byte
    RET  C
    LD   D, A
    LD   A, (ovl_title_seg_row)
    LD   B, A
    LD   A, (ovl_title_seg_col)
    LD   C, A
    INC  A
    LD   (ovl_title_seg_col), A
    LD   A, (ovl_title_seg_colr)
    LD   E, A
    LD   A, D
    CALL screen_put_char
    LD   A, (ovl_title_seg_len)
    DEC  A
    LD   (ovl_title_seg_len), A
    JP   NZ, .art_char_loop
    JP   .art_seg_loop

.art_err:
    LD   B, 12
    LD   C, 25
    LD   E, COL_RED
    LD   HL, ovl_title_art_err_str
    JP   screen_put_str

ovl_title_next_art_byte:
    LD   HL, (ovl_title_bytes_rem)
    LD   A, H
    OR   L
    JP   NZ, .has_bytes
    SCF
    RET
.has_bytes:
    DEC  HL
    LD   (ovl_title_bytes_rem), HL

    LD   A, (ovl_title_rec_pos)
    CP   CPM_RECORD_SIZE
    JP   C, .buf_ready

    LD   A, DAT_ID_TITLE_ART
    LD   HL, (ovl_title_cur_rec)
    EX   DE, HL
    LD   HL, cpm_dma_buf
    CALL dat_read_slot_record
    RET  C
    LD   HL, (ovl_title_cur_rec)
    INC  HL
    LD   (ovl_title_cur_rec), HL
    XOR  A
    LD   (ovl_title_rec_pos), A

.buf_ready:
    LD   E, A
    INC  A
    LD   (ovl_title_rec_pos), A
    LD   D, 0
    LD   HL, cpm_dma_buf
    ADD  HL, DE
    LD   A, (HL)
    OR   A
    RET

ovl_title_menu_str:
    DB   "N)ew  L)oad  D)isk Setup  A)bout"
ovl_title_menu_end:
    DB   0

ovl_title_legal_err_msg:
    DB   "Unable to load Legal Viewer."
ovl_title_legal_err_end:
    DB   0

ovl_title_sysinfo_pfx:
    DB   "CP/M 2.2 8080 Drive ", 0

ovl_title_drv_sep:
    DB   ":  ", 0

ovl_title_save_ind_pfx:
    DB   "[Save: ", 0

ovl_title_save_ind_sfx:
    DB   ":]", 0

ovl_title_badge_adm3a:
    DB   "[ADM-3A]", 0
ovl_title_badge_color:
    DB   "[Color] ", 0
ovl_title_badge_mono:
    DB   "[Mono]  ", 0

ovl_title_art_err_str:
    DB   "Failed to stream title art.", 0

ovl_title_bytes_rem:
    DW   0
ovl_title_cur_rec:
    DW   0
ovl_title_rec_pos:
    DB   0
ovl_title_seg_row:
    DB   0
ovl_title_seg_col:
    DB   0
ovl_title_seg_colr:
    DB   0
ovl_title_seg_len:
    DB   0

ovl_end:
    ASSERT_OVL_FIT ovl_start, ovl_end

    SAVEBIN "ovl_title.ovl", ovl_start, ovl_end - ovl_start
