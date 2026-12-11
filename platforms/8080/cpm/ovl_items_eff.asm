; ovl_items_eff.asm — Moria8 CP/M 8080 Scroll Effects Overlay.
; (OVL_ITEMS_EFF = 15, DAT slot 20)
;
; Pure Intel 8080 assembly (zero Z80-only instructions).
; Fixed vector jump table at OVL_WINDOW_BASE (0x5600):
;   +0: JP ovl_items_eff_scroll      (eff_arg0=id, eff_arg1=page)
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
    JP   ovl_items_eff_scroll       ; +0

; ============================================================================
; +0: ovl_items_eff_scroll — All 42 VMS Scrolls (Slots 95..136)
; ============================================================================
ovl_items_eff_scroll:
    LD   A, (eff_arg1)
    AND  ITEM_PAGE_BIT
    RET  NZ
    LD   A, (eff_arg0)
    SUB  ITEM_SLOT_SCROLL_OF_ENCHANT_WEAPON_TO_HIT
    RET  C
    CP   42
    RET  NC
    LD   HL, _ie_scroll_tbl
    JP   _ie_dispatch_hl_a

_ie_scroll_tbl:
    DW _s_ench_wpn_hit              ; 95  ENCHANT_WEAPON_TO_HIT
    DW _s_ench_wpn_dam              ; 96  ENCHANT_WEAPON_TO_DAM
    DW _s_ench_armor                ; 97  ENCHANT_ARMOR
    DW tramp_items_eff_identify     ; 98  IDENTIFY (OVL_ITEMS_EFF_B)
    DW _s_remove_curse              ; 99  REMOVE_CURSE
    DW _s_light                     ; 100 LIGHT
    DW _s_summon                    ; 101 SUMMON_MONSTER
    DW _s_phase_door                ; 102 PHASE_DOOR
    DW _s_teleport                  ; 103 TELEPORTATION
    DW _s_tele_level                ; 104 TELEPORT_LEVEL
    DW _s_mon_conf                  ; 105 MONSTER_CONFUSION
    DW _s_magic_map                 ; 106 MAGIC_MAPPING
    DW _s_sleep_adj                 ; 107 SLEEP_MONSTER
    DW _s_glyph                     ; 108 RUNE_OF_PROTECTION
    DW _s_det_treas                 ; 109 TREASURE_DETECTION
    DW _s_det_objs                  ; 110 OBJECT_DETECTION
    DW _s_det_traps                 ; 111 TRAP_DETECTION_L5
    DW _s_det_traps                 ; 112 TRAP_DETECTION_L12
    DW _s_det_doors                 ; 113 DOOR_STAIR_LOCATION_L5
    DW _s_det_doors                 ; 114 DOOR_STAIR_LOCATION_L15
    DW _s_mass_geno                 ; 115 MASS_GENOCIDE
    DW _s_det_invis                 ; 116 DETECT_INVISIBLE
    DW _s_aggravate                 ; 117 AGGRAVATE
    DW _s_trap_create               ; 118 TRAP_CREATION
    DW _s_dest_traps                ; 119 TRAP_DOOR_DESTRUCTION
    DW _s_door_create               ; 120 DOOR_CREATION
    DW _s_recharging                ; 121 RECHARGING
    DW _s_genocide                  ; 122 GENOCIDE
    DW _s_darkness                  ; 123 DARKNESS
    DW _s_prot_evil                 ; 124 PROTECT_FROM_EVIL
    DW _s_create_food               ; 125 CREATE_FOOD
    DW _s_dispel_undead             ; 126 DISPEL_UNDEAD
    DW _s_star_ench_wpn             ; 127 *ENCHANT WEAPON*
    DW _s_curse_wpn                 ; 128 CURSE_WEAPON
    DW _s_star_ench_arm             ; 129 *ENCHANT ARMOR*
    DW _s_curse_arm                 ; 130 CURSE_ARMOR
    DW _s_summon_und                ; 131 SUMMON_UNDEAD
    DW _s_blessing                  ; 132 BLESSING
    DW _s_holy_chant                ; 133 HOLY_CHANT
    DW _s_holy_prayer               ; 134 HOLY_PRAYER
    DW _s_word_recall               ; 135 WORD_OF_RECALL
    DW _s_destruction               ; 136 *DESTRUCTION*

; --- Scroll Handlers ---
_s_ench_wpn_hit:
    LD   HL, inv_to_hit + EQUIP_WEAPON
    JP   _s_ench_wpn_1
_s_ench_wpn_dam:
    LD   HL, inv_to_dam + EQUIP_WEAPON
_s_ench_wpn_1:
    LD   A, (inv_item_id + EQUIP_WEAPON)
    CP   EMPTY_SLOT
    JP   Z, _s_no_gear
    LD   A, (HL)
    CALL _ie_vms_ench_ok
    JP   NC, _s_wpn_glow
    INC  (HL)
    JP   _s_wpn_glow
_s_star_ench_wpn:
    LD   A, (inv_item_id + EQUIP_WEAPON)
    CP   EMPTY_SLOT
    JP   Z, _s_no_gear
    LD   HL, inv_flags + EQUIP_WEAPON
    LD   A, (HL)
    AND  (~IF_CURSED) & 0xFF        ; lift IF_CURSED
    LD   (HL), A
    LD   A, 2
    CALL rng_range
    INC  A
    LD   B, A                       ; 1..2 attempts
.sew_lp:
    PUSH BC
    LD   HL, inv_to_hit + EQUIP_WEAPON
    LD   A, (HL)
    CALL _ie_vms_ench_ok
    JP   NC, .sew_d
    INC  (HL)
.sew_d:
    LD   HL, inv_to_dam + EQUIP_WEAPON
    LD   A, (HL)
    CALL _ie_vms_ench_ok
    JP   NC, .sew_nx
    INC  (HL)
.sew_nx:
    POP  BC
    DEC  B
    JP   NZ, .sew_lp
_s_wpn_glow:
    LD   HL, inv_flags + EQUIP_WEAPON
    LD   A, (HL)
    AND  (~IF_CURSED) & 0xFF        ; lift IF_CURSED
    LD   (HL), A
    CALL tramp_modal_recalc_equipment
    LD   A, HSTR_PIQ_WPN_GLOW
    JP   msg_print_huff
