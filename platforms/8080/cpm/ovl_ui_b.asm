; ovl_ui_b.asm — Moria8 CP/M 8080 Look, Symbol Identify, Prompt Select & Msg History
; (OVL_UI_B = 23, DAT slot 28)
;
; Fixed vector jump table at OVL_WINDOW_BASE (0x5600):
;   +0:  JP ovl_ui_b_look
;   +3:  JP ovl_ui_b_identify_sym
;   +6:  JP ovl_ui_b_select_display
;   +9:  JP ovl_ui_b_msg_history
;
; Pure Intel 8080 assembly (zero Z80-only instructions, 0xNN hex syntax).
; Assembled with sjasmplus v1.24.0 (DEVICE NOSLOT64K).

    DEVICE NOSLOT64K

    INCLUDE "memory.inc"
    INCLUDE "defs.inc"
    INCLUDE "dat_toc.inc"
    INCLUDE "item_ids_z80.inc"
    DEFINE HUFF_CONSTS_ONLY 1
    INCLUDE "huff_ascii.inc"
    UNDEFINE HUFF_CONSTS_ONLY
    INCLUDE "main_exp.inc"

    ORG  OVL_WINDOW_BASE        ; 0x5600

ovl_start:
    JP   ovl_ui_b_look
    JP   ovl_ui_b_identify_sym
    JP   ovl_ui_b_select_display
    JP   ovl_ui_b_msg_history

_UIB_CHAR_FOOTER_COL EQU 33
_UIB_INV_TITLE_COL   EQU 35
_UIB_EQ_TITLE_COL    EQU 35
_UIB_MSG_HIST_COL    EQU 32

; ============================================================================
; +0: ovl_ui_b_look — 'x' Look along a prompted direction (matches core/6502/do_look)
; Prompts "Which direction? ", scans along that ray skipping empty visible
; floor tiles, and prints the first visible/detected monster, floor item,
; glyph, visible terrain (with clear LOS), or "You see nothing special.".
; Free action: consumes 0 turns and leaves MSG_ROW0 intact on return.
; ============================================================================
ovl_ui_b_look:
    CALL msg_clear
    CALL tramp_modal_direction_prompt
    RET  NC

    ; dir (0..7) in A -> fetch signed step deltas from resident dir_dx/dir_dy
    LD   E, A
    LD   D, 0
    LD   HL, dir_dx
    ADD  HL, DE
    LD   A, (HL)
    LD   (_uib_look_dx), A
    LD   HL, dir_dy
    ADD  HL, DE
    LD   A, (HL)
    LD   (_uib_look_dy), A

.scan:
    LD   A, (df_target_x)
    CP   MAP_COLS
    JP   NC, .nothing
    LD   C, A
    LD   A, (df_target_y)
    CP   MAP_ROWS
    JP   NC, .nothing
    LD   B, A                   ; B = y, C = x

    CALL map_get_tile
    LD   (_uib_tmp0), A

    ; 1. Monster perception runs before terrain visibility (TRN-001 / MON-001)
    AND  FLAG_OCCUPIED
    JP   Z, .no_monster
    CALL _uib_find_vis_monster
    JP   NC, .no_monster
    CALL _uib_flash_target
    CALL _uib_fmt_monster_see
    LD   HL, line_buf
    JP   msg_print_str

.no_monster:
    ; 2. Must be currently visible (revealed FLAG_LIT or within light radius)
    CALL _uib_look_is_visible
    JP   C, .visible
    LD   A, (_uib_tmp0)
    AND  TILE_TYPE_MASK
    JP   Z, .step               ; empty floor outside light -> keep scanning
    JP   .nothing

.visible:
    ; 3. Visibility predicate can light rooms; look still requires clear LOS
    PUSH BC
    LD   D, B
    LD   E, C                   ; (E, D) = target (x, y)
    LD   A, (abi_player_y)
    LD   B, A
    LD   A, (abi_player_x)
    LD   C, A
    CALL los_check              ; CF=1 clear, CF=0 blocked
    POP  BC
    JP   NC, .nothing

    ; 4. Non-floor terrain (authoritative over floor items)
    LD   A, (_uib_tmp0)
    AND  TILE_TYPE_MASK
    CP   TILE_DOOR_OPEN
    JP   NZ, .chk_closed
    LD   A, HSTR_DL_OPEN_DOOR
    JP   .flash_print_huff
.chk_closed:
    CP   TILE_DOOR_CLOSED
    JP   NZ, .chk_sdn
    LD   A, HSTR_DL_CLOSED_DOOR
    JP   .flash_print_huff
.chk_sdn:
    CP   TILE_STAIRS_DN
    JP   NZ, .chk_sup
    LD   A, HSTR_DL_STAIRS_DN
    JP   .flash_print_huff
.chk_sup:
    CP   TILE_STAIRS_UP
    JP   NZ, .chk_trap
    LD   A, HSTR_DL_STAIRS_UP
    JP   .flash_print_huff
.chk_trap:
    CP   TILE_TRAP
    JP   NZ, .chk_rubble
    LD   A, HSTR_DL_TRAP
    JP   .flash_print_huff
.chk_rubble:
    CP   TILE_RUBBLE
    JP   NZ, .chk_floor
    LD   A, HSTR_DL_RUBBLE
    JP   .flash_print_huff
