; ovl_item_mgt.asm — Moria8 CP/M 8080 Item Management, Consumable Foods, Refuel &
; Filtered Inventory Selector Overlay.
; (OVL_ITEM_MGT = 19, DAT slot 24)
;
; Pure Intel 8080 assembly (zero Z80-only instructions).
; Fixed vector jump table at OVL_WINDOW_BASE (0x5600):
;   +0:  JP ovl_item_mgt_pickup       ('g' / ',') -> CF=1 turn, CF=0 cancel
;   +3:  JP ovl_item_mgt_wear         ('w')       -> CF=1 turn, CF=0 cancel
;   +6:  JP ovl_item_mgt_takeoff      ('t')       -> CF=1 turn, CF=0 cancel
;   +9:  JP ovl_item_mgt_drop         ('d')       -> CF=1 turn, CF=0 cancel
;   +12: JP ovl_item_mgt_eat          ('E')       -> CF=1 turn, CF=0 cancel
;   +15: JP ovl_item_mgt_refuel       ('R')       -> CF=1 turn, CF=0 cancel
;   +18: JP ovl_item_mgt_select_inv   (A=filter, HL=prompt|0, B=hstr_id)
;                                                 -> CF=1, A=slot, C=id; CF=0 cancel
;
; Assembled with sjasmplus v1.24.0 (pure 0xNN hex syntax, DEVICE NOSLOT64K).
; No live state is kept in overlay-local RAM across any tramp_* call.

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
    JP   ovl_item_mgt_pickup        ; +0
    JP   ovl_item_mgt_wear          ; +3
    JP   ovl_item_mgt_takeoff       ; +6
    JP   ovl_item_mgt_drop          ; +9
    JP   ovl_item_mgt_eat           ; +12
    JP   ovl_item_mgt_refuel        ; +15
    JP   ovl_item_mgt_select_inv    ; +18

; ============================================================================
; +18: ovl_item_mgt_select_inv — Filtered Pack/Equipment Picker with '?' Modal List
; Input:  A = PIW_FILTER_* or ICAT_*, HL = prompt str (or 0), B = hstr_id
;         External callers passing HL in [0x5600..0x69FF] have HL resolved
;         from filter (because cross-overlay HL is overwritten on load).
; Output: CF = 1, A = selected slot, C = item_id; CF = 0 cancel / none
; ============================================================================
IM_FILTER_WEARABLE     EQU 0xF7

ovl_item_mgt_select_inv:
    LD   D, A
    LD   A, H
    OR   L
    JP   Z, .ext_hstr
    LD   A, H
    CP   0x56
    JP   C, .ext_ok
    CP   0x6A
    JP   NC, .ext_ok
    ; Caller's prompt was in overlay window -> map filter to prompt string
    LD   A, D
    CP   PIW_FILTER_RECHARGE
    LD   HL, _im_s_recharge
    JP   Z, .ext_ok
.ext_hstr:
    LD   HL, 0
.ext_ok:
    LD   A, D

_im_select_inv:
    LD   (piw_filter), A
    PUSH HL
    PUSH BC

    ; Build piw_visible_slots[0..piw_visible_count-1]
    XOR  A
    LD   (piw_visible_count), A
    LD   A, (piw_filter)
    CP   PIW_FILTER_EQUIP
    JP   NZ, .chk_pack
    LD   B, EQUIP_WEAPON
    LD   C, VISIBLE_EQUIP_END
    JP   .scan_lp
.chk_pack:
    LD   B, 0
    LD   C, MAX_INV_SLOTS
.scan_lp:
    LD   A, B
    CP   C
    JP   NC, .scan_done
    LD   E, B
    LD   D, 0
    LD   HL, inv_item_id
    ADD  HL, DE
    LD   A, (HL)
    CP   EMPTY_SLOT
    JP   Z, .scan_next
    PUSH BC
    PUSH DE
    CALL _im_slot_matches_filter
    POP  DE
    POP  BC
    JP   NC, .scan_next
    LD   A, (piw_visible_count)
    LD   L, A
    LD   H, 0
    LD   DE, piw_visible_slots
    ADD  HL, DE
    LD   (HL), B
    LD   HL, piw_visible_count
    INC  (HL)
.scan_next:
    INC  B
    JP   .scan_lp

.scan_done:
    POP  BC
    POP  HL
    LD   A, (piw_visible_count)
    OR   A
    JP   NZ, .have_items

    ; Nothing matches filter
    LD   A, (piw_filter)
    CP   ICAT_FOOD
    LD   B, HSTR_PIW_NO_FOOD
    JP   Z, .none_hstr_b
    CP   PIW_FILTER_AMMO
    LD   B, HSTR_RF_NO_AMMO
    JP   Z, .none_hstr_b
    CP   PIW_FILTER_FUEL
    LD   B, HSTR_PIR_NO_OIL
    JP   Z, .none_hstr_b
    LD   B, HSTR_PIW_NOTHING
