; ovl_legal.asm — Moria8 CP/M 8080 Legal & System Info Overlay (OVL_LEGAL, DAT slot 13).
;
; Pure Intel 8080 assembly (zero Z80-only instructions).
; Streams DAT_ID_LICENSE and DAT_ID_SRCOFFR from MORIA8.DAT plus System Info (3 / V).

    DEVICE NOSLOT64K

    INCLUDE "memory.inc"
    INCLUDE "defs.inc"
    INCLUDE "dat_toc.inc"
    INCLUDE "version_z80.inc"
    INCLUDE "main_exp.inc"

    ORG  OVL_WINDOW_BASE        ; 0x5600

ovl_start:
    JP   ovl_legal_enter
    JP   ovl_legal_sysinfo_direct

LEGAL_PAGE_ROWS         EQU 20  ; rows 2..21
LEGAL_FIRST_ROW         EQU 2
LEGAL_FIRST_COL         EQU 1
LEGAL_MAX_COL           EQU 79  ; cols 1..79

ovl_legal_sysinfo_direct:
    LD   A, 1
    LD   (legal_entry_mode), A
    JP   ovl_legal_sysinfo

ovl_legal_enter:
    XOR  A
    LD   (legal_entry_mode), A
ovl_legal_menu:
    CALL screen_hard_clear

    LD   B, 1
    LD   C, 1
    LD   E, COL_WHITE
    LD   HL, ovl_legal_heading
    CALL screen_put_str

    LD   B, 3
    LD   C, 1
    LD   E, COL_WHITE
    LD   HL, ovl_legal_copyright
    CALL screen_put_str

    LD   B, 5
    LD   C, 1
    LD   E, COL_WHITE
    LD   HL, ovl_legal_rights
    CALL screen_put_str

    LD   B, 6
    LD   C, 1
    LD   E, COL_WHITE
    LD   HL, ovl_legal_warranty
    CALL screen_put_str

    LD   B, 8
    LD   C, 1
    LD   E, COL_WHITE
    LD   HL, ovl_legal_choices
    CALL screen_put_str

    CALL screen_flush
    LD   B, 8
    LD   C, 37
    CALL screen_set_cursor

ovl_legal_menu_wait:
    CALL input_get_key
    CP   KEY_ESC
    RET  Z

    CP   'a'
    JP   C, .chk_menu
    CP   'z' + 1
    JP   NC, .chk_menu
    AND  0xDF

.chk_menu:
    CP   'Q'
    RET  Z
    CP   '1'
    JP   Z, .open_license
    CP   '2'
    JP   Z, .open_source
    CP   '3'
    JP   Z, .open_sysinfo
    CP   'V'
    JP   Z, .open_sysinfo
    JP   ovl_legal_menu_wait

.open_license:
    LD   A, DAT_ID_LICENSE
    JP   ovl_legal_open_doc

.open_source:
    LD   A, DAT_ID_SRCOFFR
    JP   ovl_legal_open_doc

.open_sysinfo:
    JP   ovl_legal_sysinfo

ovl_legal_open_doc:
    LD   (ovl_legal_doc_slot), A
    CALL dat_get_cold_byte_len
    JP   C, ovl_legal_doc_err
    LD   A, H
    OR   L
    JP   Z, ovl_legal_doc_err
    LD   (ovl_legal_doc_len), HL
    LD   HL, 0
    LD   (ovl_legal_top_line), HL

ovl_legal_doc_redraw:
    CALL ovl_legal_render_page
    JP   NC, ovl_legal_doc_wait

ovl_legal_doc_err:
    CALL screen_hard_clear
    LD   B, 2
    LD   C, 1
    LD   E, COL_WHITE
    LD   HL, ovl_legal_err_str
    CALL screen_put_str
    CALL screen_flush
    CALL input_wait_any_key
    JP   ovl_legal_menu

ovl_legal_doc_wait:
    CALL input_get_key
    CP   KEY_ESC
    JP   Z, ovl_legal_menu

    CP   'a'
    JP   C, .chk_doc_key
    CP   'z' + 1
    JP   NC, .chk_doc_key
    AND  0xDF

.chk_doc_key:
    CP   'Q'
    JP   Z, ovl_legal_menu
    CP   'R'
    JP   Z, .doc_restart
    CP   KEY_SPACE
    JP   Z, .doc_pgdn
    CP   KEY_CR
    JP   Z, .doc_pgdn
    JP   ovl_legal_doc_wait

.doc_restart:
    LD   HL, 0
    LD   (ovl_legal_top_line), HL
    JP   ovl_legal_doc_redraw