.chk_floor:
    CP   TILE_FLOOR
    JP   Z, .on_floor
    LD   A, HSTR_DL_WALL
    JP   .flash_print_huff

.on_floor:
    ; 5. Floor item (with chest state suffix matching 6502 chest_look_suffix_id)
    CALL _uib_find_floor_item
    JP   NC, .chk_glyph
    CALL _uib_flash_target
    CALL _uib_fmt_floor_item_see
    LD   HL, line_buf
    JP   msg_print_str

.chk_glyph:
    CALL _uib_check_glyph
    JP   NC, .step
    LD   A, HSTR_PMU_GLYPH_OK
    JP   .flash_print_huff

.step:
    LD   A, (_uib_look_dx)
    LD   HL, df_target_x
    ADD  A, (HL)
    LD   (HL), A
    LD   A, (_uib_look_dy)
    LD   HL, df_target_y
    ADD  A, (HL)
    LD   (HL), A
    JP   .scan

.flash_print_huff:
    PUSH AF
    CALL _uib_flash_target
    POP  AF
    JP   msg_print_huff
.nothing:
    LD   A, HSTR_DL_NOTHING
    JP   msg_print_huff

; Flash (df_target_x, df_target_y) in reverse video if inside viewport.
; Preserves: AF, BC, DE, HL.
_uib_flash_target:
    PUSH AF
    PUSH BC
    PUSH DE
    PUSH HL
    LD   A, (df_target_y)
    LD   HL, abi_view_y
    SUB  (HL)
    CP   VIEWPORT_H
    JP   NC, .lft_done
    ADD  A, VIEWPORT_Y
    LD   B, A                   ; B = screen row
    LD   A, (df_target_x)
    LD   HL, abi_view_x
    SUB  (HL)
    CP   VIEWPORT_W
    JP   NC, .lft_done
    ADD  A, VIEWPORT_X
    LD   C, A                   ; C = screen col

    ; Shadow offset = row * 80 + col
    LD   L, B
    LD   H, 0
    ADD  HL, HL                 ; *2
    ADD  HL, HL                 ; *4
    ADD  HL, HL                 ; *8
    ADD  HL, HL                 ; *16
    LD   E, L
    LD   D, H
    ADD  HL, HL                 ; *32
    ADD  HL, HL                 ; *64
    ADD  HL, DE                 ; *80
    LD   E, C
    LD   D, 0
    ADD  HL, DE                 ; row * 80 + col

    PUSH BC                     ; save (row, col)
    LD   DE, CPM_CHAR_SHADOW_BASE
    PUSH HL
    ADD  HL, DE
    LD   D, (HL)                ; D = saved char
    POP  HL
    LD   BC, CPM_COLOR_SHADOW_BASE
    ADD  HL, BC
    LD   A, (HL)
    AND  0x7F                   ; A = saved attr
    LD   E, A
    POP  BC                     ; B = row, C = col
    PUSH BC
    PUSH DE                     ; D = saved char, E = saved attr

    LD   A, E
    XOR  CPM_ATTR_REVERSE
    LD   E, A
    LD   A, '*'
    CALL screen_put_char
    CALL screen_flush

    ; Bounded delay loop (~16 * 1024 iterations)
    LD   B, 16
.lft_wait_o:
    LD   DE, 0x0400
.lft_wait_i:
    DEC  DE
    LD   A, D
    OR   E
    JP   NZ, .lft_wait_i
    DEC  B
    JP   NZ, .lft_wait_o

    POP  DE                     ; D = saved char, E = saved attr
    POP  BC                     ; B = row, C = col
    LD   A, D
    CALL screen_put_char
    CALL screen_flush
.lft_done:
    POP  HL
    POP  DE
    POP  BC
    POP  AF
    RET

; Check if (B=y, C=x) with tile byte (_uib_tmp0) is visible (6502 los_is_visible):
;   (FLAG_LIT | FLAG_VISITED) set, OR Chebyshev distance <= effective light radius.
; Preserves: BC. Output: CF = 1 visible, CF = 0 not visible.
_uib_look_is_visible:
    LD   A, (_uib_tmp0)
    AND  FLAG_LIT | FLAG_VISITED
    CP   FLAG_LIT | FLAG_VISITED
    JP   Z, .yes
    LD   A, (abi_player_x)
    SUB  C
    JP   NC, .dx_ok
    CPL
    INC  A
.dx_ok:
    LD   H, A
    LD   A, (abi_player_y)
    SUB  B
    JP   NC, .dy_ok
    CPL
    INC  A
.dy_ok:
    CP   H
    JP   NC, .have_max
    LD   A, H
.have_max:
    LD   H, A                   ; H = max(|dx|, |dy|)
    LD   A, (inv_item_id + EQUIP_LIGHT)
    INC  A
    JP   Z, .rad_ok
    LD   A, (inv_p1 + EQUIP_LIGHT)
    OR   A
    JP   Z, .cmp_rad            ; burnt out light -> radius 0
.rad_ok:
    LD   A, (abi_light_rad)
.cmp_rad:
    CP   H                      ; rad >= dist -> CF=0 -> CCF yields CF=1
    CCF
    RET
.yes:
    SCF
    RET