_s_no_gear:
    LD   A, HSTR_PIQ_VIBRATION
    JP   msg_print_huff
_s_ench_fail:
    LD   A, HSTR_PIQ_ENCH_FAIL
    JP   msg_print_huff

_s_ench_armor:
    CALL _ie_pick_cursed_or_rand_armour
    JP   NC, _s_no_gear
    LD   E, A
    LD   D, 0
    LD   HL, inv_to_ac
    ADD  HL, DE
    LD   A, (HL)
    CALL _ie_vms_arm_ench_ok        ; VMS 1000-roll table
    JP   NC, _s_ench_fail
    INC  (HL)
    JP   _s_arm_glow
_s_star_ench_arm:
    CALL _ie_pick_cursed_or_rand_armour
    JP   NC, _s_no_gear
    LD   E, A
    LD   D, 0
    LD   HL, inv_flags
    ADD  HL, DE
    LD   A, (HL)
    AND  (~IF_CURSED) & 0xFF
    LD   (HL), A
    LD   A, 2
    CALL rng_range
    INC  A
    LD   B, A                       ; 1..2 attempts
    LD   HL, inv_to_ac
    ADD  HL, DE
.sea_lp:
    PUSH BC
    PUSH HL
    LD   A, (HL)
    CALL _ie_vms_ench_ok
    POP  HL
    JP   NC, .sea_nx
    INC  (HL)
.sea_nx:
    POP  BC
    DEC  B
    JP   NZ, .sea_lp
_s_arm_glow:
    LD   HL, inv_flags
    ADD  HL, DE
    LD   A, (HL)
    AND  (~IF_CURSED) & 0xFF
    LD   (HL), A
    CALL tramp_modal_recalc_equipment
    LD   A, HSTR_PIQ_ARM_GLOW
    JP   msg_print_huff

_s_remove_curse:
    LD   B, EQUIP_WEAPON
    LD   HL, inv_flags + EQUIP_WEAPON
.rc_lp:
    LD   A, (HL)
    AND  (~IF_CURSED) & 0xFF
    LD   (HL), A
    INC  HL
    INC  B
    LD   A, B
    CP   VISIBLE_EQUIP_END
    JP   C, .rc_lp
    CALL tramp_modal_recalc_equipment
    LD   A, HSTR_PIQ_CLEANSED
    JP   msg_print_huff

_s_curse_wpn:
    LD   A, (inv_item_id + EQUIP_WEAPON)
    CP   EMPTY_SLOT
    JP   Z, _s_no_gear
    LD   E, EQUIP_WEAPON
    LD   D, 0
    CALL _ie_curse_slot_de
    LD   A, 5
    CALL rng_range
    INC  A
    CALL neg_a
    LD   (inv_to_hit + EQUIP_WEAPON), A
    LD   A, 5
    CALL rng_range
    INC  A
    CALL neg_a
    LD   (inv_to_dam + EQUIP_WEAPON), A
    CALL tramp_modal_recalc_equipment
    LD   A, HSTR_PIQ_HUMMING
    JP   msg_print_huff

_s_curse_arm:
    CALL _ie_pick_worn_armour
    JP   NC, _s_no_gear
    LD   E, A
    LD   D, 0
    CALL _ie_curse_slot_de
    LD   A, 5
    CALL rng_range
    INC  A
    CALL neg_a
    LD   HL, inv_to_ac
    ADD  HL, DE
    LD   (HL), A
    CALL tramp_modal_recalc_equipment
    LD   A, HSTR_PIQ_HUMMING
    JP   msg_print_huff

_s_light:        LD A, 22 : JP tramp_spell_eff_area
_s_magic_map:    JP _ie_magic_map
_s_sleep_adj:    JP _ie_sleep_adj
_s_glyph:        LD A, 24 : JP tramp_spell_eff_area
_s_det_treas:    LD A, 18 : JP tramp_spell_eff_area
_s_det_objs:     JP _ie_det_objs
_s_det_traps:    JP _ie_det_traps
_s_det_doors:    JP _ie_det_doors
_s_mass_geno:    LD A, 15 : JP tramp_spell_eff_area
_s_dest_traps:   JP _ie_dest_traps
_s_genocide:     LD A, 14 : JP tramp_spell_eff_area
_s_destruction:  LD A, 12 : JP tramp_spell_eff_area
_s_dispel_undead:
    LD   A, 60
    LD   (eff_arg0), A
    LD   A, 2
    JP   tramp_spell_eff_area

_s_summon:
    LD   A, 3
    CALL rng_range
    INC  A
    LD   B, 0
    CALL tramp_items_eff_summon_many
    LD   A, HSTR_PIQ_AIR_CRACKLE
    JP   msg_print_huff
_s_summon_und:
    LD   A, 3
    CALL rng_range
    INC  A
    LD   B, 1
    CALL tramp_items_eff_summon_many
    LD   A, HSTR_PIQ_AIR_CRACKLE
    JP   msg_print_huff

_s_phase_door:
    LD   A, 10
    JP   _s_tp_msg
_s_teleport:
    XOR  A
_s_tp_msg:
    CALL tramp_items_eff_teleport
    LD   A, HSTR_PIQ_TELEPORT
    CALL msg_print_huff
    SCF
    RET

_s_tele_level:
    LD   A, 2
    CALL rng_range                  ; 0 or 1
    ADD  A, A                       ; 0 or 2
    LD   B, A
    LD   A, (abi_player_dlvl)
    LD   C, A                       ; C = old_dlvl
    ADD  A, B                       ; old_dlvl + 0 or +2
    DEC  A                          ; old_dlvl - 1 or +1
    JP   Z, .tl_floor               ; 0 (from dlvl 1) -> 1
    JP   P, .tl_chk_max             ; positive (1..127)
.tl_floor:
    LD   A, 1                       ; 0 or 0xFF (from Town dlvl 0) -> 1
.tl_chk_max:
    CP   100
    JP   C, .tl_dir
    LD   A, 99
.tl_dir:
    LD   B, 1                       ; 1 = ascended (or clamped 1->1 / 99->99)
    CP   C
    JP   C, .tl_store               ; shallower
    JP   Z, .tl_same                ; clamped same level (1->1 or 99->99)
    LD   B, 0                       ; 0 = descended
    LD   HL, player_data + PL_MAX_DLVL
    CP   (HL)
    JP   C, .tl_store
    LD   (HL), A
