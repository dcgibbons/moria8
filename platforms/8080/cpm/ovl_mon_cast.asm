; ============================================================================
; platforms/8080/cpm/ovl_mon_cast.asm — Monster Spells & Breath Overlay
;
; Overlay ID: OVL_MON_CAST = 22 (DAT slot 27), loaded at OVL_WINDOW_BASE (0x5600)
; Jump table:
;   +0 : JP ovl_mon_cast_enter
;
; Pure Intel 8080 assembly (sjasmplus v1.24.0, pure 0xNN hex syntax, DEVICE NOSLOT64K).
; Cross-overlay calls only via tramp_* (calls tramp_mon_ext_acid_armour on acid breath,
; keeping live breath state on CPU stack across the trampoline reload).
; ============================================================================

    DEVICE NOSLOT64K

    INCLUDE "memory.inc"
    INCLUDE "defs.inc"
    INCLUDE "item_ids_z80.inc"
    DEFINE HUFF_CONSTS_ONLY 1
    INCLUDE "huff_ascii.inc"
    UNDEFINE HUFF_CONSTS_ONLY
    INCLUDE "main_exp.inc"

    ORG  OVL_WINDOW_BASE

ovl_start:
    JP   ovl_mon_cast_enter         ; +0

; ============================================================================
; +0: ovl_mon_cast_enter — Monster spellcasting (uniform pick + execution)
; ============================================================================
ovl_mon_cast_enter:
    ; Build choice table in line_buf[0..19] (max 20 entries; safe scratch before printing)
    LD   A, (zp_mon_type)
    LD   E, A
    LD   D, 0
    LD   HL, cr_spell_flags
    ADD  HL, DE
    LD   B, (HL)
    LD   HL, cr_spell_chance
    ADD  HL, DE
    LD   C, (HL)                ; C = chance/breath/hold
    LD   HL, cr_spell_flags2
    ADD  HL, DE
    LD   A, (HL)
    AND  0x1F
    LD   D, A                   ; D = spell_flags2 & 0x1F

    LD   HL, line_buf
    LD   E, 0                   ; count

    ; 1. cr_spell_flags bits 0..7 (tokens 1..8; Multi-Hued breath expands to 5 choices)
    LD   A, 1
.sf1_lp:
    PUSH AF
    LD   A, B
    AND  0x01
    JP   Z, .sf1_nx
    POP  AF
    PUSH AF
    CP   2                      ; bit 1 = MSF_BREATH
    JP   NZ, .sf1_add
    LD   A, C
    RRCA
    RRCA
    RRCA
    RRCA
    AND  0x07
    CP   MS_BREATH_ALL
    JP   NZ, .one_br
    ; Multi-Hued: push 5 breath choices (tokens 0x81..0x85)
    LD   A, 0x81
.mh_lp:
    LD   (HL), A
    INC  HL
    INC  E
    INC  A
    CP   0x86
    JP   C, .mh_lp
    JP   .sf1_nx
.one_br:
    OR   A
    JP   Z, .sf1_nx
    OR   0x80                   ; token 0x81..0x85
.sf1_add:
    LD   (HL), A                ; token 1..8 or 0x81..0x85
    INC  HL
    INC  E
.sf1_nx:
    LD   A, B
    OR   A
    RRA
    LD   B, A
    POP  AF
    INC  A
    CP   9
    JP   C, .sf1_lp

    ; 2. MS_HOLD (bit 7 of cr_spell_chance) -> token 9
    LD   A, C
    OR   A
    JP   P, .sf2_go
    LD   (HL), 9
    INC  HL
    INC  E

.sf2_go:
    ; 3. cr_spell_flags2 bits 0..4 -> tokens 10..14
    LD   A, 10
.sf2_lp:
    PUSH AF
    LD   A, D
    AND  0x01
    JP   Z, .sf2_nx
    POP  AF
    PUSH AF
    LD   (HL), A
    INC  HL
    INC  E
.sf2_nx:
    LD   A, D
    OR   A
    RRA
    LD   D, A
    POP  AF
    INC  A
    CP   15
    JP   C, .sf2_lp

    LD   A, E
    OR   A
    RET  Z                      ; no spells enabled

    CALL rng_range              ; 0..count-1
    LD   HL, line_buf
    CALL hl_add_a
    LD   A, (HL)                ; picked spell token

    ; Mark recall spell seen
    PUSH AF
    LD   B, MSF_BREATH
    OR   A
    JP   M, .mk_spl
    CP   9
    LD   B, 0x01
    JP   NC, .mk_spl
    LD   C, A
    LD   A, 0x80
.mk_sh:
    RLCA
    DEC  C
    JP   NZ, .mk_sh
    LD   B, A
.mk_spl:
    LD   A, (zp_mon_type)
    CALL recall_mark_spell_slot
    POP  AF

    JP   _mc_exec_spell