; Format floor item slot A into line_buf as "You see <item>[ (<chest state>)]."
_uib_fmt_floor_item_see:
    LD   C, A                   ; preserve slot index in C
    PUSH BC
    LD   DE, line_buf
    LD   HL, _uib_str_you_see
    CALL _uib_append_str        ; DE -> end of "You see "
    POP  BC
    PUSH BC
    PUSH DE
    LD   A, C
    LD   DE, temp_str_buf
    CALL item_format_floor_slot ; temp_str_buf = formatted item
    POP  DE
    LD   HL, temp_str_buf
    ; Always emit "You see a <name>." without qty/gold prefix or vowel "an" (6502 player_move.s:456)
    LD   A, (HL)
    SUB  '0'
    CP   10
    JP   NC, .fmt_fi_a
.fmt_fi_skip_num:
    INC  HL
    LD   A, (HL)
    SUB  '0'
    CP   10
    JP   C, .fmt_fi_skip_num
    LD   A, (HL)
    CP   ' '
    JP   NZ, .fmt_fi_a
    INC  HL
.fmt_fi_a:
    LD   A, 'a'
    LD   (DE), A
    INC  DE
    LD   A, ' '
    LD   (DE), A
    INC  DE
    CALL _uib_append_str        ; append item text, DE -> NUL
    POP  BC                     ; C = slot, B = 0
    LD   B, 0
    LD   HL, fi_meta_hi
    ADD  HL, BC
    LD   A, (HL)
    AND  ITEM_PAGE_BIT
    LD   (item_cur_page), A
    LD   HL, fi_item_id
    ADD  HL, BC
    LD   A, (HL)
    CALL item_get_category_a
    CP   ICAT_CHEST
    JP   NZ, .done_item
    LD   HL, fi_p1
    ADD  HL, BC
    LD   A, (HL)
    CALL _uib_chest_suffix_id
    OR   A
    JP   Z, .done_item
    PUSH DE
    LD   DE, temp_str_buf
    CALL huff_decode_string
    POP  DE
    JP   C, .done_item
    LD   HL, temp_str_buf
    CALL _uib_append_str
.done_item:
    LD   A, '.'
    LD   (DE), A
    INC  DE
    XOR  A
    LD   (DE), A
    RET

; Map chest fi_p1 byte A -> chest look suffix HSTR_CHEST_SFX_* (0 = none),
; matching core/6502/player_move.s::chest_look_suffix_id.
_uib_chest_suffix_id:
    OR   A
    JP   P, .not_open           ; bit 7 = CHEST_P1_OPENED
    LD   A, HSTR_CHEST_SFX_EMPTY
    RET
.not_open:
    LD   B, A
    AND  CHEST_P1_TRAP_MASK
    JP   Z, .chk_locked
    LD   A, B
    AND  CHEST_P1_TRAP_FOUND
    JP   Z, .chk_locked
    LD   A, HSTR_CHEST_SFX_TRAPPED
    RET
.chk_locked:
    LD   A, B
    AND  CHEST_P1_LOCKED
    JP   Z, .chk_disarmed
    LD   A, HSTR_CHEST_SFX_LOCKED
    RET
.chk_disarmed:
    LD   A, B
    AND  CHEST_P1_TRAP_FOUND
    JP   Z, .none
    LD   A, HSTR_CHEST_SFX_DISARMED
    RET
.none:
    XOR  A
    RET

; Scan monster_table for (df_target_x, df_target_y) with MF_VISIBLE|MF_DETECTED.
_uib_find_vis_monster:
    PUSH BC
    LD   HL, monster_table
    LD   B, MAX_MONSTERS
.lp:
    LD   A, (df_target_x)
    CP   (HL)
    JP   NZ, .nxt
    INC  HL
    LD   A, (df_target_y)
    CP   (HL)
    DEC  HL
    JP   NZ, .nxt
    PUSH HL
    INC  HL                     ; +1 MX_Y
    INC  HL                     ; +2 MX_TYPE
    LD   C, (HL)
    INC  HL                     ; +3 MX_HP_LO
    INC  HL                     ; +4 MX_HP_HI
    INC  HL                     ; +5 MX_FLAGS
    LD   A, (HL)
    POP  HL
    AND  0x18                   ; MF_VISIBLE | MF_DETECTED
    JP   Z, .nxt
    LD   A, C
    CP   MAX_CREATURES
    JP   NC, .nxt
    POP  BC
    SCF
    RET
.nxt:
    LD   DE, MONSTER_ENTRY_SIZE
    ADD  HL, DE
    DEC  B
    JP   NZ, .lp
    POP  BC
    OR   A
    RET

; Format "You see a <name>." for creature type A (0..39) into line_buf,
; matching core/6502/player_move.s::dl_print_you_see (HSTR_DL_YOU_SEE).
_uib_fmt_monster_see:
    LD   C, A
    PUSH BC
    LD   A, HSTR_DL_YOU_SEE
    LD   DE, line_buf
    CALL huff_decode_string
    EX   DE, HL                 ; HL = line_buf
    LD   C, B
    LD   B, 0
    ADD  HL, BC
    EX   DE, HL                 ; DE -> NUL after "You see a "
    POP  BC
    LD   A, C
    CP   MAX_DUNGEON_CREATURES
    JP   NC, .town_cre
    LD   L, A
    LD   H, 0
    LD   A, TIER_NAME_SIZE
    PUSH DE
    CALL mul_hl_a
    POP  DE
    LD   BC, tier_name_pool
    ADD  HL, BC
    LD   A, (HL)
    CP   0x20
    JP   C, .fallback_mon
    CP   0x7F
    JP   NC, .fallback_mon
