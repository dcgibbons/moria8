; ovl_spell_eff.asm — Moria8 CP/M 8080 Spell & Prayer Execution Overlay
; (OVL_SPELL_EFF = 16, DAT slot 21)
;
; Fixed vector jump table at OVL_WINDOW_BASE (0x5600):
;   +0:  JP ovl_spell_eff_execute (uses pm_spell_type, pm_spell_idx)
;
; Pure Intel 8080 assembly (sjasmplus v1.24.0, pure 0xNN hex syntax, DEVICE NOSLOT64K).
; Never keep live state in overlay-local RAM across any tramp_* call!
; Shared bolt/ball/poly/area implementations live in OVL_SPELL_EFF_B (called via tramp_spell_eff_*).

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
    JP   ovl_spell_eff_execute

; ============================================================================
; +0: ovl_spell_eff_execute — Execute cast spell/prayer (pm_spell_type, pm_spell_idx)
; Output: CF = 1 if executed, CF = 0 if cancelled at direction/item/genocide prompt
; ============================================================================
ovl_spell_eff_execute:
    LD   A, 0xFF
    LD   (proj_dir), A

    LD   A, (pm_spell_type)
    CP   SPELL_PRIEST
    LD   HL, ovl_spell_eff_mage_tbl
    JP   NZ, .chk_idx
    LD   HL, ovl_spell_eff_priest_tbl
.chk_idx:
    LD   A, (pm_spell_idx)
    CP   31
    JP   C, ovl_spell_eff_tbl_dispatch
    SCF
    RET

ovl_spell_eff_tbl_dispatch:
    ADD  A, A
    CALL hl_add_a
    CALL ld_hl_ind_hl
    JP   (HL)

; ============================================================================
; Spell & Prayer Dispatch Tables
; ============================================================================
ovl_spell_eff_mage_tbl:
    DW ovl_spell_eff_m0, ovl_spell_eff_m1, ovl_spell_eff_m2, ovl_spell_eff_m3
    DW ovl_spell_eff_m4, ovl_spell_eff_m5, ovl_spell_eff_m6, ovl_spell_eff_m7
    DW ovl_spell_eff_m8, ovl_spell_eff_m9, ovl_spell_eff_m10, ovl_spell_eff_cure_poison
    DW ovl_spell_eff_m12, ovl_spell_eff_m13, ovl_spell_eff_m14, ovl_spell_eff_m15
    DW ovl_spell_eff_create_food, ovl_spell_eff_m17, ovl_spell_eff_m18, ovl_spell_eff_m19
    DW tramp_items_eff_identify, ovl_spell_eff_m21, ovl_spell_eff_m22, ovl_spell_eff_m23
    DW ovl_spell_eff_m24, ovl_spell_eff_m25, ovl_spell_eff_m26, ovl_spell_eff_m27
    DW ovl_spell_eff_m28, ovl_spell_eff_m29, ovl_spell_eff_m30

ovl_spell_eff_priest_tbl:
    DW ovl_spell_eff_p0, ovl_spell_eff_p1, ovl_spell_eff_p2, ovl_spell_eff_remove_fear
    DW ovl_spell_eff_m3, ovl_spell_eff_p5, ovl_spell_eff_p6, ovl_spell_eff_p7
    DW ovl_spell_eff_m7, ovl_spell_eff_p9, ovl_spell_eff_m4, ovl_spell_eff_p11
    DW ovl_spell_eff_m18, ovl_spell_eff_create_food, ovl_spell_eff_p14, ovl_spell_eff_p15
    DW ovl_spell_eff_cure_poison, ovl_spell_eff_p17, ovl_spell_eff_p18, ovl_spell_eff_p19
    DW ovl_spell_eff_p20, ovl_spell_eff_p21, ovl_spell_eff_p22, ovl_spell_eff_p23
    DW ovl_spell_eff_p24, ovl_spell_eff_p25, ovl_spell_eff_p26, ovl_spell_eff_p27
    DW ovl_spell_eff_p28, ovl_spell_eff_p29, ovl_spell_eff_p30