; ============================================================================
; Monster Spell & Breath Execution
; ============================================================================
_mc_exec_spell:
    OR   A
    JP   M, .breath
    CP   1
    JP   Z, .wound_light
    CP   2
    JP   Z, .do_breath_bad
    CP   3
    JP   Z, .summon_mon
    CP   4
    JP   Z, .tele_to
    CP   5
    JP   Z, .blind
    CP   6
    JP   Z, .confuse
    CP   7
    JP   Z, .wound_serious
    CP   8
    JP   Z, .fear
    CP   9
    JP   Z, .hold
    CP   10
    JP   Z, .blink
    CP   11
    JP   Z, .tele_self
    CP   12
    JP   Z, .summon_undead
    CP   13
    JP   Z, .slow
    CP   14
    JP   Z, .drain_mana
.do_breath_bad:
    RET

.breath:
    AND  0x07                   ; 1..5
    LD   C, A                   ; C = MS_BREATH_1..5
    PUSH BC
    ADD  A, HSTR_MM_BREATH_LIGHTNING - 1
    LD   B, A
    CALL _mc_print_mon_hstr
    POP  BC

    ; Fetch caster's 16-bit HP uncapped (monster_table[zp_mon_idx])
    PUSH BC
    LD   A, (zp_mon_idx)
    CALL monster_get_ptr
    POP  BC
    RET  C
    LD   DE, MX_HP_LO
    ADD  HL, DE
    CALL ld_hl_ind_hl           ; HL = monster HP (16-bit)

    ; Unresisted base_dmg = HP / (4 if lightning else 3)
    LD   A, C
    CP   MS_BREATH_LIGHTNING
    LD   B, 3
    JP   NZ, .br_div_base
    INC  B
.br_div_base:
    CALL _mc_div_hl_b

    ; Player resistance divisor -> B (Acid: 1,2,3,4; others: 1,3,9)
    LD   A, C
    CP   MS_BREATH_ACID
    JP   NZ, .br_not_acid

    ; Keep br_kind (C) and br_base (HL) on stack across OVL_MON_EXT trampoline reload!
    PUSH BC
    PUSH HL
    CALL tramp_mon_ext_acid_armour
    POP  DE                     ; DE = br_base (preserves CF)
    POP  BC                     ; C = br_kind (preserves CF)
    LD   B, 1
    JP   NC, .ba_res
    INC  B
.ba_res:
    EX   DE, HL                 ; HL = br_base, DE = dam
    LD   (_mc_br_base), HL
    EX   DE, HL                 ; HL = dam
    LD   A, C
    LD   (_mc_br_kind), A
    LD   A, (player_pflags)
    AND  PFLAG_RESIST_ACID
    JP   Z, .br_res_div
    INC  B
    INC  B
    JP   .br_res_div

.br_not_acid:
    LD   (_mc_br_base), HL
    LD   A, C
    LD   (_mc_br_kind), A
    PUSH HL
    LD   A, 1
    LD   B, C
    CALL element_resist_divisor
    POP  HL
    LD   B, A
.br_res_div:
    LD   A, B
    CP   1
    CALL NZ, _mc_div_hl_b

    LD   A, (_mc_br_kind)
    CP   MS_BREATH_GAS
    JP   NZ, .br_take_dmg

    ; Gas: poison += 12 + randint(max(1, dam)) saturated at 255
    PUSH HL
    LD   A, H
    OR   L
    JP   NZ, .bg_nz
    LD   HL, 1
.bg_nz:
    CALL _mc_rng16_hl
    LD   DE, 13
    ADD  HL, DE
    LD   A, H
    OR   A
    JP   NZ, .bg_max
    LD   A, L
    LD   HL, zp_eff_poison
    CALL _mc_add_sat_u8
    JP   .bg_dmg
.bg_max:
    LD   A, 0xFF
    LD   (zp_eff_poison), A
.bg_dmg:
    POP  HL
.br_take_dmg:
    CALL _mc_apply_damage
    RET  C                      ; Player died — stop before ball/pack damage
    CALL _mc_breath_ball
    JP   _mc_inven_damage

.wound_light:
    LD   B, HSTR_MM_CAST
    CALL _mc_print_mon_hstr
    CALL _mc_spell_save
    JP   NC, .resisted
    LD   B, 3
    LD   C, 8
    CALL roll_dice_bc
    JP   _mc_apply_damage

.wound_serious:
    LD   B, HSTR_MM_CAST
    CALL _mc_print_mon_hstr
    CALL _mc_spell_save
    JP   NC, .resisted
    LD   B, 8
    LD   C, 8
    CALL roll_dice_bc
    JP   _mc_apply_damage

.cast_resisted:
    LD   B, HSTR_MM_CAST
    CALL _mc_print_mon_hstr
.resisted:
    LD   A, HSTR_MM_RESIST
    JP   msg_print_huff

.unaffected_cast:
    LD   B, HSTR_MM_CAST
    CALL _mc_print_mon_hstr
    LD   A, HSTR_CHEST_UNAFFECTED
    JP   msg_print_huff

.blind:
    CALL _mc_spell_save
    JP   NC, .cast_resisted
    LD   B, HSTR_MM_BLIND
    CALL _mc_print_mon_hstr
    LD   HL, zp_eff_blind
    LD   A, (HL)
    OR   A
    JP   NZ, .s_bl_st
    LD   A, 3
    CALL rng_range
    ADD  A, 13                  ; 12 + randint(3) = 13..15
    LD   (HL), A
    JP   .s_bl_drt
.s_bl_st:
    LD   A, 6
    CALL _mc_add_sat_u8