.emit_name:
    CALL _uib_append_str
    JP   .done_mon
.town_cre:
    SUB  TOWN_CREATURE_BASE
    CP   TOWN_CREATURE_COUNT
    JP   NC, .fallback_mon
    LD   HL, _uib_town_cre_names
    CALL _uib_nth_str
    JP   .emit_name
.fallback_mon:
    LD   HL, _uib_str_a_mon
    CALL _uib_append_str
.done_mon:
    LD   A, '.'
    LD   (DE), A
    INC  DE
    XOR  A
    LD   (DE), A
    RET

_uib_find_floor_item:
    PUSH BC
    PUSH DE
    LD   C, 0
.lp:
    LD   B, 0
    LD   HL, fi_item_id
    ADD  HL, BC
    LD   A, (HL)
    CP   FI_EMPTY
    JP   Z, .nxt
    LD   DE, MAX_FLOOR_ITEMS
    ADD  HL, DE                 ; fi_x
    LD   A, (df_target_x)
    CP   (HL)
    JP   NZ, .nxt
    ADD  HL, DE                 ; fi_y
    LD   A, (df_target_y)
    CP   (HL)
    JP   NZ, .nxt
    LD   A, C
    POP  DE
    POP  BC
    SCF
    RET
.nxt:
    INC  C
    LD   A, C
    CP   MAX_FLOOR_ITEMS
    JP   C, .lp
    POP  DE
    POP  BC
    OR   A
    RET

_uib_check_glyph:
    PUSH BC
    LD   C, 0
.lp:
    LD   B, 0
    LD   HL, glyph_active
    ADD  HL, BC
    LD   A, (HL)
    OR   A
    JP   Z, .nxt
    LD   HL, glyph_x
    ADD  HL, BC
    LD   A, (df_target_x)
    CP   (HL)
    JP   NZ, .nxt
    LD   HL, glyph_y
    ADD  HL, BC
    LD   A, (df_target_y)
    CP   (HL)
    JP   NZ, .nxt
    POP  BC
    SCF
    RET
.nxt:
    INC  C
    LD   A, C
    CP   MAX_GLYPHS
    JP   C, .lp
    POP  BC
    OR   A
    RET

; ============================================================================
; +3: ovl_ui_b_identify_sym — '/' Recall which? prompt (cmd_recall_view parity)
; Output: CF = 1 iff full-screen Recall view was drawn (caller must redraw)
; ============================================================================
ovl_ui_b_identify_sym:
    CALL msg_clear
    LD   B, MSG_ROW0
    LD   C, 0
    LD   HL, _uib_str_rcl_prompt
    CALL _uib_put_cstr_w
    CALL screen_flush
    LD   B, MSG_ROW0
    LD   C, 14
    CALL screen_set_cursor

    CALL input_get_key
    ; Accept ASCII letters 'A'..'Z' and 'a'..'z' only (core/6502/recall_key_to_screen_code)
    CP   'A'
    JP   C, .not_shown
    CP   'Z' + 1
    JP   C, .do_recall
    CP   'a'
    JP   C, .not_shown
    CP   'z' + 1
    JP   NC, .not_shown
.do_recall:
    CALL tramp_death_recall     ; A = letter -> CF=1 displayed, CF=0 none
    JP   NC, .not_shown
    CALL screen_hard_clear
    CALL status_mark_dirty
    LD   A, 1
    LD   (hal_layout_visibility_force_redraw), A
    SCF
    RET
.not_shown:
    LD   B, MSG_ROW0
    CALL screen_clear_row
    CALL msg_clear
    CALL screen_flush
    OR   A
    RET

; ============================================================================
; +6: ovl_ui_b_select_display — Prompt-time '?' pack/equipment selector
; Reads piw_filter, piw_visible_count, piw_visible_slots; returns key in A.
; Matches core/6502/ui_inventory.s::ui_inv_select_display & ui_equipment.s.
; ============================================================================
ovl_ui_b_select_display:
    CALL screen_hard_clear
    LD   A, (piw_filter)
    CP   PIW_FILTER_EQUIP
    JP   NZ, .sel_inv

    ; Equipment view with all 12 labeled slots and "(none)" for empties
    LD   B, 0
    LD   C, _UIB_EQ_TITLE_COL
    LD   E, COL_WHITE
    LD   HL, _uib_str_eq_hdr
    CALL _uib_put_cstr
    CALL _uib_draw_burden
    LD   B, 1
    LD   C, _UIB_EQ_TITLE_COL
    LD   E, COL_WHITE
    LD   HL, _uib_str_dash9
    CALL screen_put_str

    XOR  A
    LD   (_uib_tmp0), A
    LD   C, 0
.seq_lp:
    LD   A, C
    ADD  A, 2
    LD   B, A
    ADD  A, EQUIP_WEAPON - 2
    LD   E, A
    LD   D, 0
    LD   HL, inv_item_id
    ADD  HL, DE
    LD   A, (HL)
    CP   FI_EMPTY
    PUSH AF
    JP   Z, .seq_lbl
    PUSH BC
    PUSH DE
    LD   HL, _uib_tmp0
    LD   A, (HL)
    INC  (HL)
    ADD  A, 'a'
    CALL _uib_put_slot_prefix
    POP  DE
    POP  BC