.none_hstr_b:
    LD   A, B
    CALL msg_print_huff
    OR   A
    RET

.have_items:
    ; Format prompt into line_buf cleanly; patch "(a-v)" in-place if present
    LD   A, H
    OR   L
    JP   NZ, .cp_prompt
    LD   A, B
    OR   A
    JP   NZ, .dec_prompt
    LD   HL, _im_s_which
    JP   .cp_prompt
.dec_prompt:
    LD   DE, line_buf
    CALL huff_decode_string
    JP   .chk_trim_q
.cp_prompt:
    LD   DE, line_buf
    CALL _im_cpystr
.chk_trim_q:
    LD   HL, line_buf
.patch_lp:
    LD   A, (HL)
    OR   A
    JP   Z, .append_rng
    CP   '-'
    JP   NZ, .patch_next
    INC  HL
    LD   A, (HL)
    OR   A
    JP   Z, .prompt_ready
    LD   A, (piw_visible_count)
    DEC  A
    ADD  A, 'a'
    LD   (HL), A
    JP   .prompt_ready
.patch_next:
    INC  HL
    JP   .patch_lp
.append_rng:
    ; Prompt lacked "(a-v)" (e.g., book/recharge string) -> append " (a-X)"
    EX   DE, HL                     ; DE -> NUL at end of line_buf
    LD   HL, _im_s_range_pre        ; " (a-"
    CALL _im_cpystr                 ; returns DE at NUL after '-'
    LD   A, (piw_visible_count)
    DEC  A
    ADD  A, 'a'
    LD   (DE), A
    INC  DE
    LD   A, ')'
    LD   (DE), A
    INC  DE
    XOR  A
    LD   (DE), A
.prompt_ready:
    CALL msg_clear
    LD   B, 0
    LD   C, 0
    LD   E, COL_PROMPT
    LD   HL, line_buf
    CALL screen_put_str
    CALL screen_flush

.wait_key:
    CALL input_get_key
    CP   '?'
    JP   Z, .show_list
    CP   KEY_ESC
    JP   Z, .cancel
    CP   KEY_SPACE
    JP   Z, .cancel
    CP   0x03                       ; Ctrl-C
    JP   Z, .cancel
    CALL _im_pick_letter_a
    JP   NC, .cancel
    ; Clear prompt row cleanly and return CF=1, A=slot, C=item_id
    PUSH AF
    PUSH BC
    CALL _im_clear_prompt_row
    POP  BC
    POP  AF
    SCF
    RET

.cancel:
    CALL _im_clear_prompt_row
    LD   A, (piw_filter)
    CP   PIW_FILTER_IDENTIFY
    LD   A, HSTR_PIW_NEVERMIND
    JP   NZ, .cancel_msg
    LD   A, HSTR_PIQ_NOTHING
.cancel_msg:
    CALL msg_print_huff
    OR   A
    RET

.show_list:
    CALL tramp_ui_select_display
    PUSH AF
    CALL _im_redraw_play_screen
    POP  AF
    CP   KEY_ESC
    JP   Z, .cancel
    CP   KEY_SPACE
    JP   Z, .cancel
    CP   0x03
    JP   Z, .cancel
    CALL _im_pick_letter_a
    JP   C, .list_picked
    JP   .cancel
.list_picked:
    SCF
    RET

; _im_pick_letter_a — Convert key A ('a'..'a'+count-1 or A..Z) -> CF=1, A=slot, C=item_id.
_im_pick_letter_a:
    CP   'A'
    JP   C, .not_uc
    CP   'Z' + 1
    JP   NC, .not_uc
    OR   0x20
.not_uc:
    SUB  'a'
    RET  C
    LD   HL, piw_visible_count
    CP   (HL)
    JP   NC, .no
    LD   E, A
    LD   D, 0
    LD   HL, piw_visible_slots
    ADD  HL, DE
    LD   E, (HL)                    ; E = slot
    LD   D, 0
    LD   HL, inv_item_id
    ADD  HL, DE
    LD   C, (HL)                    ; C = item_id
    LD   A, E                       ; A = slot
    LD   (piw_slot), A
    SCF
    RET
.no:
    OR   A
    RET

; _im_slot_matches_filter — Check if inv slot E matches piw_filter -> CF=1.
_im_slot_matches_filter:
    LD   D, 0
    PUSH DE
    LD   HL, inv_ego
    ADD  HL, DE
    LD   B, (HL)
    LD   A, B
    AND  ITEM_PAGE_BIT
    LD   (item_cur_page), A
    LD   HL, inv_item_id
    ADD  HL, DE
    LD   D, (HL)                    ; D = item_id
    POP  HL                         ; L = slot

    LD   A, (piw_filter)
    CP   PIW_FILTER_ALL
    JP   Z, .yes
    CP   PIW_FILTER_EQUIP
    JP   Z, .yes
    CP   IM_FILTER_WEARABLE
    JP   NZ, .not_wear
    LD   A, (item_cur_page)
    OR   A
    JP   NZ, .w_chk
    LD   A, D
    CP   ITEM_SLOT_FLASK_OF_OIL
    JP   Z, .no