.tl_store:
    LD   (abi_player_dlvl), A
    LD   (player_data + PL_DLEVEL), A
.tl_dir_ret:
    LD   A, B
    LD   (level_entry_dir), A
    RET                             ; game_loop detects dlvl change & calls _gl_handle_dlvl_change ONCE
.tl_same:
    LD   A, 1
    LD   (level_force_regen), A
    JP   .tl_dir_ret

_s_mon_conf:
    LD   A, 1
    LD   (zp_confuse_melee), A
    LD   A, HSTR_PIQ_HANDS_GLOW
    JP   msg_print_huff

_s_det_invis:
    LD   HL, zp_eff_see_inv
    LD   A, 24
    LD   B, 25
    CALL _ie_add_timer
    CALL monster_update_visibility_all
    LD   A, HSTR_PIQ_EYES_TINGLE
    JP   msg_print_huff

_s_aggravate:
    CALL monster_aggravate_all
    LD   A, HSTR_PIQ_HUMMING
    JP   msg_print_huff

_s_trap_create:
    ; Scan 8 neighbors + player center, add hidden traps to trap_x/y/type table
    LD   D, 0                       ; dir index 0..8 (8 = center)
.tc_lp:
    LD   A, (trap_count)
    CP   MAX_TRAPS
    JP   NC, .tc_done
    LD   A, D
    CP   9
    JP   NC, .tc_done
    PUSH DE
    CALL _ie_neighbor_bc_d
    JP   C, .tc_next
    CALL map_get_tile
    JP   C, .tc_next
    AND  TILE_TYPE_MASK | FLAG_OCCUPIED | FLAG_HAS_ITEM
    JP   NZ, .tc_next
    CALL _ie_trap_at_bc
    JP   C, .tc_next
    LD   A, TRAP_TYPE_COUNT
    CALL rng_range
    PUSH AF
    LD   A, (trap_count)
    LD   L, A
    LD   H, 0
    PUSH HL
    LD   DE, trap_x
    ADD  HL, DE
    LD   (HL), C
    POP  HL
    PUSH HL
    LD   DE, trap_y
    ADD  HL, DE
    LD   (HL), B
    POP  HL
    LD   DE, trap_type
    ADD  HL, DE
    POP  AF
    LD   (HL), A
    LD   HL, trap_count
    INC  (HL)
.tc_next:
    POP  DE
    INC  D
    JP   .tc_lp
.tc_done:
    LD   A, HSTR_PIQ_AIR_CRACKLE
    JP   msg_print_huff

_s_door_create:
    LD   D, 0                       ; 0..7 adjacent only
.dc_lp:
    LD   A, D
    CP   8
    JP   NC, .dc_done
    PUSH DE
    CALL _ie_neighbor_bc_d
    JP   C, .dc_nx
    CALL map_get_tile
    JP   C, .dc_nx
    AND  TILE_TYPE_MASK | FLAG_OCCUPIED
    JP   NZ, .dc_nx
    PUSH BC
    CALL floor_item_find_at
    POP  BC
    JP   C, .dc_nx
    CALL _ie_trap_at_bc
    JP   C, .dc_nx
    CALL map_get_tile
    OR   TILE_DOOR_CLOSED | FLAG_VISITED
    CALL map_set_tile
.dc_nx:
    POP  DE
    INC  D
    JP   .dc_lp
.dc_done:
    CALL los_update_visibility
    LD   HL, zp_dirty_count
    INC  (HL)
    RET

_s_recharging:
    LD   A, PIW_FILTER_RECHARGE
    LD   B, 0
    LD   HL, 0x5600
    CALL tramp_item_mgt_select_inv
    RET  NC
    LD   E, A
    LD   D, 0                       ; DE = slot
    LD   HL, inv_p1
    ADD  HL, DE
    LD   C, (HL)                    ; C = cur charges
    ; threshold = (50 >> 3) + 2 = 8
    LD   A, C
    CP   8
    JP   C, .add_chg
.chk_blow:
    PUSH DE
    LD   A, 4
    CALL rng_range
    POP  DE
    OR   A
    JP   NZ, .add_chg
    LD   A, E
    CALL inv_remove_item
    CALL status_mark_dirty
    LD   HL, _ie_s_blow
    JP   msg_print_str
.add_chg:
    ; p1 += 2 + rng_range(50/8 + 1 = 7)
    LD   A, 7
    CALL rng_range
    ADD  A, 2
    LD   HL, inv_p1
    ADD  HL, DE
    ADD  A, (HL)
    JP   NC, .c_ok
    LD   A, 0xFF
.c_ok:
    LD   (HL), A
    CALL _ie_stage_inv_de
    XOR  A
    LD   (itemdesc_flags), A
    LD   HL, _ie_s_the_cap
    LD   DE, line_buf
    CALL _ie_strcpy
    CALL item_format_staged
    LD   HL, _ie_s_glow_br
    CALL _ie_strcpy
    LD   HL, line_buf
    JP   msg_print_str

_s_darkness:
    ; Clear room light if in a room, otherwise 3x3 (-1..+1) around player; keep FLAG_VISITED
    LD   A, (room_count)
    OR   A
    JP   Z, .dk_corr
    LD   B, A
    LD   E, 0
.dk_rm:
    LD   D, 0
    LD   HL, room_x
    ADD  HL, DE
    LD   A, (HL)
    DEC  A
    LD   C, A                       ; min_x = rx - 1
    LD   HL, abi_player_x
    CP   (HL)
    JP   Z, .dk_x0
    JP   NC, .dk_rnext