.seq_lbl:
    PUSH BC
    PUSH DE
    LD   A, C
    LD   HL, _uib_eq_labels
    CALL _uib_nth_str
    LD   C, 4
    CALL _uib_put_lgrey_cstr
    POP  DE
    POP  BC
    POP  AF
    JP   NZ, .seq_item
    PUSH BC
    LD   C, 12
    LD   E, COL_DGREY
    LD   HL, _uib_str_eq_none
    CALL _uib_put_cstr
    POP  BC
    JP   .seq_nx
.seq_item:
    PUSH BC
    LD   A, E
    LD   DE, line_buf
    CALL item_format_inv_slot
    XOR  A
    LD   (line_buf + 55), A
    POP  BC
    PUSH BC
    LD   C, 12
    CALL _uib_put_linebuf_w
    POP  BC
    PUSH BC
    LD   A, B                   ; screen row
    LD   B, C
    LD   C, A                   ; C = screen row
    LD   A, B
    ADD  A, EQUIP_WEAPON
    LD   B, A                   ; B = slot index
    CALL _uib_put_slot_col69
    POP  BC
.seq_nx:
    INC  C
    LD   A, C
    CP   MAX_EQUIP_SLOTS
    JP   C, .seq_lp
    JP   .sel_ftr_default

.sel_inv:
    LD   B, 0
    LD   C, _UIB_INV_TITLE_COL
    LD   E, COL_WHITE
    LD   HL, _uib_str_inv_hdr
    CALL _uib_put_cstr
    CALL _uib_draw_burden
    LD   A, (piw_visible_count)
    OR   A
    JP   NZ, .sinv_nonempty
    LD   B, 1
    LD   C, _UIB_INV_TITLE_COL
    LD   E, COL_WHITE
    LD   HL, _uib_str_dash9
    CALL screen_put_str
    LD   B, 2
    LD   C, 1
    LD   HL, _uib_str_nothing
    CALL _uib_put_lgrey_cstr
    JP   .sel_ftr
.sinv_nonempty:
    CP   MAX_INV_SLOTS
    LD   B, 2
    JP   C, .sinv_dash
    DEC  B                      ; 22 items: start at row 1 (rows 1..22) so v) fits above row 23 footer
    JP   .sinv_go
.sinv_dash:
    PUSH BC
    LD   B, 1
    LD   C, _UIB_INV_TITLE_COL
    LD   E, COL_WHITE
    LD   HL, _uib_str_dash9
    CALL screen_put_str
    POP  BC
.sinv_go:
    LD   A, B
    LD   (_uib_base_row), A
    LD   A, (piw_visible_count)
    LD   B, A
    LD   C, 0
.sinv_lp:
    LD   A, C
    CP   B
    JP   NC, .sel_ftr
    LD   HL, _uib_base_row
    ADD  A, (HL)
    CP   SCREEN_ROWS - 1
    JP   NC, .sel_ftr
    PUSH BC
    LD   B, A                   ; row = base_row + idx
    LD   A, C
    ADD  A, 'a'
    CALL _uib_put_slot_prefix
    POP  BC
    PUSH BC
    LD   E, C
    LD   D, 0
    LD   HL, piw_visible_slots
    ADD  HL, DE
    LD   A, (HL)
    PUSH AF                     ; save slot id
    LD   DE, line_buf
    CALL item_format_inv_slot
    XOR  A
    LD   (line_buf + 63), A
    POP  DE                     ; D = slot id
    POP  BC
    PUSH BC
    PUSH DE
    LD   A, C
    LD   HL, _uib_base_row
    ADD  A, (HL)
    LD   B, A
    LD   C, 4
    LD   E, COL_LGREY
    LD   HL, line_buf
    CALL screen_put_str
    POP  DE                     ; D = slot id
    POP  BC
    PUSH BC
    LD   A, C
    LD   HL, _uib_base_row
    ADD  A, (HL)
    LD   C, A                   ; C = screen row
    LD   B, D                   ; B = slot id
    CALL _uib_put_slot_col69
    POP  BC
    INC  C
    JP   .sinv_lp

.sel_ftr:
    LD   A, (piw_filter)
    CP   PIW_FILTER_IDENTIFY
    JP   NZ, .sel_ftr_default
    LD   A, HSTR_PIQ_IDENTIFY_PROMPT
    LD   DE, temp_str_buf
    CALL huff_decode_string
    LD   HL, temp_str_buf
.sid_lp:
    LD   A, (HL)
    OR   A
    JP   Z, .sid_put
    CP   '-'
    JP   NZ, .sid_nx
    INC  HL
    LD   A, (piw_visible_count)
    OR   A
    JP   Z, .sid_a
    DEC  A
.sid_a:
    ADD  A, 'a'
    LD   (HL), A
    JP   .sid_put
.sid_nx:
    INC  HL
    JP   .sid_lp
.sid_put:
    LD   B, SCREEN_ROWS - 1
    LD   C, 27
    LD   E, COL_WHITE
    LD   HL, temp_str_buf
    JP   .sel_wait

.sel_ftr_default:
    LD   B, SCREEN_ROWS - 1
    LD   C, 34
    LD   E, COL_WHITE
    LD   HL, _uib_str_select_item
.sel_wait:
    CALL screen_put_str
    CALL screen_flush
    JP   input_get_key