.w_chk:
    LD   A, D
    CALL item_get_category_a
    LD   E, A
    LD   D, 0
    LD   HL, equip_slot_for_cat
    ADD  HL, DE
    LD   A, (HL)
    CP   0xFF
    JP   Z, .no
    SCF
    RET
.not_wear:
    CP   PIW_FILTER_IDENTIFY
    JP   Z, .yes
.not_id:
    CP   PIW_FILTER_MAGE_BOOK
    JP   NZ, .not_mbook
    LD   A, (item_cur_page)
    OR   A
    JP   NZ, .no
    LD   A, D
    SUB  ITEM_SLOT_SPELLBOOK_BEGINNERS_MAGICK
    CP   4
    RET                             ; CF=1 iff < 4
.not_mbook:
    CP   PIW_FILTER_PRAYER_BOOK
    JP   NZ, .not_pbook
    LD   A, (item_cur_page)
    OR   A
    JP   NZ, .no
    LD   A, D
    SUB  ITEM_SLOT_HOLY_BOOK_OF_PRAYERS_BEGINNERS_HANDBOOK
    CP   4
    RET
.not_pbook:
    CP   PIW_FILTER_FUEL
    JP   NZ, .not_fuel
    LD   A, (item_cur_page)
    OR   A
    JP   NZ, .no
    LD   A, D
    CP   ITEM_SLOT_WOODEN_TORCH
    JP   Z, .yes
    CP   ITEM_SLOT_FLASK_OF_OIL
    JP   Z, .yes
    OR   A
    RET
.not_fuel:
    CP   PIW_FILTER_RECHARGE
    JP   NZ, .not_rech
    LD   A, D
    CALL item_get_category_a
    CP   ICAT_WAND
    JP   Z, .yes
    CP   ICAT_STAFF
    JP   Z, .yes
    OR   A
    RET
.not_rech:
    CP   PIW_FILTER_AMMO
    JP   NZ, .exact_cat
    LD   A, (inv_item_id + EQUIP_WEAPON)
    CP   EMPTY_SLOT
    JP   Z, .no
    LD   B, A
    LD   A, (inv_ego + EQUIP_WEAPON)
    AND  ITEM_PAGE_BIT
    JP   NZ, .no                    ; all launchers on Page 0
    LD   A, B
    CALL _im_launcher_msl           ; -> CF=1, A=req missile (1..3)
    RET  NC
    LD   C, A
    LD   A, D
    CALL icat_select_id
    JP   C, .no
    CALL icat_get_level_missile     ; B = missile byte
    LD   A, B
    OR   A
    JP   P, .no
    AND  0x7F
    CP   C
    JP   Z, .yes
    OR   A
    RET
.exact_cat:
    LD   B, A                       ; B = target ICAT_*
    LD   A, D
    CALL item_get_category_a
    CP   B
    JP   Z, .yes
.no:
    OR   A
    RET
.yes:
    SCF
    RET

; ============================================================================
; +0: ovl_item_mgt_pickup — Pick up gold or item under player
; ============================================================================
ovl_item_mgt_pickup:
    LD   A, (abi_player_y)
    LD   B, A
    LD   A, (abi_player_x)
    LD   C, A
    CALL floor_item_find_at         ; CF=1, A=floor_slot
    JP   C, .found
    LD   A, HSTR_IPU_NOTHING
    CALL msg_print_huff
    OR   A
    RET
.found:
    PUSH AF                         ; save floor slot
    CALL _im_fi_to_fi_add
    LD   A, (fi_add_ego)
    AND  ITEM_PAGE_BIT
    LD   (item_cur_page), A
    LD   A, (fi_add_id)
    CALL item_get_category_a
    CP   ICAT_GOLD
    JP   NZ, .non_gold

    ; Gold: 16-bit value = fi_qty + (fi_p1 << 8)
    LD   HL, (fi_add_qty)
    LD   A, (fi_add_p1)
    LD   H, A
    LD   E, 0
    PUSH HL
    CALL player_add_gold_24
    CALL status_mark_dirty
    POP  HL                         ; HL = gold amount
    POP  AF                         ; floor slot
    PUSH HL
    CALL floor_item_remove
    LD   A, HSTR_IPU_FOUND
    LD   DE, temp_str_buf
    CALL huff_decode_string         ; "You found ~"
    CALL _im_trim_tilde
    POP  HL
    CALL fmt_u16_dec                ; DE -> after digits
    LD   A, HSTR_IPU_GOLD           ; " gold pieces."
    CALL huff_decode_string
    LD   HL, temp_str_buf
    CALL msg_print_str
    LD   HL, zp_dirty_count
    INC  (HL)
    SCF
    RET