; ============================================================================
; Trampoline Forwarders to OVL_SPELL_EFF_B / OVL_ITEMS_EFF / OVL_ITEMS
; ============================================================================
ovl_spell_eff_m1:  LD A, 17 : JP tramp_spell_eff_area
ovl_spell_eff_m3:  LD A, 22 : JP tramp_spell_eff_area
ovl_spell_eff_m7:  LD A, 7  : JP tramp_spell_eff_area
ovl_spell_eff_m9:  LD A, 11 : JP tramp_spell_eff_area
ovl_spell_eff_m10: LD A, 4  : JP tramp_spell_eff_area
ovl_spell_eff_m15: LD A, 23 : JP tramp_spell_eff_area
ovl_spell_eff_m18: LD A, 5  : JP tramp_spell_eff_area
ovl_spell_eff_m19: XOR A    : JP tramp_spell_eff_poly
ovl_spell_eff_m21: LD A, 6  : JP tramp_spell_eff_area
ovl_spell_eff_m23: LD A, 8  : JP tramp_spell_eff_area
ovl_spell_eff_m26: LD A, 10 : JP tramp_spell_eff_area
ovl_spell_eff_m29: XOR A    : JP tramp_items_world_cold
ovl_spell_eff_m30: LD A, 14 : JP tramp_spell_eff_area

ovl_spell_eff_p0:  LD A, 16 : JP tramp_spell_eff_area
ovl_spell_eff_p5:  LD A, 20 : JP tramp_spell_eff_area
ovl_spell_eff_p6:  LD A, 21 : JP tramp_spell_eff_area
ovl_spell_eff_p21: LD A, 1  : JP tramp_items_world_cold
ovl_spell_eff_p22: XOR A    : JP tramp_spell_eff_area
ovl_spell_eff_p24: LD A, 3  : JP tramp_spell_eff_area
ovl_spell_eff_p29: LD A, 24 : JP tramp_spell_eff_area
ovl_spell_eff_p30: LD A, 25 : JP tramp_spell_eff_area

; ============================================================================
; Mage Spell Handlers
; ============================================================================
ovl_spell_eff_m0:
    LD   BC, (2 << 8) | 6
    LD   D, ELEM_NONE
    JP   ovl_spell_eff_cast_bolt
ovl_spell_eff_m8:
    LD   BC, (3 << 8) | 8
    LD   D, ELEM_LIGHTNING
    JP   ovl_spell_eff_cast_bolt
ovl_spell_eff_m14:
    LD   BC, (4 << 8) | 8
    LD   D, ELEM_FROST
    JP   ovl_spell_eff_cast_bolt
ovl_spell_eff_m22:
    LD   BC, (6 << 8) | 8
    LD   D, ELEM_FIRE
ovl_spell_eff_cast_bolt:
    LD   A, B
    LD   (eff_arg0), A
    LD   A, C
    LD   (eff_arg1), A
    LD   A, D
    LD   (eff_arg2), A
    LD   A, 1
    LD   (eff_arg3), A          ; +1 bonus on mage bolts
    JP   tramp_spell_eff_bolt

ovl_spell_eff_m6:
    LD   D, 9
    LD   E, ELEM_POISON
    JP   ovl_spell_eff_cast_ball
ovl_spell_eff_m24:
    LD   D, 33
    LD   E, ELEM_FROST
    JP   ovl_spell_eff_cast_ball
ovl_spell_eff_m28:
    LD   D, 49
    LD   E, ELEM_FIRE
ovl_spell_eff_cast_ball:
    XOR  A
    LD   (ball_harm), A
    LD   A, D
    LD   (eff_arg0), A
    LD   A, E
    LD   (eff_arg1), A
    JP   tramp_spell_eff_ball

ovl_spell_eff_m2:
    LD   A, 10
    JP   tramp_items_eff_teleport