; ============================================================================
; +9: ovl_ui_b_msg_history — Ctrl+P 8-slot message history viewer
; ============================================================================
ovl_ui_b_msg_history:
    CALL screen_hard_clear
    ; Draw '+'/'-'/'|' 80x24 border box in COL_GREY
    LD   B, 0
    CALL .mh_hborder
    LD   B, SCREEN_ROWS - 1
    CALL .mh_hborder
    LD   B, 1
.mh_vloop:
    PUSH BC
    LD   C, 0
    LD   A, '|'
    LD   E, COL_GREY
    CALL screen_put_char
    POP  BC
    PUSH BC
    LD   C, SCREEN_COLS - 1
    LD   A, '|'
    LD   E, COL_GREY
    CALL screen_put_char
    POP  BC
    INC  B
    LD   A, B
    CP   SCREEN_ROWS - 1
    JP   C, .mh_vloop

    LD   B, 0
    LD   C, _UIB_MSG_HIST_COL
    LD   E, COL_WHITE
    LD   HL, _uib_str_msg_hist
    CALL screen_put_str

    LD   B, SCREEN_ROWS - 1
    LD   C, _UIB_CHAR_FOOTER_COL
    LD   E, COL_WHITE
    LD   HL, _uib_str_press_key
    CALL screen_put_str

    ; Walk 8 ring slots oldest -> newest starting from msg_hist_idx
    LD   A, (msg_hist_idx)
    AND  MSG_HIST_COUNT - 1
    LD   C, A                   ; C = slot index (0..7)
    LD   B, 2                   ; B = output row (2..)
    LD   D, MSG_HIST_COUNT      ; D = remaining slots
.mh_slot_loop:
    PUSH BC
    PUSH DE
    LD   L, C
    LD   H, 0
    LD   A, MSG_HIST_LEN
    CALL mul_hl_a               ; HL = slot * 80
    LD   DE, msg_history
    ADD  HL, DE
    LD   A, (HL)
    OR   A
    JP   Z, .mh_skip
    CP   ' '
    JP   Z, .mh_skip
    LD   DE, line_buf
    LD   B, SCREEN_COLS - 2
    CALL _uib_copy_bounded
    POP  DE
    POP  BC
    PUSH BC
    PUSH DE
    LD   C, 1
    LD   E, COL_LGREY
    CALL _uib_put_linebuf
    POP  DE
    POP  BC
    INC  B
    JP   .mh_next
.mh_skip:
    POP  DE
    POP  BC
.mh_next:
    INC  C
    LD   A, C
    AND  MSG_HIST_COUNT - 1
    LD   C, A
    DEC  D
    JP   NZ, .mh_slot_loop

    LD   A, B
    CP   2
    JP   NZ, .mh_wait
    LD   B, 2
    LD   C, 2
    LD   E, COL_GREY
    LD   HL, _uib_str_no_msgs
    CALL screen_put_str
.mh_wait:
    LD   B, SCREEN_ROWS - 1
    LD   C, _UIB_CHAR_FOOTER_COL + 13
    PUSH BC
    CALL screen_flush
    POP  BC
    CALL screen_set_cursor
    CALL input_get_key
    CALL screen_hard_clear
    CALL status_mark_dirty
    LD   A, 1
    LD   (hal_layout_visibility_force_redraw), A
    RET

.mh_hborder:
    LD   C, 0
.mh_hlp:
    LD   A, C
    OR   A
    JP   Z, .mh_crn
    CP   SCREEN_COLS - 1
    JP   Z, .mh_crn
    LD   A, '-'
    JP   .mh_pch
.mh_crn:
    LD   A, '+'
.mh_pch:
    PUSH BC
    LD   E, COL_GREY
    CALL screen_put_char
    POP  BC
    INC  C
    LD   A, C
    CP   SCREEN_COLS
    JP   C, .mh_hlp
    RET

; ============================================================================
; Local Helpers (duplicated from ovl_ui.asm to keep 0 cross-overlay calls)
; ============================================================================
_uib_put_lgrey_s:
    LD   E, COL_LGREY
    JP   screen_put_str

_uib_put_lgrey_cstr:
    LD   E, COL_LGREY
    JP   _uib_put_cstr

_uib_draw_burden:
    LD   B, 0
    LD   C, 55
    LD   HL, _uib_str_burden
    CALL _uib_put_lgrey_s
    LD   HL, (inven_weight_lo)
    LD   DE, line_buf
    CALL _uib_fmt_tenths
    LD   A, '/'
    LD   (DE), A
    INC  DE
    PUSH DE
    CALL player_weight_limit
    POP  DE
    CALL _uib_fmt_tenths
    LD   HL, _uib_str_lb
    CALL _uib_append_str
    LD   B, 0
    LD   C, 63
    JP   _uib_put_linebuf_w

_uib_put_slot_col69:
    PUSH BC                     ; C = row in C
    LD   E, B
    LD   D, 0
    LD   HL, inv_item_id
    ADD  HL, DE
    LD   A, (HL)
    LD   HL, inv_qty
    ADD  HL, DE
    LD   B, (HL)
    LD   HL, inv_ego
    ADD  HL, DE
    LD   C, (HL)
    CALL inv_slot_weight        ; HL = tenths of lb
    LD   DE, temp_str_buf
    CALL _uib_fmt_tenths        ; DE at NUL
    LD   A, E
    SUB  LOW(temp_str_buf)
    PUSH AF                     ; save number width
    LD   HL, _uib_str_lb
    CALL _uib_append_str
    POP  AF                     ; A = number width
    POP  BC                     ; C = screen row
    LD   B, A                   ; B = number width
    LD   A, 74
    SUB  B
    CP   69
    JP   NC, .col_ok
    LD   A, 69