.s_bl_drt:
    LD   HL, zp_dirty_count
    INC  (HL)
    LD   A, 1
    LD   (hal_layout_visibility_force_redraw), A
    RET

.confuse:
    CALL _mc_spell_save
    JP   NC, .cast_resisted
    LD   B, HSTR_MM_CONFUSE
    CALL _mc_print_mon_hstr
    LD   HL, zp_eff_confuse
.eff_3_5_2:
    LD   A, (HL)
    OR   A
    JP   NZ, .eff_step2
    LD   A, 5
    CALL rng_range
    ADD  A, 4                   ; 3 + randint(5) = 4..8
    LD   (HL), A
    RET
.eff_step2:
    LD   A, 2
    JP   _mc_add_sat_u8

.fear:
    LD   A, (zp_eff_hero)
    OR   A
    JP   NZ, .cast_resisted
    CALL _mc_spell_save
    JP   NC, .cast_resisted
    LD   B, HSTR_MAT_FEAR
    CALL _mc_print_mon_hstr
    LD   HL, eff_fear_timer
    JP   .eff_3_5_2

.hold:
    LD   A, (player_pflags)
    AND  PFLAG_FREE_ACT
    JP   NZ, .unaffected_cast
    CALL _mc_spell_save
    JP   NC, .cast_resisted
    LD   B, HSTR_MAT_PARALYZE
    CALL _mc_print_mon_hstr
    LD   HL, zp_eff_paralyze
    LD   A, (HL)
    OR   A
    JP   NZ, .eff_step2
    LD   A, 5
    CALL rng_range
    ADD  A, 5                   ; 4 + randint(5) = 5..9
    LD   (HL), A
    RET

.tele_to:
    LD   B, HSTR_MM_CAST
    CALL _mc_print_mon_hstr
    LD   A, (zp_mon_y)
    LD   B, A
    LD   A, (zp_mon_x)
    LD   C, A
    CALL find_adjacent_empty_tile ; CF=1, B=ny, C=nx
    RET  NC
    LD   A, C
    LD   (abi_player_x), A
    LD   (player_data + PL_MAP_X), A
    LD   A, B
    LD   (abi_player_y), A
    LD   (player_data + PL_MAP_Y), A
    CALL player_search_mode_off
    LD   HL, zp_disturb
    INC  (HL)
    CALL los_update_visibility
    LD   HL, zp_dirty_count
    INC  (HL)
    LD   A, 1
    LD   (hal_layout_visibility_force_redraw), A
    RET

.summon_mon:
    LD   B, HSTR_MM_SUMMON
    CALL _mc_print_mon_hstr
    LD   A, (zp_mon_count)
    CP   MAX_MONSTERS
    RET  NC
    LD   A, (abi_player_y)
    LD   B, A
    LD   A, (abi_player_x)
    LD   C, A
    CALL find_adjacent_empty_tile
    RET  NC
    PUSH BC
    CALL pick_summon_creature_type
    POP  BC
    CALL monster_spawn_awake
    RET  NC
    LD   HL, zp_dirty_count
    INC  (HL)
    RET

.summon_undead:
    LD   B, HSTR_MM_SUMMON
    CALL _mc_print_mon_hstr
    LD   A, (zp_mon_count)
    CP   MAX_MONSTERS
    RET  NC
    LD   A, (abi_player_y)
    LD   B, A
    LD   A, (abi_player_x)
    LD   C, A
    CALL find_adjacent_empty_tile
    RET  NC
    PUSH BC
    CALL pick_undead_creature_type
    POP  BC
    CALL monster_spawn_awake
    RET  NC
    LD   HL, zp_dirty_count
    INC  (HL)
    RET

.blink:
    LD   D, 10
    JP   _mc_blink_dist_d

.tele_self:
    LD   D, 60
    JP   _mc_blink_dist_d

.slow:
    LD   A, (player_pflags)
    AND  PFLAG_FREE_ACT
    JP   NZ, .unaffected_cast
    LD   B, HSTR_MM_CAST
    CALL _mc_print_mon_hstr
    CALL _mc_spell_save
    JP   NC, .resisted
    LD   HL, zp_eff_slow
    LD   A, (HL)
    OR   A
    JP   NZ, .slow_ext
    LD   A, 5
    CALL rng_range
    ADD  A, 4                   ; randint(5) + 3 = 4..8
    JP   .slow_add
.slow_ext:
    LD   A, 2
.slow_add:
    ADD  A, (HL)
    JP   C, .slow_clamp
    CP   128
    JP   C, .slw_st
.slow_clamp:
    LD   A, 127
.slw_st:
    LD   (HL), A
    LD   A, HSTR_EFF_HASTE_END
    JP   msg_print_huff

.drain_mana:
    LD   A, (player_data + PL_MANA)
    OR   A
    RET  Z
    LD   D, A                   ; current mana
    LD   A, (zp_mon_type)
    LD   HL, cr_level
    CALL hl_add_a
    LD   A, (HL)                ; A = cr_level
    OR   A
    JP   Z, .dm_r0
    CALL rng_range              ; 0..lev-1
.dm_r0:
    OR   A
    RRA
    ADC  A, 1                   ; floor((r + 1)/2) + 1
    CP   D
    JP   C, .dm_ok
    LD   A, D