.doc_pgdn:
    LD   A, (ovl_legal_at_eof)
    OR   A
    JP   NZ, ovl_legal_menu
    LD   HL, (ovl_legal_top_line)
    LD   DE, LEGAL_PAGE_ROWS
    ADD  HL, DE
    LD   (ovl_legal_top_line), HL
    JP   ovl_legal_doc_redraw

ovl_legal_render_page:
    CALL screen_clear

    LD   B, 0
    LD   C, 1
    LD   E, COL_WHITE
    LD   HL, ovl_legal_heading
    CALL screen_put_str

    LD   HL, (ovl_legal_doc_len)
    LD   (ovl_legal_bytes_rem), HL
    LD   HL, 0
    LD   (ovl_legal_cur_rec), HL
    LD   (ovl_legal_cur_line), HL
    LD   A, CPM_RECORD_SIZE
    LD   (ovl_legal_rec_pos), A
    XOR  A
    LD   (ovl_legal_prev_cr), A
    LD   (ovl_legal_io_err), A
    INC  A
    LD   (ovl_legal_at_eof), A
    LD   A, LEGAL_FIRST_COL
    LD   (ovl_legal_col), A

.stream_loop:
    CALL ovl_legal_next_doc_char
    JP   C, .stream_done

    CP   KEY_CR
    JP   NZ, .printable_ch

    LD   HL, (ovl_legal_cur_line)
    INC  HL
    LD   (ovl_legal_cur_line), HL
    LD   A, LEGAL_FIRST_COL
    LD   (ovl_legal_col), A
    JP   .stream_loop

.printable_ch:
    LD   (ovl_legal_ch_tmp), A
    LD   A, (ovl_legal_col)
    CP   LEGAL_MAX_COL + 1
    JP   C, .col_ok
    LD   HL, (ovl_legal_cur_line)
    INC  HL
    LD   (ovl_legal_cur_line), HL
    LD   A, LEGAL_FIRST_COL
    LD   (ovl_legal_col), A

.col_ok:
    LD   HL, (ovl_legal_top_line)
    EX   DE, HL                 ; DE = top_line
    LD   HL, (ovl_legal_cur_line)
    CALL sub_hl_de              ; HL = cur_line - top_line, CF = (cur < top)
    JP   C, .skip_char

    LD   A, H
    OR   A
    JP   NZ, .past_page
    LD   A, L
    CP   LEGAL_PAGE_ROWS
    JP   NC, .past_page

    ADD  A, LEGAL_FIRST_ROW
    LD   B, A
    LD   A, (ovl_legal_col)
    LD   C, A
    INC  A
    LD   (ovl_legal_col), A
    LD   A, (ovl_legal_ch_tmp)
    LD   E, COL_WHITE
    CALL screen_put_char
    JP   .stream_loop

.skip_char:
    LD   A, (ovl_legal_col)
    INC  A
    LD   (ovl_legal_col), A
    JP   .stream_loop

.past_page:
    XOR  A
    LD   (ovl_legal_at_eof), A

.stream_done:
    LD   A, (ovl_legal_io_err)
    OR   A
    JP   Z, .draw_footer
    SCF
    RET

.draw_footer:
    LD   A, (ovl_legal_at_eof)
    OR   A
    JP   Z, .more_footer
    LD   HL, ovl_legal_end_footer
    JP   .put_footer
.more_footer:
    LD   HL, ovl_legal_more_footer
.put_footer:
    LD   B, SCREEN_ROWS - 1
    LD   C, 1
    LD   E, COL_WHITE
    CALL screen_put_str

    CALL screen_flush
    LD   B, SCREEN_ROWS - 1
    LD   C, 35
    CALL screen_set_cursor
    OR   A
    RET

ovl_legal_next_doc_char:
.next_raw:
    CALL ovl_legal_next_raw_byte
    RET  C

    LD   B, A
    LD   A, (ovl_legal_prev_cr)
    LD   C, A
    XOR  A
    LD   (ovl_legal_prev_cr), A

    LD   A, B
    CP   KEY_LF
    JP   NZ, .chk_cr
    LD   A, C
    OR   A
    JP   NZ, .next_raw
    LD   A, KEY_CR
    OR   A
    RET

.chk_cr:
    CP   KEY_CR
    JP   NZ, .chk_printable
    LD   A, 1
    LD   (ovl_legal_prev_cr), A
    LD   A, KEY_CR
    OR   A
    RET

.chk_printable:
    CP   0x20
    JP   C, .next_raw
    CP   0x7F
    JP   NC, .next_raw
    OR   A
    RET

ovl_legal_next_raw_byte:
    LD   HL, (ovl_legal_bytes_rem)
    LD   A, H
    OR   L
    JP   NZ, .has_bytes
    SCF
    RET