ovl_spell_eff_m4:
    LD   B, 4
    LD   C, 4
    JP   ovl_spell_eff_heal_dice

ovl_spell_eff_m5:
    CALL ovl_spell_eff_find_secret_doors
    LD   A, 20                  ; sub_det_traps
    JP   tramp_spell_eff_area

ovl_spell_eff_m12:
    XOR  A
    JP   tramp_items_eff_teleport
ovl_spell_eff_m13:
    XOR  A
    JP   ovl_spell_eff_remove_curse
ovl_spell_eff_m17:
    LD   A, 20
    JP   ovl_spell_eff_recharge
ovl_spell_eff_m25:
    LD   A, 50
    JP   ovl_spell_eff_recharge

ovl_spell_eff_m27:
    LD   A, 20
    CALL rng_range
    INC  A
    LD   HL, abi_player_lvl
    ADD  A, (HL)                ; A = rng(20) + 1 + pl_lvl (capped <= 127)
    JP   P, .h_add
    LD   A, 127
.h_add:
    LD   HL, zp_eff_speed
    ADD  A, (HL)                ; unsigned add: concurrent with zp_eff_slow, saturates at 127
    JP   C, .h_cap
    CP   128
    JP   C, .h_st
.h_cap:
    LD   A, 127
.h_st:
    LD   (HL), A
    LD   A, HSTR_PIQ_SPEED
    CALL msg_print_huff
    SCF
    RET

; ============================================================================
; Priest Prayer Handlers
; ============================================================================
ovl_spell_eff_p1:
    LD   B, 3
    LD   C, 3
    JP   ovl_spell_eff_heal_dice
ovl_spell_eff_p2:
    LD   A, 12
    CALL rng_range
    ADD  A, 12
    JP   ovl_spell_eff_add_bless
ovl_spell_eff_p7:
    LD   HL, zp_eff_poison
    LD   A, (HL)
    OR   A
    JP   Z, .p7_ok
    OR   A
    RRA
    OR   1
    LD   (HL), A
    LD   A, HSTR_EFF_POISON_END
    CALL msg_print_huff
.p7_ok:
    SCF
    RET
ovl_spell_eff_p9:
    XOR  A                      ; P9 Portal = eff_teleport_self (unlimited & silent)
    JP   tramp_items_eff_teleport
ovl_spell_eff_p11:
    LD   A, 24
    CALL rng_range
    ADD  A, 24
    JP   ovl_spell_eff_add_bless
ovl_spell_eff_p14:
    LD   A, 1
    JP   ovl_spell_eff_remove_curse
ovl_spell_eff_p15:
    LD   A, 10
    CALL rng_range
    ADD  A, 11
    LD   HL, zp_eff_resist
    CALL ovl_spell_eff_add_sat
    LD   A, 10
    CALL rng_range
    ADD  A, 11
    LD   HL, eff_resist_cold_timer
    CALL ovl_spell_eff_add_sat
    LD   HL, ovl_spell_eff_s_resist
    CALL msg_print_str
    SCF
    RET
ovl_spell_eff_p17:
    LD   B, 3
    LD   C, 6
    CALL roll_dice_bc
    LD   A, (abi_player_lvl)
    ADD  A, L
    JP   NC, .orb_c
    LD   A, 255
.orb_c:
    LD   (eff_arg0), A
    LD   A, ELEM_HOLY
    LD   (eff_arg1), A
    LD   A, CF_EVIL
    LD   (ball_harm), A
    JP   tramp_spell_eff_ball
ovl_spell_eff_p18:
    LD   B, 8
    LD   C, 4
    JP   ovl_spell_eff_heal_dice
ovl_spell_eff_p23:
    LD   B, 16
    LD   C, 4
ovl_spell_eff_heal_dice:
    CALL roll_dice_bc
    JP   ovl_spell_eff_heal_report
ovl_spell_eff_p27:
    LD   HL, 200