.dm_ok:
    LD   B, A                   ; B = drained
    LD   A, D
    SUB  B
    LD   (player_data + PL_MANA), A
    LD   (abi_player_mp), A
    ; Heal caster 6 * r1, clamped to 0x7FFF
    LD   L, B
    LD   H, 0
    ADD  HL, HL
    LD   D, H
    LD   E, L
    ADD  HL, HL
    ADD  HL, DE                 ; 6 * B
    PUSH HL
    LD   A, (zp_mon_idx)
    CALL monster_get_ptr
    POP  DE
    JP   C, .dm_msg
    LD   BC, MX_HP_LO
    ADD  HL, BC
    LD   C, (HL)
    INC  HL
    LD   B, (HL)
    EX   DE, HL
    ADD  HL, BC
    LD   A, H
    OR   A
    JP   P, .dm_hp_ok
    LD   HL, 0x7FFF
.dm_hp_ok:
    EX   DE, HL
    LD   (HL), D
    DEC  HL
    LD   (HL), E
.dm_msg:
    LD   A, (zp_mon_type)
    CALL monster_get_name_ptr
    LD   DE, line_buf
    CALL _mc_fmt_the_name
    LD   HL, _mc_str_drains_mana
    CALL _mc_append_str
    XOR  A
    LD   (DE), A
    LD   HL, line_buf
    CALL msg_print_str
    JP   status_mark_dirty

_mc_spell_save:
    LD   A, (player_data + PL_WIS_CUR)
    CALL player_wis_save_adj
    LD   HL, abi_player_lvl
    ADD  A, (HL)
    JP   player_saving_throw

; ============================================================================
; Breath 5x5 Ball + Door/Floor/Pack Damage
; ============================================================================
_mc_mark_dirty:
    LD   HL, zp_dirty_count
    INC  (HL)
    LD   A, 1
    LD   (turn_scene_dirty), A
    RET

_mc_clear_door_state_at:
    LD   A, (door_state_count)
    OR   A
    RET  Z
    LD   E, 0
.lp:
    LD   HL, door_state_x
    LD   A, E
    CALL hl_add_a
    LD   A, (HL)
    CP   C
    JP   NZ, .nx
    LD   HL, door_state_y
    LD   A, E
    CALL hl_add_a
    LD   A, (HL)
    CP   B
    JP   Z, .del
.nx:
    INC  E
    LD   A, (door_state_count)
    CP   E
    JP   NZ, .lp
    RET
.del:
    LD   HL, door_state_count
    DEC  (HL)
    LD   A, (HL)
    CP   E
    RET  Z
    PUSH BC
    LD   C, A
    LD   B, 0
    LD   D, 0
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

; Flash '*' in reverse video at (B=y, C=x) if inside viewport. Preserves BC.
_mc_flash_bc:
    PUSH BC
    LD   A, B
    LD   HL, abi_view_y
    SUB  (HL)
    CP   VIEWPORT_H
    JP   NC, .done
    ADD  A, VIEWPORT_Y
    LD   B, A
    LD   A, C
    LD   HL, abi_view_x
    SUB  (HL)
    CP   VIEWPORT_W
    JP   NC, .done
    ADD  A, VIEWPORT_X
    LD   C, A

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
    ADD  HL, DE

    PUSH BC
    LD   DE, CPM_CHAR_SHADOW_BASE
    PUSH HL
    ADD  HL, DE
    LD   D, (HL)                ; saved char
    POP  HL
    LD   BC, CPM_COLOR_SHADOW_BASE
    ADD  HL, BC
    LD   A, (HL)
    AND  0x7F
    LD   E, A                   ; saved attr
    POP  BC
    PUSH BC
    PUSH DE
    XOR  CPM_ATTR_REVERSE
    LD   E, A
    LD   A, '*'
    CALL screen_put_char
    CALL screen_flush

    LD   B, 4
.w_o:
    LD   DE, 0x0400
.w_i:
    DEC  DE
    LD   A, D
    OR   E
    JP   NZ, .w_i
    DEC  B
    JP   NZ, .w_o

    POP  DE
    POP  BC
    LD   A, D
    CALL screen_put_char
    CALL screen_flush
.done:
    POP  BC
    RET

_mc_breath_ball:
    LD   A, 20
.lp:
    LD   (_mc_br_idx), A
    LD   E, A
    LD   D, 0
    LD   HL, _mc_ball_dx
    ADD  HL, DE
    LD   A, (abi_player_x)
    ADD  A, (HL)
    OR   A
    JP   Z, .next
    CP   MAP_COLS - 1
    JP   NC, .next
    LD   C, A

    LD   HL, _mc_ball_dy
    ADD  HL, DE
    LD   A, (abi_player_y)
    ADD  A, (HL)
    OR   A
    JP   Z, .next
    CP   MAP_ROWS - 1
    JP   NC, .next
    LD   B, A

    ; Non-center tiles check LOS from player
    LD   A, (_mc_br_idx)
    OR   A
    JP   Z, .tile
    LD   A, (abi_player_x)
    LD   E, A
    LD   A, (abi_player_y)
    LD   D, A
    CALL los_check
    JP   NC, .next