.dk_x0:
    LD   HL, room_w
    ADD  HL, DE
    LD   A, C
    INC  A
    ADD  A, (HL)                    ; max_x = rx + rw
    LD   HL, abi_player_x
    CP   (HL)
    JP   C, .dk_rnext
    LD   H, A                       ; H = max_x
    LD   HL, room_y
    ADD  HL, DE
    LD   A, (HL)
    DEC  A                          ; min_y = ry - 1
    LD   L, A
    LD   A, (abi_player_y)
    CP   L
    JP   C, .dk_rnext
    PUSH HL
    LD   HL, room_h
    ADD  HL, DE
    LD   A, (HL)
    POP  HL
    ADD  A, L
    INC  A                          ; max_y = ry + rh
    LD   HL, abi_player_y
    CP   (HL)
    JP   C, .dk_rnext
    ; In room E! Clear room_lit[E] and unlight room bounds
    LD   HL, room_lit
    ADD  HL, DE
    LD   (HL), 0
    LD   HL, room_x
    ADD  HL, DE
    LD   C, (HL)
    DEC  C
    LD   HL, room_w
    ADD  HL, DE
    LD   A, C
    INC  A
    ADD  A, (HL)
    LD   L, A                       ; L = max_x
    PUSH HL
    LD   HL, room_y
    ADD  HL, DE
    LD   B, (HL)
    DEC  B                          ; B = min_y
    LD   HL, room_h
    ADD  HL, DE
    LD   A, B
    INC  A
    ADD  A, (HL)
    LD   H, A                       ; H = max_y
    POP  DE                         ; E = max_x
    LD   D, C                       ; D = min_x
    JP   .dk_box
.dk_rnext:
    INC  E
    DEC  B
    JP   NZ, .dk_rm
.dk_corr:
    LD   A, (abi_player_x)
    DEC  A
    JP   NZ, .dx0
    INC  A
.dx0:
    LD   D, A
    LD   A, (abi_player_x)
    INC  A
    CP   MAP_COLS - 1
    JP   C, .dx1
    LD   A, MAP_COLS - 2
.dx1:
    LD   E, A
    LD   A, (abi_player_y)
    DEC  A
    JP   NZ, .dy0
    INC  A
.dy0:
    LD   B, A
    LD   A, (abi_player_y)
    INC  A
    CP   MAP_ROWS - 1
    JP   C, .dy1
    LD   A, MAP_ROWS - 2
.dy1:
    LD   H, A
.dk_box:
    ; Loop B = min_y..H, C = D..E clearing FLAG_LIT
    LD   C, D
.dk_col:
    PUSH BC
    PUSH DE
    PUSH HL
    CALL map_get_tile
    JP   C, .dsk
    AND  (~FLAG_LIT) & 0xFF
    CALL map_set_tile
.dsk:
    POP  HL
    POP  DE
    POP  BC
    LD   A, C
    CP   E
    JP   Z, .dk_row_done
    INC  C
    JP   .dk_col
.dk_row_done:
    LD   A, B
    CP   H
    JP   Z, .dk_done
    INC  B
    JP   .dk_box
.dk_done:
    CALL _ie_mark_vis_dirty
    LD   A, (zp_eff_blind)
    OR   A
    RET  NZ
    LD   A, 5
    CALL rng_range
    ADD  A, 2
    LD   (zp_eff_blind), A
    LD   A, HSTR_PIQ_CANT_SEE
    JP   msg_print_huff

_s_prot_evil:
    LD   A, (player_data + PL_LEVEL)
    LD   B, A
    ADD  A, A
    ADD  A, B                       ; 3 * level
    LD   B, A
    INC  B                          ; + 1
    LD   HL, zp_eff_protect
    LD   A, 25
    CALL _ie_add_timer
    LD   A, HSTR_PIQ_PROTECTED
    JP   msg_print_huff

_s_create_food:
    LD   A, (abi_player_y)
    LD   B, A
    LD   A, (abi_player_x)
    LD   C, A
    PUSH BC
    CALL floor_item_find_at
    CALL C, floor_item_remove
    POP  BC
    XOR  A
    LD   HL, fi_add_p1
    LD   D, 6
.zfood:
    LD   (HL), A
    INC  HL
    DEC  D
    JP   NZ, .zfood
    LD   A, ITEM_SLOT_RATION_OF_FOOD
    LD   (fi_add_id), A
    LD   A, 1
    LD   (fi_add_qty), A
    LD   A, C
    LD   (fi_add_x), A
    LD   A, B
    LD   (fi_add_y), A
    CALL floor_item_add
    RET  NC
    LD   HL, zp_dirty_count
    INC  (HL)
    LD   A, HSTR_PMU_CREATE_FOOD
    JP   msg_print_huff

_s_blessing:
    LD   A, 6  : LD B, 7  : JP _s_add_bless
_s_holy_chant:
    LD   A, 12 : LD B, 13
_s_add_bless:
    LD   HL, zp_eff_bless
    CALL _ie_add_timer
    CALL tramp_modal_recalc_equipment
    LD   A, HSTR_PIQ_HEROIC
    JP   msg_print_huff
_s_holy_prayer:
    LD   HL, zp_eff_bless
    LD   A, 24
    LD   B, 25
    CALL _ie_add_timer
    XOR  A
    LD   (eff_fear_timer), A
    LD   BC, 0x0404
    CALL roll_dice_bc
    CALL eff_heal
    LD   A, 7                       ; EFF_CURE_ALL
    CALL _ie_cure_timers
    CALL tramp_modal_recalc_equipment
    LD   A, HSTR_PIQ_VERY_GOOD
    JP   msg_print_huff

_s_word_recall:
    LD   A, 15
    CALL rng_range
    ADD  A, 15
    LD   (zp_eff_word_recall), A
    LD   A, HSTR_PIQ_AIR_CRACKLE
    JP   msg_print_huff

; ============================================================================
; Internal Helpers
; ============================================================================

_ie_dispatch_hl_a:
    ADD  A, A
    LD   E, A
    LD   D, 0
    ADD  HL, DE
    LD   E, (HL)
    INC  HL
    LD   D, (HL)
    EX   DE, HL
    JP   (HL)

_ie_vms_ench_ok:
    ; VMS enchant probability: <0 always, 0..9 rng(10)>=A, 10..14 rng(20)==0, >=15 fail
    OR   A
    JP   M, .yes
    CP   15
    JP   NC, .no
    CP   10
    JP   C, .lt10
    LD   A, 20
    CALL rng_range
    OR   A
    JP   Z, .yes
    JP   .no
.lt10:
    LD   B, A
    LD   A, 10
    CALL rng_range
    CP   B
    JP   C, .no
.yes:
    SCF
    RET