.has_bytes:
    DEC  HL
    LD   (ovl_legal_bytes_rem), HL

    LD   A, (ovl_legal_rec_pos)
    CP   CPM_RECORD_SIZE
    JP   C, .rec_ready

    LD   A, (ovl_legal_doc_slot)
    PUSH AF
    LD   HL, (ovl_legal_cur_rec)
    EX   DE, HL
    POP  AF
    LD   HL, cpm_dma_buf
    CALL dat_read_slot_record
    JP   NC, .read_ok
    LD   A, 1
    LD   (ovl_legal_io_err), A
    SCF
    RET
.read_ok:
    LD   HL, (ovl_legal_cur_rec)
    INC  HL
    LD   (ovl_legal_cur_rec), HL
    XOR  A
    LD   (ovl_legal_rec_pos), A

.rec_ready:
    LD   E, A
    INC  A
    LD   (ovl_legal_rec_pos), A
    LD   D, 0
    LD   HL, cpm_dma_buf
    ADD  HL, DE
    LD   A, (HL)
    OR   A
    RET

ovl_legal_sysinfo:
    CALL screen_hard_clear

    LD   B, 0
    LD   C, 1
    LD   E, COL_WHITE
    LD   HL, ovl_legal_sys_heading
    CALL screen_put_str

    ; Row 2: Version
    LD   B, 2
    LD   HL, ovl_legal_lbl_ver
    CALL ovl_legal_begin_row
    LD   HL, ovl_legal_sys_ver
    CALL screen_put_str

    ; Row 3: Format
    LD   B, 3
    LD   HL, ovl_legal_lbl_fmt
    CALL ovl_legal_begin_row
    LD   HL, ovl_legal_sys_fmt
    CALL screen_put_str

    ; Row 4: Display
    LD   B, 4
    LD   HL, ovl_legal_lbl_disp
    CALL ovl_legal_begin_row
    LD   HL, ovl_legal_sys_disp
    CALL _ols_put_adv
    LD   A, (abi_term_mode)
    OR   A
    LD   HL, ovl_legal_mode_adm3a
    JP   Z, .put_disp_mode
    LD   A, (abi_monochrome)
    OR   A
    LD   HL, ovl_legal_mode_mono
    JP   NZ, .put_disp_mode
    LD   HL, ovl_legal_mode_color
.put_disp_mode:
    CALL screen_put_str

    ; Row 6: Platform
    LD   B, 6
    LD   HL, ovl_legal_lbl_plat
    CALL ovl_legal_begin_row
    LD   HL, ovl_legal_sys_plat
    CALL _ols_put_adv
    PUSH BC
    LD   DE, line_buf
    LD   A, '$'
    LD   (DE), A
    INC  DE
    LD   HL, (CPM_BDOS_VEC)
    CALL fmt_u16_hex
    POP  BC
    LD   E, COL_WHITE
    LD   HL, line_buf
    CALL screen_put_str

    ; Row 7: Drives
    LD   B, 7
    LD   HL, ovl_legal_lbl_drv
    CALL ovl_legal_begin_row
    LD   HL, ovl_legal_drv_prog
    CALL _ols_put_adv
    LD   A, (abi_program_drive)
    ADD  A, 'A'
    PUSH BC
    LD   E, COL_WHITE
    CALL screen_put_char
    POP  BC
    INC  C
    LD   HL, ovl_legal_drv_save
    CALL _ols_put_adv
    LD   A, (abi_save_drive)
    ADD  A, 'A'
    PUSH BC
    LD   E, COL_WHITE
    CALL screen_put_char
    POP  BC
    INC  C
    LD   A, ':'
    LD   E, COL_WHITE
    CALL screen_put_char

    ; Row 8: Assets
    LD   B, 8
    LD   HL, ovl_legal_lbl_dat
    CALL ovl_legal_begin_row
    LD   DE, line_buf
    LD   HL, ovl_legal_dat_pre
    CALL _ols_copy_cstr
    LD   A, (dat_toc_cache + 1)
    CALL fmt_u8_dec
    LD   HL, ovl_legal_dat_mid
    CALL _ols_copy_cstr
    LD   A, (dat_toc_cache + 2)
    CALL fmt_u8_dec
    LD   HL, ovl_legal_dat_post
    CALL _ols_copy_cstr
    XOR  A
    LD   (DE), A
    LD   B, 8
    LD   C, 11
    LD   E, COL_WHITE
    LD   HL, line_buf
    CALL screen_put_str

.sys_footer:
    LD   B, SCREEN_ROWS - 1
    LD   C, 1
    LD   E, COL_LGREY
    LD   A, (legal_entry_mode)
    OR   A
    LD   HL, ovl_legal_sys_foot_menu
    JP   Z, .draw_foot
    LD   HL, ovl_legal_sys_foot_dir