.tile:
    CALL map_get_tile
    JP   C, .next
    LD   E, A
    AND  TILE_TYPE_MASK
    CP   TILE_DOOR_OPEN
    JP   Z, .door
    CP   TILE_DOOR_CLOSED
    JP   Z, .door
    LD   A, E
    CALL tile_is_walkable_a
    JP   C, .open
.next:
    LD   A, (_mc_br_idx)
    DEC  A
    JP   P, .lp
    RET

.door:
    LD   A, (_mc_br_kind)
    CP   MS_BREATH_FIRE
    JP   Z, .destroy_door
    CP   MS_BREATH_ACID
    JP   Z, .destroy_door
    LD   A, E
    AND  TILE_TYPE_MASK
    CP   TILE_DOOR_OPEN
    JP   Z, .open
    JP   .next

.destroy_door:
    LD   A, E
    AND  TILE_FLAG_MASK             ; TILE_FLOOR == 0
    CALL map_set_tile
    CALL _mc_clear_door_state_at
    CALL _mc_mark_dirty

.open:
    CALL _mc_flash_bc

    ; Floor item destruction (Gas skips)
    LD   A, (_mc_br_kind)
    CP   MS_BREATH_GAS
    JP   Z, .chk_mon
    PUSH BC
    CALL floor_item_find_at
    POP  BC
    JP   NC, .chk_mon
    LD   (_mc_br_slot), A
    LD   E, A
    LD   D, 0
    LD   HL, fi_meta_hi
    ADD  HL, DE
    LD   A, (HL)
    PUSH BC
    LD   B, A
    LD   HL, fi_item_id
    ADD  HL, DE
    LD   A, (HL)
    CALL _mc_vuln_item
    POP  BC
    JP   NC, .chk_mon
    LD   A, (_mc_br_slot)
    CALL floor_item_remove
    CALL _mc_mark_dirty

.chk_mon:
    LD   A, (_mc_br_idx)
    OR   A
    JP   Z, .next                   ; Center tile holds player
    CALL monster_find_at
    JP   NC, .next
    LD   E, A
    LD   A, (zp_mon_idx)
    CP   E
    JP   Z, .next                   ; Breather self-immune
    LD   A, E
    LD   (_mc_br_slot), A
    INC  HL
    INC  HL
    LD   A, (HL)                    ; MX_TYPE
    LD   (_mc_br_type), A

    ; Distance damage = base / (dist + 1)
    LD   HL, (_mc_br_base)
    LD   A, (_mc_br_idx)
    CP   9
    LD   B, 2
    JP   C, .div_dist
    INC  B
.div_dist:
    CALL _mc_div_hl_b

    ; Scale by cr_cdefense (2x) or matching/all breather (/4)
    LD   A, (_mc_br_type)
    LD   E, A
    LD   D, 0
    LD   A, (_mc_br_kind)
    DEC  A
    PUSH HL
    LD   HL, _mc_cdef_mask
    CALL hl_add_a
    LD   B, (HL)
    LD   HL, cr_cdefense
    ADD  HL, DE
    LD   A, (HL)
    POP  HL
    AND  B
    JP   Z, .chk_br_res
    ADD  HL, HL
    JP   .apply_mon

.chk_br_res:
    PUSH HL
    LD   HL, cr_spell_flags
    ADD  HL, DE
    LD   A, (HL)
    AND  MSF_BREATH
    JP   Z, .no_res
    LD   HL, cr_spell_chance
    ADD  HL, DE
    LD   A, (HL)
    POP  HL
    RRCA
    RRCA
    RRCA
    RRCA
    AND  0x07
    LD   B, A
    LD   A, (_mc_br_kind)
    CP   B
    JP   Z, .div4
    LD   A, B
    CP   MS_BREATH_ALL
    JP   NZ, .apply_mon
.div4:
    CALL _mc_shr_hl
    CALL _mc_shr_hl
    JP   .apply_mon
.no_res:
    POP  HL

.apply_mon:
    PUSH HL
    LD   A, (_mc_br_slot)
    CALL monster_wake
    LD   A, (_mc_br_slot)
    CALL monster_get_ptr
    POP  DE                         ; DE = scaled damage
    JP   C, .mon_next
    INC  HL
    INC  HL
    INC  HL                         ; MX_HP_LO
    LD   A, (HL)
    SUB  E
    LD   (HL), A
    INC  HL
    LD   A, (HL)
    SBC  A, D
    LD   (HL), A
    JP   C, .kill
    OR   A
    JP   NZ, .mon_next
    DEC  HL
    LD   A, (HL)
    OR   A
    JP   NZ, .mon_next
.kill:
    LD   A, (_mc_br_slot)
    CALL monster_remove
    LD   A, (_mc_br_type)
    CALL monster_death_stage        ; no player XP on monster-vs-monster breath
    CALL _mc_mark_dirty
    LD   A, (_mc_br_type)
    CALL monster_is_balrog_slot
    JP   NZ, .mon_next
    LD   A, (abi_game_flags)
    AND  GAME_FLAG_WINNER
    JP   NZ, .mon_next
    LD   A, (abi_game_flags)
    OR   GAME_FLAG_WINNER
    LD   (abi_game_flags), A
    LD   (zp_game_flags), A
    LD   HL, _mc_str_victory
    CALL msg_print_str
    CALL sound_bell