.no:
    OR   A
    RET

; VMS 1000-roll table for Scroll of Enchant Armor (+1..+9, +10+)
; Preserves DE (armor slot) across threshold lookup and roll loop.
_ie_vms_arm_ench_ok:
    OR   A
    JP   M, .yes
    OR   A
    JP   Z, .yes
    PUSH DE
    CP   10
    JP   C, .idx_ok
    LD   A, 10
.idx_ok:
    DEC  A
    ADD  A, A
    LD   E, A
    LD   D, 0
    PUSH HL
    LD   HL, _ie_ea_chance
    ADD  HL, DE
    LD   E, (HL)
    INC  HL
    LD   D, (HL)                    ; DE = threshold
    POP  HL
.rng1000:
    PUSH HL
    PUSH DE
    CALL rng_next_u16
    LD   A, H
    AND  0x03
    LD   H, A
    LD   DE, 1000
    CALL cmp_hl_de
    POP  DE
    JP   NC, .retry1000
    CALL cmp_hl_de                  ; DE = threshold, HL = roll 0..999; CF=1 if roll < threshold
    POP  HL
    POP  DE
    CCF
    RET
.yes:
    SCF
    RET
.retry1000:
    POP  HL
    JP   .rng1000

_ie_stage_inv_de:
    XOR  A
    LD   (itemdesc_qty), A
    LD   HL, inv_item_id
    ADD  HL, DE
    LD   A, (HL)
    LD   (itemdesc_item_id), A
    LD   HL, inv_p1
    ADD  HL, DE
    LD   A, (HL)
    LD   (itemdesc_p1), A
    LD   HL, inv_to_hit
    ADD  HL, DE
    LD   A, (HL)
    LD   (itemdesc_to_hit), A
    LD   HL, inv_to_dam
    ADD  HL, DE
    LD   A, (HL)
    LD   (itemdesc_to_dam), A
    LD   HL, inv_to_ac
    ADD  HL, DE
    LD   A, (HL)
    LD   (itemdesc_to_ac), A
    LD   HL, inv_flags
    ADD  HL, DE
    LD   A, (HL)
    LD   (itemdesc_flags), A
    LD   HL, inv_ego
    ADD  HL, DE
    LD   A, (HL)
    LD   (itemdesc_ego), A
    AND  ITEM_PAGE_BIT
    LD   (item_cur_page), A
    RET

_ie_s_the_cap:     DB "The ", 0
_ie_s_glow_br:     DB " glows briefly.", 0

_ie_ea_chance:
    DW 40, 100, 200, 400, 600, 700, 800, 900, 950, 995

_ie_cure_timers:
    LD   HL, zp_eff_poison
    LD   B, 3
.lp:
    RRCA
    JP   NC, .nx
    LD   C, A
    LD   A, (HL)
    CP   2
    JP   C, .nx_a
    LD   (HL), 1
.nx_a:
    LD   A, C
.nx:
    INC  HL
    DEC  B
    JP   NZ, .lp
    RET

; _ie_pick_cursed_or_rand_armour — First cursed worn armor slot if any, else random
_ie_pick_cursed_or_rand_armour:
    LD   B, 6
    LD   HL, _ie_arm_slots
.cs_lp:
    LD   E, (HL)
    LD   D, 0
    PUSH HL
    LD   HL, inv_item_id
    ADD  HL, DE
    LD   A, (HL)
    CP   EMPTY_SLOT
    JP   Z, .cs_nx
    LD   HL, inv_flags
    ADD  HL, DE
    LD   A, (HL)
    AND  IF_CURSED
    JP   Z, .cs_nx
    POP  HL
    LD   A, E
    SCF
    RET
.cs_nx:
    POP  HL
    INC  HL
    DEC  B
    JP   NZ, .cs_lp

_ie_pick_worn_armour:
    ; Collect worn slots among EQUIP_BODY..FEET, CLOAK and pick uniformly (rng_range(N))
    LD   B, 6
    LD   C, 0                       ; N = occupied count
    LD   HL, _ie_arm_slots
.scan:
    LD   E, (HL)
    LD   D, 0
    PUSH HL
    LD   HL, inv_item_id
    ADD  HL, DE
    LD   A, (HL)
    POP  HL
    CP   EMPTY_SLOT
    JP   Z, .scan_nx
    PUSH HL
    PUSH DE
    LD   E, C
    LD   D, 0
    LD   HL, bss_scratch
    ADD  HL, DE
    POP  DE
    LD   (HL), E
    POP  HL
    INC  C
.scan_nx:
    INC  HL
    DEC  B
    JP   NZ, .scan
    LD   A, C
    OR   A
    RET  Z                          ; CF = 0: no armor worn
    CALL rng_range                  ; A = 0..N-1
    LD   E, A
    LD   D, 0
    LD   HL, bss_scratch
    ADD  HL, DE
    LD   A, (HL)
    SCF
    RET
_ie_arm_slots:
    DB EQUIP_BODY, EQUIP_SHIELD, EQUIP_HEAD, EQUIP_HANDS, EQUIP_FEET, EQUIP_CLOAK

_ie_curse_slot_de:
    LD   HL, inv_flags
    ADD  HL, DE
    LD   A, (HL)
    OR   IF_CURSED
    LD   (HL), A
    LD   A, E
    CP   EQUIP_WEAPON
    JP   NZ, .clr
    LD   HL, inv_ego
    ADD  HL, DE
    LD   A, (HL)
    AND  ITEM_PAGE_BIT
    LD   (item_cur_page), A
    LD   HL, inv_item_id
    ADD  HL, DE
    LD   A, (HL)
    PUSH DE
    CALL item_get_category_a
    POP  DE
    CP   ICAT_DIGGING
    RET  Z
.clr:
    LD   HL, inv_p1
    ADD  HL, DE
    LD   (HL), 0
    LD   HL, inv_to_hit
    ADD  HL, DE
    LD   (HL), 0
    LD   HL, inv_to_dam
    ADD  HL, DE
    LD   (HL), 0
    LD   HL, inv_ego
    ADD  HL, DE
    LD   A, (HL)
    AND  ITEM_PAGE_BIT
    LD   (HL), A
    RET