ovl_spell_eff_heal_report:
    ; Silent if PL_HP >= PL_MHP; else heal + tiered msg
    PUSH HL                     ; save heal amount
    LD   HL, (player_data + PL_HP_LO)
    EX   DE, HL
    LD   HL, (player_data + PL_MHP_LO)
    CALL cmp_hl_de              ; CF=1 if MHP < HP, Z=1 if MHP == HP
    POP  HL
    JP   C, .h_full
    JP   Z, .h_full
    PUSH HL
    CALL eff_heal
    CALL player_sync_to_abi
    CALL status_mark_dirty
    POP  HL                     ; HL = heal amount
    LD   A, H
    OR   A
    LD   A, HSTR_PIQ_VERY_GOOD
    JP   NZ, .h_msg
    LD   A, L
    CP   5
    LD   A, HSTR_PIQ_LITTLE_BETTER
    JP   C, .h_msg
    LD   A, L
    CP   15
    LD   A, HSTR_EFF_POISON_END
    JP   C, .h_msg
    LD   A, L
    CP   35
    LD   A, HSTR_PIQ_MUCH_BETTER
    JP   C, .h_msg
    LD   A, HSTR_PIQ_VERY_GOOD
.h_msg:
    CALL msg_print_huff
.h_full:
    SCF
    RET

ovl_spell_eff_p19:
    LD   A, 24
    CALL rng_range
    ADD  A, 25
    LD   HL, zp_eff_see_inv
    LD   C, (HL)                ; old see_inv
    CALL ovl_spell_eff_add_sat
    LD   A, (zp_eff_invis)
    OR   C
    JP   NZ, .p19_done          ; onset-only message
    LD   A, HSTR_PIQ_EYES_TINGLE
    CALL msg_print_huff
.p19_done:
    SCF
    RET
ovl_spell_eff_p20:
    LD   A, 25
    CALL rng_range
    INC  A
    LD   B, A
    CALL ovl_spell_eff_3x_lvl
    ADD  A, B
    JP   NC, .pe_ok
    LD   A, 255
.pe_ok:
    LD   HL, zp_eff_protect
    LD   C, (HL)                ; old protect
    CALL ovl_spell_eff_add_sat
    LD   A, C
    OR   A
    JP   NZ, .p20_done          ; onset-only message
    LD   A, HSTR_PIQ_PROTECTED
    CALL msg_print_huff
.p20_done:
    SCF
    RET
ovl_spell_eff_p25:
    LD   A, 48
    CALL rng_range
    ADD  A, 48
    JP   ovl_spell_eff_add_bless
ovl_spell_eff_p26:
    CALL ovl_spell_eff_3x_lvl
    LD   (eff_arg0), A
    LD   A, 2                   ; sub_dispel_und
    CALL tramp_spell_eff_area
    JP   ovl_spell_eff_dispel_chk_none
ovl_spell_eff_p28:
    CALL ovl_spell_eff_3x_lvl
    LD   (eff_arg0), A
    LD   A, 1                   ; sub_dispel_evil
    CALL tramp_spell_eff_area
ovl_spell_eff_dispel_chk_none:
    LD   A, (bss_scratch + 7)
    OR   A
    JP   NZ, .dc_done
    LD   A, HSTR_PIQ_NOTHING
    CALL msg_print_huff
.dc_done:
    SCF
    RET

; ============================================================================
; Local Utility Spell Implementations
; ============================================================================
ovl_spell_eff_find_secret_doors:
    LD   B, 1
.ylp:
    LD   C, 1
.xlp:
    CALL map_get_tile
    JP   C, .nxt
    LD   E, A
    AND  TILE_TYPE_MASK
    CP   TILE_SECRET
    JP   NZ, .nxt
    LD   A, E
    AND  TILE_FLAG_MASK
    OR   TILE_DOOR_CLOSED | FLAG_VISITED
    CALL map_set_tile