.mon_next:
    JP   .next

; _mc_vuln_item — Input: A = item_id, B = ego/page byte. Uses (_mc_br_kind).
; Output: CF = 1 if vulnerable
_mc_vuln_item:
    CP   FI_EMPTY
    JP   Z, .no
    LD   D, A                       ; D = item_id
    LD   E, B                       ; E = ego/page
    LD   A, B
    AND  ITEM_PAGE_BIT
    LD   (item_cur_page), A
    LD   A, D
    CALL item_get_category_a        ; A = cat 0..20
    LD   C, A                       ; C = cat
    LD   HL, _mc_icat_mask
    CALL hl_add_a
    LD   A, (HL)
    OR   A
    JP   Z, .no
    JP   P, .chk_ego

    AND  0x7F
    PUSH AF                         ; save base mask on stack
    LD   A, C
    CP   ICAT_LIGHT
    JP   Z, .light
    CP   ICAT_WEAPON
    JP   Z, .weapon

    ; ARMOR (3), SHIELD (4), HELM (5), GLOVES (6)
    SUB  ICAT_ARMOR
    LD   C, A
    LD   B, 0
    LD   HL, _mc_mat_page
    ADD  HL, BC
    LD   A, E
    AND  ITEM_PAGE_BIT
    CP   (HL)
    JP   NZ, .mat_done
    LD   HL, _mc_mat_max
    ADD  HL, BC
    LD   A, (HL)
    CP   D
    JP   C, .mat_done
    POP  AF
    OR   0x08                       ; add Fire
    JP   .chk_ego
.mat_done:
    POP  AF
    JP   .chk_ego

.weapon:
    POP  AF
    LD   A, E
    AND  ITEM_PAGE_BIT
    JP   NZ, .no
    LD   A, D
    CP   ITEM_SLOT_BOLT + 1
    JP   NC, .no
    LD   A, 0x0A                    ; Acid | Fire
    JP   .chk_ego

.light:
    POP  AF
    LD   A, E
    AND  ITEM_PAGE_BIT
    JP   NZ, .no
    LD   A, D
    CP   ITEM_SLOT_WOODEN_TORCH
    JP   NZ, .chk_oil
    LD   A, 0x0A                    ; Acid | Fire
    JP   .chk_ego
.chk_oil:
    CP   ITEM_SLOT_FLASK_OF_OIL
    JP   NZ, .no
    LD   A, 0x0C                    ; Frost | Fire
    JP   .chk_ego

.no:
    OR   A
    RET

.chk_ego:
    LD   B, A                       ; B = elem mask
    LD   A, E
    AND  EGO_ID_MASK
    JP   Z, .test_elem
    CP   EGO_DEFENDER
    JP   Z, .no
    CP   EGO_RESIST
    JP   Z, .no
    CP   EGO_MAGI
    JP   NZ, .ego_single
    LD   A, B
    AND  0x01                       ; Magi protects Acid/Frost/Fire (not Lightning)
    LD   B, A
    JP   .test_elem
.ego_single:
    CP   EGO_RESIST_ACID
    JP   C, .test_elem
    CP   EGO_RESIST_LIGHT + 1
    JP   NC, .test_elem
    SUB  EGO_RESIST_ACID
    LD   HL, _mc_ego_imm_mask
    CALL hl_add_a
    LD   A, B
    AND  (HL)                       ; clear immune bit
    LD   B, A

.test_elem:
    LD   A, (_mc_br_kind)
    DEC  A
    LD   HL, _mc_elem_mask
    CALL hl_add_a
    LD   A, B
    AND  (HL)
    JP   Z, .no
    SCF
    RET

_mc_inven_damage:
    LD   A, (_mc_br_kind)
    DEC  A
    LD   HL, _mc_pack_pct
    CALL hl_add_a
    LD   A, (HL)
    OR   A
    RET  Z                          ; Gas: 0%

    ; Skip if player resists this element
    LD   B, A                       ; B = pct
    LD   A, (_mc_br_kind)
    CP   MS_BREATH_ACID
    JP   NZ, .chk_res
    LD   A, (player_pflags)
    AND  PFLAG_RESIST_ACID
    RET  NZ
    JP   .scan
.chk_res:
    PUSH BC
    LD   B, A
    LD   A, 1
    CALL element_resist_divisor
    POP  BC
    CP   1
    RET  NZ

.scan:
    LD   A, B
    LD   (_mc_br_type), A           ; pct
    XOR  A
    LD   (_mc_br_hit), A
    LD   A, MAX_INV_SLOTS - 1       ; Downward scan safe with inv_consume_one
.lp:
    LD   (_mc_br_slot), A
    LD   E, A
    LD   D, 0
    LD   HL, inv_ego
    ADD  HL, DE
    LD   B, (HL)
    LD   HL, inv_item_id
    ADD  HL, DE
    LD   A, (HL)
    CALL _mc_vuln_item
    JP   NC, .next
    LD   A, 100
    CALL rng_range
    LD   HL, _mc_br_type
    CP   (HL)
    JP   NC, .next
    LD   A, (_mc_br_slot)
    CALL inv_consume_one
    LD   A, 1
    LD   (_mc_br_hit), A