.col_ok:
    LD   B, C                   ; row
    LD   C, A                   ; col
    LD   E, COL_LGREY
    LD   HL, temp_str_buf
    JP   screen_put_str

_uib_fmt_tenths:
    LD   C, 10
    CALL div_hl_c
    PUSH AF
    CALL fmt_u16_dec
    POP  AF
    EX   DE, HL
    LD   (HL), '.'
    INC  HL
    ADD  A, '0'
    LD   (HL), A
    INC  HL
    LD   (HL), 0
    EX   DE, HL
    RET

_uib_put_cstr_w:
    LD   E, COL_WHITE
_uib_put_cstr:
    PUSH BC
    PUSH DE
    LD   DE, temp_str_buf
    CALL _uib_append_str
    POP  DE
    POP  BC
    LD   HL, temp_str_buf
    JP   screen_put_str

_uib_put_linebuf_w:
    LD   E, COL_WHITE
_uib_put_linebuf:
    LD   HL, line_buf
    JP   screen_put_str

_uib_put_slot_prefix:
    LD   C, 1
    LD   E, COL_LGREY
    PUSH BC
    CALL screen_put_char
    POP  BC
    LD   C, 2
    LD   A, ')'
    LD   E, COL_LGREY
    PUSH BC
    CALL screen_put_char
    POP  BC
    LD   C, 3
    LD   A, ' '
    LD   E, COL_LGREY
    JP   screen_put_char

_uib_copy_bounded:
.lp:
    LD   A, (HL)
    OR   A
    JP   Z, .done
    LD   (DE), A
    INC  HL
    INC  DE
    DEC  B
    JP   NZ, .lp
.done:
    XOR  A
    LD   (DE), A
    RET

_uib_append_str:
    LD   A, (HL)
    INC  HL
    OR   A
    JP   Z, .done
    CALL _uib_emit_byte
    JP   _uib_append_str
.done:
    XOR  A
    LD   (DE), A
    RET

_uib_emit_byte:
    OR   A
    JP   M, .bpe
    LD   (DE), A
    INC  DE
    RET
.bpe:
    PUSH HL
    SUB  0x80
    ADD  A, A
    LD   L, A
    LD   H, 0
    PUSH BC
    LD   BC, _uib_bpe_table
    ADD  HL, BC
    POP  BC
    LD   A, (HL)
    INC  HL
    LD   H, (HL)
    CALL _uib_emit_byte
    LD   A, H
    POP  HL
    JP   _uib_emit_byte

_uib_nth_str:
    OR   A
    RET  Z
    PUSH BC
    LD   B, A
.scan:
    LD   A, (HL)
    INC  HL
    OR   A
    JP   NZ, .scan
    DEC  B
    JP   NZ, .scan
    POP  BC
    RET

; ============================================================================
; Local Overlay Variables
; ============================================================================
_uib_tmp0:          DB 0
_uib_base_row:      DB 0
_uib_look_dx:       DB 0
_uib_look_dy:       DB 0