.non_gold:
    CALL inv_add_carried            ; CF=1, A=inv_slot; CF=0, A=HSTR_UIS_*
    JP   C, .picked
    POP  BC                         ; discard floor slot
    CALL msg_print_huff
    OR   A
    RET
.picked:
    POP  AF                         ; A = floor_slot
    CALL floor_item_remove
    LD   A, HSTR_IPU_PICKED         ; print picked-up fi_add_* qty/attrs before merge
    CALL _im_print_prefixed_a
    LD   HL, zp_dirty_count
    INC  (HL)
    SCF
    RET

; ============================================================================
; +3: ovl_item_mgt_wear — Wield weapon / wear armor / light / ring / amulet / cloak
; ============================================================================
ovl_item_mgt_wear:
    LD   A, IM_FILTER_WEARABLE
    LD   B, HSTR_PIW_WEAR_PROMPT
    LD   HL, 0
    CALL _im_select_inv
    RET  NC

    LD   E, A                       ; E = pack slot
    LD   D, 0
    LD   HL, inv_ego
    ADD  HL, DE
    LD   A, (HL)
    AND  ITEM_PAGE_BIT
    LD   (item_cur_page), A
    LD   A, C
    CALL item_get_category_a        ; A = ICAT_*
    LD   C, A                       ; C = category
    LD   L, A
    LD   H, 0
    LD   DE, equip_slot_for_cat
    ADD  HL, DE
    LD   A, (HL)                    ; A = dest equip slot or 0xFF
    CP   0xFF
    RET  Z

.slot_found:
    ; Ring: EQUIP_RING when free, else ALWAYS EQUIP_RING2
    CP   EQUIP_RING
    JP   NZ, .chk_cursed
    LD   HL, inv_item_id + EQUIP_RING
    LD   B, (HL)
    INC  B
    JP   Z, .chk_cursed             ; EQUIP_RING is EMPTY_SLOT (0xFF)
    LD   A, EQUIP_RING2

.chk_cursed:
    LD   B, A                       ; B = target equip slot
    LD   E, B
    LD   D, 0
    LD   HL, inv_item_id
    ADD  HL, DE
    LD   A, (HL)
    CP   EMPTY_SLOT
    JP   Z, .no_old_curse
    LD   HL, inv_flags
    ADD  HL, DE
    LD   A, (HL)
    AND  IF_CURSED
    JP   Z, .no_old_curse
    LD   A, HSTR_PIW_CURSED
    CALL msg_print_huff
    OR   A
    RET

.no_old_curse:
    LD   A, (piw_slot)
    LD   D, A                       ; D = pack slot
    LD   E, B
    PUSH BC                         ; [B=equip_slot, C=cat]
    PUSH DE                         ; [D=pack_slot]
    LD   A, D
    CALL _im_inv_to_fi_add          ; fi_add_* = item to wear
    ; Split 1 unit out of pack when qty >= 2
    LD   A, (fi_add_qty)
    CP   2
    JP   C, .chk_old_swap
    LD   A, 1
    LD   (fi_add_qty), A
    LD   E, B
    LD   D, 0
    LD   HL, inv_item_id
    ADD  HL, DE
    LD   A, (HL)
    CP   EMPTY_SLOT
    JP   Z, .torch_consume
    CALL _im_move_old_equip_b       ; preserves B, fi_add_*; CF=1 ok, CF=0 both pack+floor full
    JP   C, .torch_consume
    POP  DE
    POP  BC
    LD   A, HSTR_UIS_PACK_FULL
    CALL msg_print_huff
    OR   A
    RET
.torch_consume:
    LD   A, (piw_slot)
    CALL inv_consume_one
    POP  DE
    POP  BC
    JP   .place_new

.chk_old_swap:
    POP  DE                         ; D = pack_slot
    POP  BC                         ; B = equip_slot, C = cat
    LD   E, B
    LD   D, 0
    LD   HL, inv_item_id
    ADD  HL, DE
    LD   A, (HL)
    CP   EMPTY_SLOT
    JP   NZ, .swap_inplace
    PUSH BC
    LD   A, (piw_slot)
    CALL inv_remove_item
    POP  BC
    JP   .place_new
.swap_inplace:
    PUSH BC                         ; save B = equip_slot, C = cat
    LD   A, (piw_slot)
    LD   E, A
    LD   D, 0
    EX   DE, HL                     ; DE = &inv_item_id[equip_slot]
    LD   BC, inv_item_id
    ADD  HL, BC                     ; HL = &inv_item_id[pack_slot]
    LD   BC, TOTAL_INV_SLOTS
    LD   A, 8
.swap8_lp:
    PUSH AF
    LD   A, (DE)
    LD   (HL), A
    ADD  HL, BC
    EX   DE, HL
    ADD  HL, BC
    EX   DE, HL
    POP  AF
    DEC  A
    JP   NZ, .swap8_lp
    POP  BC                         ; B = equip_slot, C = cat