.next:
    LD   A, (_mc_br_slot)
    DEC  A
    JP   P, .lp

    LD   A, (_mc_br_hit)
    OR   A
    RET  Z
    LD   A, (_mc_br_kind)
    DEC  A
    ADD  A, A
    LD   HL, _mc_pack_msgs
    CALL hl_add_a
    CALL ld_hl_ind_hl
    JP   msg_print_str

; ============================================================================
; Local Shared Utilities (duplicated leaf helpers for overlay independence)
; ============================================================================
_mc_shr_hl:
    LD   A, H
    OR   A
    RRA
    LD   H, A
    LD   A, L
    RRA
    LD   L, A
    RET

_mc_rng16_hl:
    PUSH DE
    LD   D, H
    LD   E, L
    DEC  HL
    LD   A, 16
.mk_lp:
    LD   B, A
    LD   A, H
    OR   A
    LD   A, B
    JP   M, .mk_fill
    ADD  HL, HL
    DEC  A
    JP   NZ, .mk_lp
    LD   HL, 0
    POP  DE
    RET
.mk_fill:
    LD   HL, 0
.f_lp:
    ADD  HL, HL
    INC  HL
    DEC  A
    JP   NZ, .f_lp
    LD   B, H
    LD   C, L
.samp:
    CALL rng_next_u16
    LD   A, H
    AND  B
    LD   H, A
    LD   A, L
    AND  C
    LD   L, A
    CALL cmp_hl_de
    JP   NC, .samp
    POP  DE
    RET

_mc_move_caster_to_bc:
    PUSH BC
    LD   A, (zp_mon_y)
    LD   B, A
    LD   A, (zp_mon_x)
    LD   C, A
    CALL map_get_tile
    JP   C, .set_new
    AND  ~FLAG_OCCUPIED
    CALL map_set_tile
.set_new:
    POP  BC
    PUSH BC
    CALL map_get_tile
    JP   C, .pop_fail
    OR   FLAG_OCCUPIED
    CALL map_set_tile
    POP  BC
    LD   A, C
    LD   (zp_mon_x), A
    LD   A, B
    LD   (zp_mon_y), A
    LD   A, (zp_mon_flags)
    LD   E, A
    AND  MF_VISIBLE
    JP   Z, .clr_vis
    LD   HL, zp_disturb
    INC  (HL)
.clr_vis:
    LD   A, E
    AND  ~MF_VISIBLE
    LD   (zp_mon_flags), A

    LD   A, (zp_mon_idx)
    CALL monster_get_ptr
    JP   C, .dirty
    LD   (HL), C
    INC  HL
    LD   (HL), B
    LD   DE, MX_FLAGS - MX_Y
    ADD  HL, DE
    LD   A, (zp_mon_flags)
    LD   (HL), A
.dirty:
    LD   HL, zp_dirty_count
    INC  (HL)
    RET
.pop_fail:
    POP  BC
    RET

_mc_blink_dist_d:
    LD   E, 0
.lp:
    PUSH DE
    LD   A, D
    ADD  A, A
    INC  A
    CALL rng_range
    SUB  D
    LD   HL, zp_mon_x
    JP   C, .neg_x
    ADD  A, (HL)
    JP   C, .fail
    JP   .x_ok
.neg_x:
    CPL
    INC  A
    LD   B, A
    LD   A, (HL)
    SUB  B
    JP   C, .fail
.x_ok:
    LD   C, A
    OR   A
    JP   Z, .fail
    CP   MAP_COLS - 1
    JP   NC, .fail

    LD   A, D
    ADD  A, A
    INC  A
    CALL rng_range
    SUB  D
    LD   HL, zp_mon_y
    JP   C, .neg_y
    ADD  A, (HL)
    JP   C, .fail
    JP   .y_ok
.neg_y:
    CPL
    INC  A
    LD   B, A
    LD   A, (HL)
    SUB  B
    JP   C, .fail
.y_ok:
    LD   B, A
    OR   A
    JP   Z, .fail
    CP   MAP_ROWS - 1
    JP   NC, .fail

    LD   A, (abi_player_x)
    CP   C
    JP   NZ, .chk_t
    LD   A, (abi_player_y)
    CP   B
    JP   Z, .fail
.chk_t:
    CALL map_get_tile
    JP   C, .fail
    AND  (TILE_TYPE_MASK | FLAG_OCCUPIED)
    JP   NZ, .fail
    POP  DE
    JP   _mc_move_caster_to_bc
.fail:
    POP  DE
    INC  E
    LD   A, E
    CP   10
    JP   C, .lp
    LD   E, 0
    LD   A, D
    ADD  A, 5
    CP   100
    JP   NC, .fallback
    LD   D, A
    JP   .lp
.fallback:
    LD   HL, (abi_player_x)
    PUSH HL
    LD   HL, (zp_mon_x)
    LD   (abi_player_x), HL
    LD   A, MONS_MAX_SIGHT
    CALL find_random_floor
    POP  HL
    LD   (abi_player_x), HL
    RET  NC
    LD   A, C
    CP   L
    JP   NZ, .fb_go
    LD   A, B
    CP   H
    RET  Z
.fb_go:
    JP   _mc_move_caster_to_bc