.nxt:
    INC  C
    LD   A, C
    CP   MAP_COLS - 1
    JP   C, .xlp
    INC  B
    LD   A, B
    CP   MAP_ROWS - 1
    JP   C, .ylp

    LD   A, 1
    LD   (vis_room_revealed), A
    LD   HL, zp_dirty_count
    INC  (HL)
    SCF
    RET

ovl_spell_eff_cure_poison:
    LD   HL, zp_eff_poison
    LD   A, (HL)
    OR   A
    JP   Z, .done
    LD   (HL), 0
    LD   A, HSTR_EFF_POISON_END
    CALL msg_print_huff
.done:
    SCF
    RET

ovl_spell_eff_remove_fear:
    LD   HL, eff_fear_timer
    LD   A, (HL)
    OR   A
    JP   Z, .done
    LD   (HL), 0
    LD   A, HSTR_EFF_FEAR_END
    CALL msg_print_huff
.done:
    SCF
    RET

ovl_spell_eff_add_bless:
    LD   HL, zp_eff_bless
    LD   C, (HL)
    CALL ovl_spell_eff_add_sat
    LD   A, C
    OR   A
    JP   NZ, .done
    LD   HL, ovl_spell_eff_s_bless
    CALL msg_print_str
.done:
    SCF
    RET

ovl_spell_eff_add_sat:
    ADD  A, (HL)
    JP   NC, .ok
    LD   A, 255
.ok:
    LD   (HL), A
    RET

ovl_spell_eff_3x_lvl:
    LD   A, (abi_player_lvl)
    LD   B, A
    ADD  A, B
    JP   NC, .a2
    LD   A, 255
    RET
.a2:
    ADD  A, B
    RET  NC
    LD   A, 255
    RET

ovl_spell_eff_remove_curse:
    ; A = 0: worn equip 22..33 (M13); A = 1: all 0..33 (P14)
    OR   A
    LD   C, EQUIP_WEAPON
    LD   B, TOTAL_INV_SLOTS
    JP   Z, .lp
    LD   C, 0
.lp:
    LD   E, C
    LD   D, 0
    LD   HL, inv_flags
    ADD  HL, DE
    LD   A, (HL)
    AND  ~IF_CURSED
    LD   (HL), A
    INC  C
    LD   A, C
    CP   B
    JP   C, .lp
    LD   A, HSTR_PIQ_CLEANSED
    CALL msg_print_huff
    SCF
    RET

ovl_spell_eff_find_fi_at:
    LD   E, 0
.lp:
    LD   D, 0
    LD   HL, fi_item_id
    ADD  HL, DE
    LD   A, (HL)
    CP   FI_EMPTY
    JP   Z, .nx
    LD   HL, fi_x
    ADD  HL, DE
    LD   A, (HL)
    CP   C
    JP   NZ, .nx
    LD   HL, fi_y
    ADD  HL, DE
    LD   A, (HL)
    CP   B
    JP   NZ, .nx
    LD   A, E
    SCF
    RET
.nx:
    INC  E
    LD   A, E
    CP   MAX_FLOOR_ITEMS
    JP   C, .lp
    OR   A
    RET

ovl_spell_eff_create_food:
    LD   A, (abi_player_y)
    LD   B, A
    LD   A, (abi_player_x)
    LD   C, A
    CALL ovl_spell_eff_find_fi_at
    CALL C, floor_item_remove
    LD   A, (abi_player_x)
    LD   (fi_add_x), A
    LD   A, (abi_player_y)
    LD   (fi_add_y), A
    LD   A, ITEM_SLOT_RATION_OF_FOOD
    LD   (fi_add_id), A
    LD   A, ITEM_PAGE_RATION_OF_FOOD
    LD   (item_cur_page), A
    LD   A, 1
    LD   (fi_add_qty), A
    XOR  A
    LD   (fi_add_qty_hi), A
    LD   (fi_add_p1), A
    LD   (fi_add_to_hit), A
    LD   (fi_add_to_dam), A
    LD   (fi_add_to_ac), A
    LD   (fi_add_flags), A
    LD   (fi_add_ego), A
    CALL floor_item_add
    JP   C, .ok
    LD   A, HSTR_PMU_GLYPH_BLOCK ; "There is already an object under you."
    CALL msg_print_huff
    SCF
    RET