; ============================================================================
; Read-Only Tables & Compressed Strings
; ============================================================================
_uib_bpe_table:
    DB   0x65, 0x72
    DB   0x6F, 0x72
    DB   0x6F, 0x6E
    DB   0x69, 0x6E
    DB   0x61, 0x72
    DB   0x61, 0x6E
    DB   0x74, 0x72
    DB   0x74, 0x20
    DB   0x61, 0x70
    DB   0x65, 0x6E
    DB   0x6C, 0x65
    DB   0x20, 0x73
    DB   0x61, 0x6C
    DB   0x65, 0x20
    DB   0x83, 0x67
    DB   0x86, 0x88
    DB   0x75, 0x72
    DB   0x72, 0x6F
    DB   0x61, 0x73
    DB   0x64, 0x20
    DB   0x61, 0x67
    DB   0x81, 0x20
    DB   0x61, 0x63
    DB   0x65, 0x6C
    DB   0x69, 0x85
    DB   0x41, 0x20
    DB   0x61, 0x74
    DB   0x6C, 0x6F
    DB   0x61, 0x20
    DB   0x69, 0x74
    DB   0x6F, 0x6C
    DB   0x75, 0x6E
    DB   0x65, 0x73
    DB   0x6F, 0x75
    DB   0x64, 0x6F
    DB   0x63, 0x68
    DB   0x69, 0x73
    DB   0x47, 0x98
    DB   0xA5, 0x87
    DB   0x69, 0x82
    DB   0x8E, 0x20
    DB   0x65, 0x93
    DB   0x79, 0x20
    DB   0x2D, 0x2D
    DB   0x6F, 0x70
    DB   0xA2, 0x81
    DB   0x6F, 0x6F
    DB   0x20, 0x8F
    DB   0x74, 0x80
    DB   0x61, 0x6D
    DB   0x69, 0x67
    DB   0x89, 0x74
    DB   0x63, 0x6B
    DB   0x8B, 0x74
    DB   0x2C, 0x20
    DB   0x41, 0x6E
    DB   0x49, 0x6E
    DB   0xB2, 0x68
    DB   0x65, 0x6D
    DB   0x20, 0x28
    DB   0x73, 0x20
    DB   0x89, 0x20
    DB   0x69, 0x72
    DB   0x6C, 0x6C
    DB   0x65, 0x65
    DB   0x9E, 0x64
    DB   0x20, 0x20
    DB   0x6F, 0x6D
    DB   0x74, 0x68
    DB   0x59, 0xA1
    DB   0x82, 0x20
    DB   0xAC, 0xBD
    DB   0xB5, 0x61
    DB   0x75, 0x73
    DB   0x75, 0x6D
    DB   0x72, 0x69
    DB   0x69, 0x63
    DB   0x64, 0x80
    DB   0x96, 0x65
    DB   0xB9, 0x74
    DB   0x67, 0x80
    DB   0x65, 0x70
    DB   0x96, 0x6B
    DB   0xB8, 0x76
    DB   0x71, 0x75
    DB   0x9F, 0x65
    DB   0xA9, 0xAD
    DB   0xC8, 0xBE
    DB   0xD7, 0x63
    DB   0xD8, 0x92
    DB   0x75, 0x62
    DB   0x8C, 0x6C
    DB   0x68, 0x69
    DB   0xA0, 0x74
    DB   0x48, 0x8C
    DB   0xDE, 0x66
    DB   0x52, 0x6F
    DB   0x41, 0x72
    DB   0x6F, 0x90
    DB   0xAE, 0x6B
    DB   0x70, 0x6F
    DB   0x67, 0x92
    DB   0xE5, 0xAF
    DB   0x74, 0x65
    DB   0x72, 0x61
    DB   0x97, 0x6C
    DB   0x69, 0x64
    DB   0xB7, 0x20
    DB   0x84, 0x6D
    DB   0x43, 0x68
    DB   0xB0, 0x20
    DB   0x53, 0x65
    DB   0x57, 0x65
    DB   0x42, 0x90
    DB   0x53, 0x74
    DB   0x57, 0x49
    DB   0x54, 0x6F
    DB   0x77, 0x6E
    DB   0x6B, 0x65
    DB   0x74, 0x6F
    DB   0x63, 0x82
    DB   0x75, 0x65
    DB   0xAB, 0xAB
    DB   0xC5, 0x8B
    DB   0xFB, 0x65
    DB   0xFC, 0x8D
    DB   0x65, 0x64
    DB   0x72, 0xD5

_uib_str_burden:       DB "Burden: ", 0
_uib_str_lb:           DB " lb", 0
_uib_str_msg_hist:     DB "Message History", 0
_uib_str_no_msgs:      DB "(No messages)", 0
_uib_str_press_key:    DB "Press any key", 0
_uib_str_select_item:  DB "Select item", 0
_uib_str_inv_hdr:      DB 0xD3, 0xB3, 0x81, "y", 0 ; "Inventory"
_uib_str_nothing:      DB "Nothing.", 0
_uib_str_eq_hdr:       DB "E", 0xD4, "ipm", 0xB3, 0 ; "Equipment"
_uib_str_dash9:        DB 0xFA, 0xFA, "-", 0 ; "---------"
_uib_str_eq_none:      DB "(n", 0x82, "e)", 0 ; "(none)"
_uib_str_you_see:      DB 0xFD, 0 ; "You see "
_uib_str_a_mon:        DB "cre", 0x9A, 0x90, "e", 0 ; "creature"
_uib_str_rcl_prompt:   DB "Recall which? ", 0

_uib_eq_labels:
    DB   "Weapon: ", 0
    DB   "Body:   ", 0
    DB   "Shield: ", 0
    DB   "Head:   ", 0
    DB   "Hands:  ", 0
    DB   "Feet:   ", 0
    DB   "Light:  ", 0
    DB   "Ring:   ", 0
    DB   "Amulet: ", 0
    DB   "Ring:   ", 0
    DB   "Cloak:  ", 0
    DB   "Second: ", 0

_uib_town_cre_names:
    DB   "Fil", 0xC4, 0xAA, "S", 0x86, 0xC0, 0x87, "Ur", 0xA3, 0x83, 0 ; "Filthy Street Urchin"
    DB   "Bl", 0xDA, "b", 0x80, 0xA8, "Idiot", 0 ; "Blubbering Idiot"
    DB   "P", 0x9D, "iful-L", 0xE3, 0xA8, "Begg", 0x84, 0 ; "Pitiful-Looking Beggar"
    DB   "M", 0x85, "gy-L", 0xE3, 0xA8, "L", 0xD1, 0x80, 0 ; "Mangy-Looking Leper"
    DB   "S", 0xD4, 0x83, "t-Ey", 0xA9, 0xE0, "g", 0xF9, 0 ; "Squint-Eyed Rogue"
    DB   "S", 0x8E, 0x8E, 0xB6, "H", 0x88, "p", 0xAA, "Dr", 0x9F, "k", 0 ; "Singing, Happy Drunk"
    DB   "Me", 0x85, "-L", 0xE3, 0xA8, "M", 0x80, "c", 0x89, 0x84, "y", 0 ; "Mean-Looking Mercenary"
    DB   "B", 0x9A, "t", 0x8A, "-Sc", 0x84, "r", 0xA9, "Ve", 0xB0, 0x85, 0 ; "Battle-Scarred Veteran"

ovl_end:
    ASSERT_OVL_FIT ovl_start, ovl_end

    SAVEBIN "ovl_ui_b.ovl", ovl_start, ovl_end - ovl_start