.place_new:
    ; Store fi_add_* into inv_*[B=equip_slot]
    PUSH BC
    LD   A, B
    CALL _im_fi_add_to_slot
    POP  BC
    ; Check light radius if EQUIP_LIGHT
    LD   A, B
    CP   EQUIP_LIGHT
    JP   NZ, .recalc_wear
    CALL _im_sync_light_from_slot
.recalc_wear:
    PUSH BC
    CALL tramp_modal_recalc_equipment
    CALL status_mark_dirty
    CALL los_update_visibility
    LD   HL, zp_dirty_count
    INC  (HL)
    POP  BC
    LD   A, B
    CP   EQUIP_WEAPON
    LD   A, HSTR_PIW_WIELD
    JP   Z, .pmsg
    LD   A, HSTR_PIW_WEARING
.pmsg:
    CALL _im_print_prefixed_a
    SCF
    RET

; ============================================================================
; +6: ovl_item_mgt_takeoff — Remove worn/wielded item, zero light if EQUIP_LIGHT
; ============================================================================
ovl_item_mgt_takeoff:
    LD   A, PIW_FILTER_EQUIP
    LD   B, HSTR_PIW_TAKEOFF_PROMPT
    LD   HL, 0
    CALL _im_select_inv
    RET  NC

    LD   E, A
    LD   D, 0
    LD   HL, inv_flags
    ADD  HL, DE
    LD   A, (HL)
    AND  IF_CURSED
    JP   Z, .not_cursed
    LD   A, HSTR_PIW_CURSED
    CALL msg_print_huff
    OR   A
    RET
.not_cursed:
    PUSH DE                         ; E = equip slot
    LD   A, E
    CALL _im_inv_to_fi_add
    CALL inv_add_item               ; copy to pack first
    POP  DE
    JP   C, .added
    LD   A, HSTR_UIS_PACK_FULL
    CALL msg_print_huff
    OR   A
    RET
.added:
    LD   D, 0
    LD   HL, inv_item_id
    ADD  HL, DE
    LD   (HL), EMPTY_SLOT
    LD   BC, TOTAL_INV_SLOTS
    LD   A, 7
.clr_off:
    ADD  HL, BC
    LD   (HL), 0
    DEC  A
    JP   NZ, .clr_off
    LD   A, E
    CP   EQUIP_LIGHT
    JP   NZ, .recalc_off
    XOR  A
    LD   (player_data + PL_LIGHT_RAD), A
    LD   (zp_light_radius), A
    LD   (abi_light_rad), A
.recalc_off:
    CALL tramp_modal_recalc_equipment
    CALL status_mark_dirty
    CALL los_update_visibility
    LD   HL, zp_dirty_count
    INC  (HL)
    LD   A, HSTR_PIW_TAKEOFF        ; "You take off the ~"
    CALL _im_print_the_item
    SCF
    RET

; ============================================================================
; +9: ovl_item_mgt_drop — Drop 1 unit of pack item onto floor at player position
; ============================================================================
ovl_item_mgt_drop:
    LD   A, PIW_FILTER_ALL
    LD   B, HSTR_IDR_PROMPT
    LD   HL, 0
    CALL _im_select_inv
    RET  NC

    LD   B, A                       ; B = pack slot
    PUSH BC
    CALL _im_inv_to_fi_add
    LD   A, (abi_player_x)
    LD   (fi_add_x), A
    LD   A, (abi_player_y)
    LD   (fi_add_y), A
    CALL floor_item_add
    POP  BC
    JP   C, .dropped
    LD   A, HSTR_IDR_FLOOR_FULL
    CALL msg_print_huff
    OR   A
    RET
.dropped:
    LD   A, B
    CALL inv_remove_item
    CALL status_mark_dirty
    LD   HL, zp_dirty_count
    INC  (HL)
    LD   A, HSTR_IDR_DROP
    CALL _im_print_prefixed_a
    SCF
    RET

; ============================================================================
; +12: ovl_item_mgt_eat — Consume food / mushroom / mold / waybread & apply effects
; ============================================================================
ovl_item_mgt_eat:
    ; Scan pack 0..MAX_INV_SLOTS-1 for first ICAT_FOOD (no prompt)
    LD   B, 0
.eat_scan:
    LD   E, B
    LD   D, 0
    LD   HL, inv_item_id
    ADD  HL, DE
    LD   A, (HL)
    CP   EMPTY_SLOT
    JP   Z, .eat_next
    LD   C, A                       ; C = item_id
    LD   HL, inv_ego
    ADD  HL, DE
    LD   A, (HL)
    AND  ITEM_PAGE_BIT
    LD   (item_cur_page), A
    LD   A, C
    CALL item_get_category_a
    CP   ICAT_FOOD
    JP   Z, .eat_found
.eat_next:
    INC  B
    LD   A, B
    CP   MAX_INV_SLOTS
    JP   C, .eat_scan
    LD   A, HSTR_PIW_NO_FOOD
    CALL msg_print_huff
    OR   A
    RET