.ok:
    LD   A, 1
    LD   (vis_room_revealed), A
    LD   HL, zp_dirty_count
    INC  (HL)
    LD   A, HSTR_PMU_CREATE_FOOD
    CALL msg_print_huff
    SCF
    RET

ovl_spell_eff_recharge:
    ; A = power (20 or 50)
    PUSH AF
    LD   A, PIW_FILTER_RECHARGE
    LD   HL, 0x5600             ; trigger overlay-prompt lookup in ovl_item_mgt
    LD   B, 0
    CALL tramp_item_mgt_select_inv
    JP   C, .got_item
    POP  AF
    OR   A
    RET
.got_item:
    POP  BC                     ; B = power
    LD   E, A
    LD   D, 0                   ; DE = slot
    LD   HL, inv_p1
    ADD  HL, DE
    LD   C, (HL)                ; C = cur charges

    LD   A, B
    OR   A
    RRA
    OR   A
    RRA
    OR   A
    RRA
    LD   L, A                   ; L = power >> 3
    ADD  A, 2
    CP   C
    JP   Z, .chk_blow
    JP   NC, .add_chg
.chk_blow:
    PUSH DE
    PUSH HL
    LD   A, 4
    CALL rng_range
    POP  HL
    POP  DE
    OR   A
    JP   NZ, .add_chg
    LD   A, E
    CALL inv_remove_item
    CALL status_mark_dirty
    LD   HL, ovl_spell_eff_s_blow
    CALL msg_print_str
    SCF
    RET
.add_chg:
    LD   A, L
    INC  A
    PUSH DE
    CALL rng_range
    POP  DE
    ADD  A, 2
    LD   HL, inv_p1
    ADD  HL, DE
    ADD  A, (HL)
    JP   NC, .st_c
    LD   A, 255
.st_c:
    LD   (HL), A
    ; Print "The <item> glows briefly."
    PUSH DE
    LD   HL, inv_item_id
    ADD  HL, DE
    LD   A, (HL)
    LD   (itemdesc_item_id), A
    LD   HL, inv_ego
    ADD  HL, DE
    LD   A, (HL)
    LD   (itemdesc_ego), A
    XOR  A
    LD   (itemdesc_qty), A
    LD   (itemdesc_flags), A
    LD   DE, line_buf
    LD   HL, ovl_spell_eff_s_the
    CALL ovl_spell_eff_strcpy
    CALL item_format_staged
    POP  DE
    ; Walk line_buf to NUL and append " glows briefly."
    LD   HL, line_buf
.fnul:
    LD   A, (HL)
    OR   A
    JP   Z, .app_g
    INC  HL
    JP   .fnul
.app_g:
    EX   DE, HL
    LD   HL, ovl_spell_eff_s_glow
    CALL ovl_spell_eff_strcpy
    LD   HL, line_buf
    CALL msg_print_str
    SCF
    RET

ovl_spell_eff_strcpy:
    LD   A, (HL)
    OR   A
    JP   Z, .done
    LD   (DE), A
    INC  HL
    INC  DE
    JP   ovl_spell_eff_strcpy
.done:
    LD   (DE), A
    RET

; ============================================================================
; Strings
; ============================================================================
ovl_spell_eff_s_the:     DB "The ", 0
ovl_spell_eff_s_bless:   DB "You feel righteous!", 0
ovl_spell_eff_s_resist:  DB "You feel resistant to heat and cold.", 0
ovl_spell_eff_s_blow:    DB "There is a bright flash of light.", 0
ovl_spell_eff_s_glow:    DB " glows briefly.", 0

ovl_end:
    ASSERT_OVL_FIT ovl_start, ovl_end

    SAVEBIN "ovl_spell_eff.ovl", ovl_start, ovl_end - ovl_start