_mc_apply_damage:
    LD   A, (eff_invuln_timer)
    OR   A
    RET  NZ
    LD   A, H
    OR   L
    RET  Z
    LD   A, (zp_mon_type)
    INC  A
    CALL turn_apply_one_damage
    RET  NC

    LD   A, (zp_mon_type)
    CALL recall_inc_deaths_slot
    LD   A, (zp_mon_type)
    CALL monster_get_name_ptr
    LD   DE, death_cause_buf
    LD   B, 31
.cp:
    LD   A, (HL)
    OR   A
    JP   Z, .cp_end
    LD   (DE), A
    INC  HL
    INC  DE
    DEC  B
    JP   NZ, .cp
.cp_end:
    XOR  A
    LD   (DE), A
    SCF
    RET

_mc_print_mon_hstr:
    PUSH BC
    LD   A, (zp_mon_type)
    CALL monster_get_name_ptr
    LD   DE, line_buf
    CALL _mc_fmt_the_name
    POP  AF
    CALL _mc_huff_append
    LD   HL, line_buf
    JP   msg_print_str

_mc_huff_append:
    CALL huff_decode_string
    LD   A, B
    ADD  A, E
    LD   E, A
    RET  NC
    INC  D
    RET

_mc_fmt_the_name:
    PUSH HL
    LD   HL, _mc_str_the
    CALL _mc_append_str
    POP  HL
_mc_append_str:
    LD   A, (HL)
    OR   A
    RET  Z
    LD   (DE), A
    INC  HL
    INC  DE
    JP   _mc_append_str

_mc_add_sat_u8:
    ADD  A, (HL)
    JP   NC, .ok
    LD   A, 0xFF
.ok:
    LD   (HL), A
    RET

_mc_div_hl_b:
    LD   A, B
    CP   2
    RET  C
    LD   E, 0
    PUSH BC
    LD   D, 24
    XOR  A
.lp:
    LD   C, A
    ADD  HL, HL
    LD   A, E
    RLA
    LD   E, A
    LD   A, C
    RLA
    JP   C, .sub
    CP   B
    JP   C, .nx
.sub:
    SUB  B
    INC  L
.nx:
    DEC  D
    JP   NZ, .lp
    POP  BC
    RET

; ============================================================================
; Local Data & Tables
; ============================================================================
_mc_ball_dx:
    DB   0x00
    DB   0xFF, 0x00, 0x01, 0xFF, 0x01, 0xFF, 0x00, 0x01
    DB   0xFF, 0x00, 0x01, 0xFE, 0x02, 0xFE, 0x02, 0xFE, 0x02, 0xFF, 0x00, 0x01
_mc_ball_dy:
    DB   0x00
    DB   0xFF, 0xFF, 0xFF, 0x00, 0x00, 0x01, 0x01, 0x01
    DB   0xFE, 0xFE, 0xFE, 0xFF, 0xFF, 0x00, 0x00, 0x01, 0x01, 0x02, 0x02, 0x02

_mc_cdef_mask:
    DB   CD_LIGHT, 0x00, CD_ACID, CD_FROST, CD_FIRE
_mc_elem_mask:
    DB   0x01, 0x00, 0x02, 0x04, 0x08
_mc_ego_imm_mask:
    DB   0xFD, 0xF7, 0xFB, 0xFE
_mc_mat_page:
    DB   ITEM_PAGE_FILTHY_RAGS, ITEM_PAGE_LARGE_SHIELD, ITEM_PAGE_HARD_LEATHER_CAP, ITEM_PAGE_LEATHER_GLOVES
_mc_mat_max:
    DB   ITEM_SLOT_FILTHY_RAGS, ITEM_SLOT_LARGE_SHIELD, ITEM_SLOT_HARD_LEATHER_CAP, ITEM_SLOT_LEATHER_GLOVES
_mc_icat_mask:
    DB   0x00, 0x00, 0x80, 0x82, 0x82, 0x82, 0x82, 0x0A, 0x80, 0x0A
    DB   0x0C, 0x0A, 0x01, 0x0A, 0x01, 0x0B, 0x00, 0x00, 0x00, 0x0A, 0x00
_mc_pack_pct:
    DB   3, 0, 2, 4, 2
_mc_pack_msgs:
    DW   _mc_str_pk_light, 0, _mc_str_pk_acid, _mc_str_pk_frost, _mc_str_pk_fire

_mc_str_the:          DB "The ", 0
_mc_str_drains_mana:  DB " drains mana!", 0
_mc_str_pk_light:     DB "There are sparks coming from your pack!", 0
_mc_str_pk_acid:      DB "There is an acrid smell coming from your pack!", 0
_mc_str_pk_frost:     DB "Something shatters inside your pack!", 0
_mc_str_pk_fire:      DB "There is smoke coming from your pack!", 0
_mc_str_victory:      DB "You have won! Shift+Q to claim victory.", 0

_mc_br_kind:          DB 0
_mc_br_idx:           DB 0
_mc_br_slot:          DB 0
_mc_br_type:          DB 0
_mc_br_hit:           DB 0
_mc_br_base:          DW 0

ovl_end:
    ASSERT_OVL_FIT ovl_start, ovl_end

    SAVEBIN "ovl_mon_cast.ovl", ovl_start, ovl_end - ovl_start