.eat_found:
    ; B = slot, C = item_id
    LD   A, (item_cur_page)
    OR   A
    JP   Z, .page0_food
    LD   DE, 500
    JP   .apply_eat
.page0_food:
    LD   A, C
    CP   ITEM_SLOT_RATION_OF_FOOD
    LD   DE, 1500
    JP   Z, .apply_eat
    CP   ITEM_SLOT_PIECE_OF_ELVISH_WAYBREAD_L6
    JP   Z, .waybread
    CP   ITEM_SLOT_PIECE_OF_ELVISH_WAYBREAD_L20
    JP   Z, .waybread
    LD   DE, 500
    JP   .apply_eat
.waybread:
    LD   DE, 4000

.apply_eat:
    PUSH BC                         ; [B=slot, C=item_id]
    PUSH DE                         ; [food value]
    LD   A, B
    CALL _im_inv_to_fi_add
    LD   A, 1
    LD   (fi_add_qty), A
    POP  DE
    POP  BC
    PUSH BC
    PUSH DE
    LD   A, B
    CALL inv_consume_one
    POP  DE

    ; Update PL_FOOD_LO/HI capped at 4000, then player_update_hunger_state
    LD   HL, (player_data + PL_FOOD_LO)
    ADD  HL, DE
    LD   DE, 4000
    CALL cmp_hl_de
    JP   C, .food_ok
    LD   HL, 4000
.food_ok:
    LD   (player_data + PL_FOOD_LO), HL
    CALL player_update_hunger_state
    CALL status_mark_dirty

    ; Print "You eat the <name>. Delicious!" (or ". Yuck!" for Slime Mold on Page 0)
    LD   A, HSTR_PIW_EAT
    LD   DE, temp_str_buf
    CALL huff_decode_string
    CALL _im_trim_tilde
    XOR  A
    CALL _im_stage_itemdesc
    CALL item_format_staged
    LD   A, (fi_add_ego)
    AND  ITEM_PAGE_BIT
    JP   NZ, .eat_delic
    LD   A, (fi_add_id)
    CP   ITEM_SLOT_FOOD_SLIME_MOLD
    LD   A, HSTR_PIW_YUCK
    JP   Z, .eat_suf
.eat_delic:
    LD   A, HSTR_PIW_DELICIOUS
.eat_suf:
    CALL huff_decode_string
    LD   HL, temp_str_buf
    CALL msg_print_str

    POP  BC                         ; B = slot, C = item_id
    LD   A, (fi_add_ego)
    AND  ITEM_PAGE_BIT
    JP   NZ, .done_ok
    LD   A, C
    CALL tramp_items_eat_ext        ; applies mushroom 20..40 or waybread 43..44
.done_ok:
    SCF
    RET

; ============================================================================
; +15: ovl_item_mgt_refuel — Refuel worn Brass Lantern with Flask of Oil (max 250)
; ============================================================================
ovl_item_mgt_refuel:
    LD   A, (inv_item_id + EQUIP_LIGHT)
    CP   ITEM_SLOT_BRASS_LANTERN
    JP   Z, .is_lamp
    LD   A, HSTR_PIR_NOT_LAMP
    CALL msg_print_huff
    OR   A
    RET
.is_lamp:
    LD   A, (inv_ego + EQUIP_LIGHT)
    AND  ITEM_PAGE_BIT
    JP   Z, .lamp_ok
    LD   A, HSTR_PIR_NOT_LAMP
    CALL msg_print_huff
    OR   A
    RET
.lamp_ok:
    LD   B, 0
.oil_lp:
    LD   E, B
    LD   D, 0
    LD   HL, inv_item_id
    ADD  HL, DE
    LD   A, (HL)
    CP   ITEM_SLOT_FLASK_OF_OIL
    JP   NZ, .oil_next
    LD   HL, inv_ego
    ADD  HL, DE
    LD   A, (HL)
    AND  ITEM_PAGE_BIT
    JP   Z, .got_oil
.oil_next:
    INC  B
    LD   A, B
    CP   MAX_INV_SLOTS
    JP   C, .oil_lp
    LD   A, HSTR_PIR_NO_OIL
    CALL msg_print_huff
    OR   A
    RET
.got_oil:
    LD   E, B
    LD   D, 0
    LD   HL, inv_p1
    ADD  HL, DE
    LD   C, (HL)                    ; C = oil fuel before consume_one!
    PUSH BC
    LD   A, B
    CALL inv_consume_one
    POP  BC
    LD   A, (inv_p1 + EQUIP_LIGHT)
    ADD  A, C
    JP   C, .overflow
    CP   LANTERN_MAX_CHARGES + 1
    JP   C, .set_fuel