.draw_foot:
    CALL screen_put_str
    CALL screen_flush
    LD   B, SCREEN_ROWS - 1
    LD   C, 31
    CALL screen_set_cursor

.sys_wait:
    CALL input_get_key
    CP   KEY_ESC
    JP   Z, .leave
    CP   KEY_SPACE
    JP   Z, .leave
    CP   KEY_CR
    JP   Z, .leave
    CP   'a'
    JP   C, .sys_chk
    CP   'z' + 1
    JP   NC, .sys_chk
    AND  0xDF
.sys_chk:
    CP   'L'
    JP   Z, .go_menu
    CP   'Q'
    JP   NZ, .sys_wait
.leave:
    LD   A, (legal_entry_mode)
    OR   A
    RET  NZ
    JP   ovl_legal_menu
.go_menu:
    JP   ovl_legal_menu

ovl_legal_begin_row:
    PUSH BC
    LD   C, 1
    LD   E, COL_CYAN
    CALL screen_put_str
    POP  BC
    LD   C, 11
    LD   E, COL_WHITE
    RET

_ols_put_adv:
    PUSH BC
    PUSH HL
    LD   E, COL_WHITE
    CALL screen_put_str
    POP  HL
    POP  BC
.lp:
    LD   A, (HL)
    OR   A
    RET  Z
    INC  HL
    INC  C
    JP   .lp

_ols_copy_cstr:
    LD   A, (HL)
    OR   A
    RET  Z
    LD   (DE), A
    INC  HL
    INC  DE
    JP   _ols_copy_cstr

ovl_legal_heading:
    DB   "License & Source", 0
ovl_legal_copyright:
    DB   "Copyright (C) 2026 Chad Gibbons", 0
ovl_legal_rights:
    DB   "You may modify and redistribute.", 0
ovl_legal_warranty:
    DB   "GPLv3 or later. No warranty.", 0
ovl_legal_choices:
    DB   "1 License  2 Source  3 Info  Q Back", 0
ovl_legal_more_footer:
    DB   "Space: next  R: restart  Q: back", 0
ovl_legal_end_footer:
    DB   "End. R: restart  Q: back", 0
ovl_legal_err_str:
    DB   "Document read failed. Press any key.", 0

ovl_legal_sys_heading:
    DB   "Moria 8 - System Info", 0
ovl_legal_lbl_ver:
    DB   "Version:", 0
ovl_legal_lbl_fmt:
    DB   "Format:", 0
ovl_legal_lbl_disp:
    DB   "Display:", 0
ovl_legal_lbl_plat:
    DB   "Platform:", 0
ovl_legal_lbl_drv:
    DB   "Drives:", 0
ovl_legal_lbl_dat:
    DB   "Assets:", 0

ovl_legal_sys_ver:
    EmitTitleVersion
    DB   0
ovl_legal_sys_fmt:
    DB   "Save V3 ($23)  279m/361i", 0
ovl_legal_sys_disp:
    DB   "80x24  Map: 198x66 ", 0
ovl_legal_mode_adm3a:
    DB   "(ADM-3A)", 0
ovl_legal_mode_color:
    DB   "(ANSI Color)", 0
ovl_legal_mode_mono:
    DB   "(ANSI Mono)", 0
ovl_legal_sys_plat:
    DB   "CP/M 2.2 8080 TPA ", 0
ovl_legal_drv_prog:
    DB   "Program ", 0
ovl_legal_drv_save:
    DB   ":  Save ", 0
ovl_legal_dat_pre:
    DB   "MORIA8.DAT v", 0
ovl_legal_dat_mid:
    DB   " (", 0
ovl_legal_dat_post:
    DB   " TOC slots)", 0
ovl_legal_sys_foot_menu:
    DB   "L: License menu  Q/Space: back", 0
ovl_legal_sys_foot_dir:
    DB   "L: License  Q/Esc/Space: back", 0

ovl_legal_doc_slot:
    DB   0
ovl_legal_doc_len:
    DW   0
ovl_legal_top_line:
    DW   0
ovl_legal_bytes_rem:
    DW   0
ovl_legal_cur_rec:
    DW   0
ovl_legal_cur_line:
    DW   0
ovl_legal_rec_pos:
    DB   0
ovl_legal_prev_cr:
    DB   0
ovl_legal_at_eof:
    DB   0
ovl_legal_io_err:
    DB   0
ovl_legal_col:
    DB   0
ovl_legal_ch_tmp:
    DB   0

ovl_end:
    ASSERT_OVL_FIT ovl_start, ovl_end

    SAVEBIN "ovl_legal.ovl", ovl_start, ovl_end - ovl_start