; _ie_neighbor_bc_d — Neighbor D (0..7) or center (8) -> B=y, C=x, CF=1 if OOB
_ie_neighbor_bc_d:
    LD   A, D
    CP   8
    JP   NZ, .dir
    LD   A, (abi_player_y)
    LD   B, A
    LD   A, (abi_player_x)
    LD   C, A
    OR   A
    RET
.dir:
    LD   E, A
    LD   D, 0
    LD   HL, dir_dx
    ADD  HL, DE
    LD   A, (abi_player_x)
    ADD  A, (HL)
    LD   C, A
    LD   HL, dir_dy
    ADD  HL, DE
    LD   A, (abi_player_y)
    ADD  A, (HL)
    LD   B, A
    LD   A, C
    OR   A
    JP   Z, .oob
    CP   MAP_COLS - 1
    JP   NC, .oob
    LD   A, B
    OR   A
    JP   Z, .oob
    CP   MAP_ROWS - 1
    JP   NC, .oob
    OR   A
    RET
.oob:
    SCF
    RET

; _ie_trap_at_bc — CF=1 iff trap_x/y already contains (C=x, B=y); preserves B, C
_ie_trap_at_bc:
    LD   A, (trap_count)
    OR   A
    RET  Z
    LD   E, 0
.lp:
    LD   D, 0
    LD   HL, trap_x
    ADD  HL, DE
    LD   A, (HL)
    CP   C
    JP   NZ, .nx
    LD   HL, trap_y
    ADD  HL, DE
    LD   A, (HL)
    CP   B
    JP   NZ, .nx
    SCF
    RET
.nx:
    INC  E
    LD   A, (trap_count)
    CP   E
    JP   NZ, .lp
    OR   A
    RET

_ie_add_timer:
    CALL rng_range
    ADD  A, B
    JP   C, .sat
    ADD  A, (HL)
    JP   NC, .ok
.sat:
    LD   A, 0xFF
.ok:
    LD   (HL), A
    RET

_ie_strcpy:
    LD   A, (HL)
    LD   (DE), A
    OR   A
    RET  Z
    INC  HL
    INC  DE
    JP   _ie_strcpy

_ie_s_blow:         DB "There is a bright flash of light.", 0
_ie_s_magic_map:    DB "You feel your map grow clearer.", 0
_ie_s_treasure:     DB "You sense treasure nearby.", 0
_ie_s_doors_stairs: DB "You sense doors and stairs.", 0

_ie_mark_vis_dirty:
    LD   A, 1
    LD   (vis_room_revealed), A
    LD   HL, zp_dirty_count
    INC  (HL)
    RET

_ie_chest_disarm_slot_de:
    LD   HL, fi_p1
    ADD  HL, DE
    LD   A, (HL)
    AND  (0xFF ^ (CHEST_P1_TRAP_MASK | CHEST_P1_LOCKED))
    LD   (HL), A
    RET

_ie_map_dims:
    LD   A, (abi_player_dlvl)
    OR   A
    LD   C, TOWN_MAP_COLS
    LD   B, TOWN_MAP_ROWS
    RET  Z
    LD   C, MAP_COLS
    LD   B, MAP_ROWS
    RET

; Scroll of Magic Mapping: eff_reveal_floorplan + eff_find_doors + "You feel your map grow clearer."
_ie_magic_map:
    CALL _ie_map_dims               ; C=cols, B=rows
    LD   A, C
    LD   (bss_scratch + 0), A
    DEC  A
    LD   (bss_scratch + 2), A       ; cols - 1
    LD   A, B
    LD   (bss_scratch + 1), A
    DEC  A
    LD   (bss_scratch + 3), A       ; rows - 1
    LD   B, 0
.mm_y:
    LD   C, 0
.mm_x:
    CALL map_get_tile
    JP   C, .mm_nx
    LD   E, A
    AND  TILE_TYPE_MASK
    CP   TILE_SECRET
    JP   Z, .mm_sec
    CP   TILE_FLOOR
    JP   Z, .mm_vis
    CP   TILE_DOOR_OPEN
    JP   NC, .mm_vis
    LD   A, E
    AND  FLAG_LIT
    JP   Z, .mm_nx
.mm_vis:
    LD   A, E
    OR   FLAG_VISITED
    CALL map_set_tile
    JP   .mm_nx
.mm_sec:
    LD   A, B
    OR   A
    JP   Z, .mm_nx
    LD   HL, bss_scratch + 3
    CP   (HL)
    JP   NC, .mm_nx
    LD   A, C
    OR   A
    JP   Z, .mm_nx
    DEC  HL
    CP   (HL)
    JP   NC, .mm_nx
    LD   A, E
    AND  TILE_FLAG_MASK
    OR   TILE_DOOR_CLOSED | FLAG_VISITED
    CALL map_set_tile
.mm_nx:
    INC  C
    LD   A, (bss_scratch + 0)
    CP   C
    JP   NZ, .mm_x
    INC  B
    LD   A, (bss_scratch + 1)
    CP   B
    JP   NZ, .mm_y
    CALL _ie_mark_vis_dirty
    LD   HL, _ie_s_magic_map
    JP   msg_print_str

; Scroll of Object Detection: mark all floor items VISITED|LIT + "You sense treasure nearby."
_ie_det_objs:
    LD   E, 0
.do_lp:
    LD   D, 0
    LD   HL, fi_item_id
    ADD  HL, DE
    LD   A, (HL)
    CP   FI_EMPTY
    JP   Z, .do_nx
    PUSH DE
    LD   HL, fi_y
    ADD  HL, DE
    LD   B, (HL)
    LD   HL, fi_x
    ADD  HL, DE
    LD   C, (HL)
    CALL map_get_tile
    JP   C, .do_pop
    OR   FLAG_VISITED | FLAG_LIT
    CALL map_set_tile
.do_pop:
    POP  DE
.do_nx:
    INC  E
    LD   A, E
    CP   MAX_FLOOR_ITEMS
    JP   C, .do_lp
    CALL _ie_mark_vis_dirty
    LD   HL, _ie_s_treasure
    JP   msg_print_str

; Scroll of Trap Detection: mark floor traps LIT+VISITED, mark chest traps, report found/nothing
_ie_det_traps:
    XOR  A
    LD   (bss_scratch + 0), A       ; found count
    LD   A, (trap_count)
    OR   A
    JP   Z, .dt_chests
    LD   E, 0