.overflow:
    LD   A, LANTERN_MAX_CHARGES
    LD   (inv_p1 + EQUIP_LIGHT), A
    LD   A, HSTR_PIR_OVERFLOW
    CALL msg_print_huff
    LD   A, HSTR_PIR_FULL
    JP   .ref_msg
.set_fuel:
    LD   (inv_p1 + EQUIP_LIGHT), A
    LD   A, HSTR_PIR_REFUELED
.ref_msg:
    CALL msg_print_huff
    LD   A, EQUIP_LIGHT
    CALL _im_sync_light_from_slot
    CALL los_update_visibility
    CALL status_mark_dirty
    LD   HL, zp_dirty_count
    INC  (HL)
    SCF
    RET

; ============================================================================
; Internal Helpers
; ============================================================================

_im_cpystr:
    LD   A, (HL)
    LD   (DE), A
    OR   A
    RET  Z
    INC  HL
    INC  DE
    JP   _im_cpystr

_im_trim_tilde:
    LD   HL, temp_str_buf
.find0:
    LD   A, (HL)
    OR   A
    JP   Z, .bk
    INC  HL
    JP   .find0
.bk:
    LD   D, H
    LD   E, L
    LD   BC, temp_str_buf
    OR   A
    CALL sbc_hl_bc
    RET  Z
    DEC  DE
    LD   A, (DE)
    CP   '~'
    RET  Z
    INC  DE
    RET

_im_clear_prompt_row:
    CALL msg_clear
    JP   screen_flush

_im_redraw_play_screen:
    CALL screen_clear
    CALL viewport_center_on_player
    CALL viewport_render
    CALL status_mark_dirty
    CALL status_draw
    JP   screen_flush

; Copy inv[A] -> fi_add_* + item_cur_page
_im_inv_to_fi_add:
    LD   E, A
    LD   D, 0
    LD   HL, inv_item_id
    ADD  HL, DE
    LD   A, (HL)
    LD   (fi_add_id), A
    LD   HL, inv_qty
    ADD  HL, DE
    LD   A, (HL)
    LD   (fi_add_qty), A
    XOR  A
    LD   (fi_add_qty_hi), A
    LD   HL, inv_p1
    ADD  HL, DE
    LD   A, (HL)
    LD   (fi_add_p1), A
    LD   HL, inv_to_hit
    ADD  HL, DE
    LD   A, (HL)
    LD   (fi_add_to_hit), A
    LD   HL, inv_to_dam
    ADD  HL, DE
    LD   A, (HL)
    LD   (fi_add_to_dam), A
    LD   HL, inv_to_ac
    ADD  HL, DE
    LD   A, (HL)
    LD   (fi_add_to_ac), A
    LD   HL, inv_flags
    ADD  HL, DE
    LD   A, (HL)
    LD   (fi_add_flags), A
    LD   HL, inv_ego
    ADD  HL, DE
    LD   A, (HL)
    LD   (fi_add_ego), A
    AND  ITEM_PAGE_BIT
    LD   (item_cur_page), A
    RET

; Copy floor[A] -> fi_add_*
_im_fi_to_fi_add:
    LD   E, A
    LD   D, 0
    LD   HL, fi_item_id
    ADD  HL, DE
    LD   A, (HL)
    LD   (fi_add_id), A
    LD   HL, fi_qty
    ADD  HL, DE
    LD   A, (HL)
    LD   (fi_add_qty), A
    LD   HL, fi_p1
    ADD  HL, DE
    LD   A, (HL)
    LD   (fi_add_p1), A
    LD   (fi_add_qty_hi), A
    LD   HL, fi_to_hit
    ADD  HL, DE
    LD   A, (HL)
    LD   (fi_add_to_hit), A
    LD   HL, fi_to_dam
    ADD  HL, DE
    LD   A, (HL)
    LD   (fi_add_to_dam), A
    LD   HL, fi_to_ac
    ADD  HL, DE
    LD   A, (HL)
    LD   (fi_add_to_ac), A
    LD   HL, fi_meta
    ADD  HL, DE
    LD   A, (HL)
    LD   (fi_add_flags), A
    LD   HL, fi_meta_hi
    ADD  HL, DE
    LD   A, (HL)
    LD   (fi_add_ego), A
    RET

; Store fi_add_* -> inv[A]
_im_fi_add_to_slot:
    LD   E, A
    LD   D, 0
    LD   HL, inv_item_id
    ADD  HL, DE
    LD   A, (fi_add_id)
    LD   (HL), A
    LD   HL, inv_qty
    ADD  HL, DE
    LD   A, (fi_add_qty)
    LD   (HL), A
    LD   HL, inv_p1
    ADD  HL, DE
    LD   A, (fi_add_p1)
    LD   (HL), A
    LD   HL, inv_to_hit
    ADD  HL, DE
    LD   A, (fi_add_to_hit)
    LD   (HL), A
    LD   HL, inv_to_dam
    ADD  HL, DE
    LD   A, (fi_add_to_dam)
    LD   (HL), A
    LD   HL, inv_to_ac
    ADD  HL, DE
    LD   A, (fi_add_to_ac)
    LD   (HL), A
    LD   HL, inv_flags
    ADD  HL, DE
    LD   A, (fi_add_flags)
    LD   (HL), A
    LD   HL, inv_ego
    ADD  HL, DE
    LD   A, (fi_add_ego)
    LD   (HL), A
    RET

_im_print_prefixed_a:
    LD   DE, temp_str_buf
    CALL huff_decode_string
    CALL _im_trim_tilde
_im_finish_item_msg:
    XOR  A
    CALL _im_stage_itemdesc
    LD   A, (itemdesc_flags)
    AND  IF_IDENTIFIED
    CALL _im_format_no_unid_light
    LD   A, '.'
    LD   (DE), A
    INC  DE
    XOR  A
    LD   (DE), A
    LD   HL, temp_str_buf
    JP   msg_print_str

_im_format_no_unid_light:
    LD   (itemdesc_flags), A
    OR   A
    JP   NZ, item_format_staged
    LD   A, (itemdesc_ego)
    AND  ITEM_PAGE_BIT
    LD   (item_cur_page), A
    LD   A, (itemdesc_item_id)
    CALL item_get_category_a
    CP   ICAT_LIGHT
    JP   NZ, item_format_staged
    PUSH DE
    CALL item_format_staged
    POP  DE
    LD   HL, item_name_decode_buf
    JP   _im_cpystr

_im_print_the_item:
    LD   DE, temp_str_buf
    CALL huff_decode_string
    CALL _im_trim_tilde
    JP   _im_finish_item_msg

_im_stage_itemdesc:
    LD   (itemdesc_qty), A
    LD   A, (fi_add_id)
    LD   (itemdesc_item_id), A
    LD   A, (fi_add_p1)
    LD   (itemdesc_p1), A
    LD   A, (fi_add_to_hit)
    LD   (itemdesc_to_hit), A
    LD   A, (fi_add_to_dam)
    LD   (itemdesc_to_dam), A
    LD   A, (fi_add_to_ac)
    LD   (itemdesc_to_ac), A
    LD   A, (fi_add_flags)
    LD   (itemdesc_flags), A
    LD   A, (fi_add_ego)
    LD   (itemdesc_ego), A
    RET

_im_sync_light_from_slot:
    LD   E, A
    LD   D, 0
    LD   HL, inv_p1
    ADD  HL, DE
    LD   A, (HL)
    OR   A
    JP   Z, .set_r
    LD   A, 1
.set_r:
    LD   (player_data + PL_LIGHT_RAD), A
    LD   (zp_light_radius), A
    LD   (abi_light_rad), A
    RET

; Launcher helper: Page 0 slot A -> CF=1, A=req_msl(1..3), B=idx(0..5); preserves DE
_im_launcher_msl:
    SUB  ITEM_SLOT_SHORT_BOW
    CP   6
    RET  NC
    LD   B, A
    PUSH DE
    LD   E, A
    LD   D, 0
    LD   HL, _im_l_msl
    ADD  HL, DE
    LD   A, (HL)
    POP  DE
    SCF
    RET

_im_move_old_equip_b:
    LD   HL, (fi_add_id)
    PUSH HL
    LD   HL, (fi_add_qty_hi)
    PUSH HL
    LD   HL, (fi_add_to_hit)
    PUSH HL
    LD   HL, (fi_add_to_ac)
    PUSH HL
    LD   A, (fi_add_ego)
    PUSH AF
    PUSH BC
    LD   A, B
    CALL _im_inv_to_fi_add
    CALL inv_add_item
    POP  BC
    JP   C, .mv_ok
    PUSH BC
    LD   A, (abi_player_x)
    LD   (fi_add_x), A
    LD   A, (abi_player_y)
    LD   (fi_add_y), A
    CALL floor_item_add
    POP  BC
    JP   C, .mv_ok
    LD   D, 0
    JP   .mv_rest
.mv_ok:
    LD   D, 1
.mv_rest:
    POP  AF
    LD   (fi_add_ego), A
    AND  ITEM_PAGE_BIT
    LD   (item_cur_page), A
    POP  HL
    LD   (fi_add_to_ac), HL
    POP  HL
    LD   (fi_add_to_hit), HL
    POP  HL
    LD   (fi_add_qty_hi), HL
    POP  HL
    LD   (fi_add_id), HL
    LD   A, D
    RRA                             ; CF = bit 0 of D (1=ok, 0=both full)
    RET

_im_l_msl:        DB 1, 1, 1, 2, 2, 3
_im_s_recharge:   DB "Recharge which item (a-v)?", 0
_im_s_which:      DB "Which item?", 0
_im_s_range_pre:  DB " (a-", 0

ovl_end:
    ASSERT_OVL_FIT ovl_start, ovl_end
    SAVEBIN "ovl_item_mgt.ovl", ovl_start, ovl_end - ovl_start