.dt_tlp:
    LD   D, 0
    PUSH DE
    LD   HL, trap_y
    ADD  HL, DE
    LD   B, (HL)
    LD   HL, trap_x
    ADD  HL, DE
    LD   C, (HL)
    CALL map_get_tile
    JP   C, .dt_tpop
    AND  TILE_FLAG_MASK
    OR   TILE_TRAP | FLAG_VISITED | FLAG_LIT
    CALL map_set_tile
    LD   HL, bss_scratch + 0
    INC  (HL)
.dt_tpop:
    POP  DE
    INC  E
    LD   A, (trap_count)
    CP   E
    JP   NZ, .dt_tlp
.dt_chests:
    LD   E, 0
.dt_clp:
    LD   D, 0
    LD   HL, fi_item_id
    ADD  HL, DE
    LD   A, (HL)
    CP   FI_EMPTY
    JP   Z, .dt_cnx
    LD   HL, fi_meta_hi
    ADD  HL, DE
    LD   A, (HL)
    AND  ITEM_PAGE_BIT
    LD   (item_cur_page), A
    LD   HL, fi_item_id
    ADD  HL, DE
    LD   A, (HL)
    PUSH DE
    CALL item_get_category_a
    POP  DE
    CP   ICAT_CHEST
    JP   NZ, .dt_cnx
    LD   HL, fi_p1
    ADD  HL, DE
    LD   A, (HL)
    OR   A
    JP   M, .dt_cnx                 ; skip opened (bit 7)
    AND  CHEST_P1_TRAP_MASK
    JP   Z, .dt_cnx
    LD   A, (HL)
    OR   CHEST_P1_TRAP_FOUND
    LD   (HL), A
.dt_cnx:
    INC  E
    LD   A, E
    CP   MAX_FLOOR_ITEMS
    JP   C, .dt_clp
    CALL _ie_mark_vis_dirty
    LD   A, (bss_scratch + 0)
    OR   A
    LD   A, HSTR_DF_FOUND_TRAP
    JP   NZ, .dt_msg
    LD   A, HSTR_DF_FOUND_NOTHING
.dt_msg:
    JP   msg_print_huff

; Scroll of Door/Stair Location: secret->door+visited, doors->visited, stairs->visited+lit + msg
_ie_det_doors:
    CALL _ie_map_dims               ; C=cols, B=rows
    DEC  C
    LD   A, C
    LD   (bss_scratch + 0), A       ; cols - 1
    DEC  B
    LD   A, B
    LD   (bss_scratch + 1), A       ; rows - 1
    LD   B, 1
.dd_y:
    LD   A, (bss_scratch + 1)
    CP   B
    JP   Z, .dd_done
    JP   C, .dd_done
    LD   C, 1
.dd_x:
    LD   A, (bss_scratch + 0)
    CP   C
    JP   Z, .dd_ynx
    JP   C, .dd_ynx
    CALL map_get_tile
    JP   C, .dd_xnx
    LD   E, A
    AND  TILE_TYPE_MASK
    CP   TILE_SECRET
    JP   NZ, .dd_chk
    LD   A, E
    AND  TILE_FLAG_MASK
    OR   TILE_DOOR_CLOSED | FLAG_VISITED
    JP   .dd_set
.dd_chk:
    CP   TILE_STAIRS_UP
    JP   Z, .dd_lit
    CP   TILE_STAIRS_DN
    JP   NZ, .dd_xnx
.dd_lit:
    LD   A, E
    OR   FLAG_VISITED | FLAG_LIT
.dd_set:
    CALL map_set_tile
.dd_xnx:
    INC  C
    JP   .dd_x
.dd_ynx:
    INC  B
    JP   .dd_y
.dd_done:
    CALL _ie_mark_vis_dirty
    LD   HL, _ie_s_doors_stairs
    JP   msg_print_str

; Scroll Sleep Monster (adjacent Chebyshev dist <= 1)
_ie_sleep_adj:
    LD   C, 0
.sl_lp:
    LD   A, C
    CALL monster_get_ptr
    JP   C, .sl_done
    PUSH HL
    INC  HL
    INC  HL
    LD   E, (HL)                    ; E = MX_TYPE
    POP  HL
    LD   A, E
    CP   EMPTY_SLOT
    JP   Z, .sl_nx
    LD   A, E
    LD   (bss_scratch + 1), A
    LD   E, (HL)                    ; mx
    INC  HL
    LD   D, (HL)                    ; my
    LD   A, (abi_player_x)
    SUB  E
    JP   NC, .axp
    CALL neg_a
.axp:
    CP   2
    JP   NC, .sl_nx
    LD   A, (abi_player_y)
    SUB  D
    JP   NC, .ayp
    CALL neg_a
.ayp:
    CP   2
    JP   NC, .sl_nx
    LD   A, (bss_scratch + 1)
    LD   E, A
    LD   D, 0
    LD   HL, cr_cdefense
    ADD  HL, DE
    LD   A, (HL)
    AND  CD_NO_SLEEP
    JP   NZ, .sl_nx
    LD   A, 20
    CALL rng_range                  ; preserves BC
    ADD  A, 10
    PUSH BC
    LD   B, A
    LD   A, C
    CALL monster_apply_sleep
    POP  BC
.sl_nx:
    INC  C
    LD   A, C
    CP   MAX_MONSTERS
    JP   C, .sl_lp
.sl_done:
    LD   HL, zp_dirty_count
    INC  (HL)
    RET

; Scroll Trap/Door Destruction: 5x5 -> TILE_FLOOR, disarm traps/doors/chests
_ie_dest_traps:
    CALL _ie_map_dims               ; C=cols, B=rows
    DEC  C
    DEC  C
    LD   E, C                       ; E = max_x (cols - 2)
    DEC  B
    DEC  B
    LD   D, B                       ; D = max_y (rows - 2)
    LD   A, (abi_player_y)
    CP   3
    JP   NC, .y0_sub
    LD   A, 1
    JP   .y0_ok
.y0_sub:
    SUB  2
.y0_ok:
    LD   (bss_scratch + 2), A       ; y0
    LD   A, (abi_player_y)
    ADD  A, 2
    CP   D
    JP   C, .y1_ok
    LD   A, D
.y1_ok:
    LD   (bss_scratch + 3), A       ; y1
    LD   A, (abi_player_x)
    CP   3
    JP   NC, .x0_sub
    LD   A, 1
    JP   .x0_ok
.x0_sub:
    SUB  2
.x0_ok:
    LD   (bss_scratch + 0), A       ; x0
    LD   A, (abi_player_x)
    ADD  A, 2
    CP   E
    JP   C, .x1_ok
    LD   A, E
.x1_ok:
    LD   (bss_scratch + 1), A       ; x1

    LD   A, (bss_scratch + 2)
    LD   B, A
.d5_y:
    LD   A, (bss_scratch + 0)
    LD   C, A
.d5_x:
    CALL _ie_dest_tile_bc
    LD   HL, bss_scratch + 1
    LD   A, C
    CP   (HL)
    JP   NC, .d5_ynx
    INC  C
    JP   .d5_x
.d5_ynx:
    LD   HL, bss_scratch + 3
    LD   A, B
    CP   (HL)
    JP   NC, .d5_done
    INC  B
    JP   .d5_y
.d5_done:
    JP   _ie_mark_vis_dirty

; Clear traps, chests (if FLAG_HAS_ITEM), and closed/secret doors at (B=y, C=x). Preserves B, C.
_ie_dest_tile_bc:
    CALL _ie_remove_trap_bc         ; preserves B, C
    CALL map_get_tile
    RET  C
    LD   E, A
    AND  FLAG_HAS_ITEM
    JP   Z, .dtb_tile
    PUSH DE
    CALL _ie_disarm_chest_at
    POP  DE
.dtb_tile:
    LD   A, E
    AND  TILE_TYPE_MASK
    CP   TILE_TRAP
    JP   Z, .dtb_flr
    CP   TILE_DOOR_CLOSED
    JP   Z, .dtb_door
    CP   TILE_SECRET
    RET  NZ
.dtb_door:
    PUSH DE
    CALL _ie_clear_door_state_at    ; preserves B, C
    POP  DE
.dtb_flr:
    LD   A, E
    AND  TILE_FLAG_MASK
    OR   FLAG_VISITED
    JP   map_set_tile

_ie_remove_trap_bc:
    LD   A, (trap_count)
    OR   A
    RET  Z
    LD   E, 0
.lp:
    LD   D, 0
    LD   HL, trap_x
    ADD  HL, DE
    LD   A, (HL)
    CP   C
    JP   NZ, .nxt
    LD   HL, trap_y
    ADD  HL, DE
    LD   A, (HL)
    CP   B
    JP   Z, .del
.nxt:
    INC  E
    LD   A, (trap_count)
    CP   E
    JP   NZ, .lp
    RET
.del:
    LD   HL, trap_count
    DEC  (HL)
    LD   A, (HL)
    CP   E
    RET  Z
    PUSH BC
    LD   C, A
    LD   B, 0
    LD   HL, trap_x
    ADD  HL, BC
    LD   A, (HL)
    LD   HL, trap_x
    ADD  HL, DE
    LD   (HL), A
    LD   HL, trap_y
    ADD  HL, BC
    LD   A, (HL)
    LD   HL, trap_y
    ADD  HL, DE
    LD   (HL), A
    LD   HL, trap_type
    ADD  HL, BC
    LD   A, (HL)
    LD   HL, trap_type
    ADD  HL, DE
    LD   (HL), A
    POP  BC
    RET

_ie_clear_door_state_at:
    LD   A, (door_state_count)
    OR   A
    RET  Z
    LD   E, 0
.cds_lp:
    LD   D, 0
    LD   HL, door_state_x
    ADD  HL, DE
    LD   A, (HL)
    CP   C
    JP   NZ, .cds_nx
    LD   HL, door_state_y
    ADD  HL, DE
    LD   A, (HL)
    CP   B
    JP   Z, .cds_del
.cds_nx:
    INC  E
    LD   A, (door_state_count)
    CP   E
    JP   NZ, .cds_lp
    RET
.cds_del:
    LD   HL, door_state_count
    DEC  (HL)
    LD   A, (HL)
    CP   E
    RET  Z
    PUSH BC
    LD   C, A
    LD   B, 0
    LD   HL, door_state_x
    ADD  HL, BC
    LD   A, (HL)
    LD   HL, door_state_x
    ADD  HL, DE
    LD   (HL), A
    LD   HL, door_state_y
    ADD  HL, BC
    LD   A, (HL)
    LD   HL, door_state_y
    ADD  HL, DE
    LD   (HL), A
    LD   HL, door_state_val
    ADD  HL, BC
    LD   A, (HL)
    LD   HL, door_state_val
    ADD  HL, DE
    LD   (HL), A
    POP  BC
    RET

_ie_disarm_chest_at:
    LD   E, 0
.dca_lp:
    LD   D, 0
    LD   HL, fi_item_id
    ADD  HL, DE
    LD   A, (HL)
    CP   FI_EMPTY
    JP   Z, .dca_nx
    LD   HL, fi_x
    ADD  HL, DE
    LD   A, (HL)
    CP   C
    JP   NZ, .dca_nx
    LD   HL, fi_y
    ADD  HL, DE
    LD   A, (HL)
    CP   B
    JP   NZ, .dca_nx
    LD   HL, fi_meta_hi
    ADD  HL, DE
    LD   A, (HL)
    AND  ITEM_PAGE_BIT
    LD   (item_cur_page), A
    LD   HL, fi_item_id
    ADD  HL, DE
    LD   A, (HL)
    PUSH BC
    PUSH DE
    CALL item_get_category_a
    POP  DE
    POP  BC
    CP   ICAT_CHEST
    JP   NZ, .dca_nx
    PUSH BC
    CALL _ie_chest_disarm_slot_de
    POP  BC
    RET
.dca_nx:
    INC  E
    LD   A, E
    CP   MAX_FLOOR_ITEMS
    JP   C, .dca_lp
    RET

ovl_end:
    ASSERT_OVL_FIT ovl_start, ovl_end
    SAVEBIN "ovl_items_eff.ovl", ovl_start, ovl_end - ovl_start
