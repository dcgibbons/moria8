; ovl_items_eff_b.asm — Moria8 CP/M 8080 Wand/Staff Effects, Level Spawn,
; Identify, Teleport & Summon Overlay.
; (OVL_ITEMS_EFF_B = 25, DAT slot 30)
;
; Pure Intel 8080 assembly (zero Z80-only instructions).
; Fixed vector jump table at OVL_WINDOW_BASE (0x5600):
;   +0:  JP ovl_items_eff_b_wand        (eff_arg0=slot, eff_arg1=id, eff_arg2=dir)
;   +3:  JP ovl_items_eff_b_staff       (eff_arg0=slot, eff_arg1=id)
;   +6:  JP ovl_items_eff_b_spawn_level ()
;   +9:  JP ovl_items_eff_b_identify    () -> CF=1 identified, CF=0 cancel
;   +12: JP ovl_items_eff_b_teleport    (A=range: 10 phase door, 0 full random)
;   +15: JP ovl_items_eff_b_summon_many (A=count, B=0 summon / 1 undead)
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
    JP   ovl_items_eff_b_wand        ; +0
    JP   ovl_items_eff_b_staff       ; +3
    JP   ovl_items_eff_b_spawn_level ; +6
    JP   ovl_items_eff_b_identify    ; +9
    JP   ovl_items_eff_b_teleport    ; +12
    JP   ovl_items_eff_b_summon_many ; +15

; ============================================================================
; +0: ovl_items_eff_b_wand — All 24 VMS Wands (Slots 137..160)
; ============================================================================
ovl_items_eff_b_wand:
    LD   A, (eff_arg1)
    SUB  ITEM_SLOT_WAND_OF_LIGHT
    RET  C
    CP   24
    RET  NC
    ; Note proj_dir already set from eff_arg2 (or 0xFF if caller omitted dir)
_ieb_wand_idx:
    LD   HL, _ieb_wand_tbl
    JP   _ieb_dispatch_hl_a

_ieb_wand_tbl:
    DW _w_light                     ; 137 LIGHT
    DW _w_lightning                 ; 138 LIGHTNING
    DW _w_frost                     ; 139 FROST
    DW _w_fire_bolts                ; 140 FIRE_BOLTS (MON-031 6d8)
    DW _w_stone_mud                 ; 141 STONE_TO_MUD
    DW _w_poly                      ; 142 POLYMORPH
    DW _w_heal_mon                  ; 143 HEAL_MONSTER
    DW _w_haste_mon                 ; 144 HASTE_MONSTER
    DW _w_slow_mon                  ; 145 SLOW_MONSTER
    DW _w_confuse_mon               ; 146 CONFUSE_MONSTER
    DW _w_sleep_mon                 ; 147 SLEEP_MONSTER
    DW _w_drain_life                ; 148 DRAIN_LIFE (50 living-only)
    DW _w_dest_traps                ; 149 TRAP_DOOR_DESTRUCTION
    DW _w_magic_msl                 ; 150 MAGIC_MISSILE
    DW _w_wall_build                ; 151 WALL_BUILDING
    DW _w_clone_mon                 ; 152 CLONE_MONSTER (awake)
    DW _w_tele_away                 ; 153 TELEPORT_AWAY
    DW _w_disarm                    ; 154 DISARMING
    DW _w_lit_ball                  ; 155 LIGHTNING_BALLS
    DW _w_cold_ball                 ; 156 COLD_BALLS
    DW _w_fire_ball                 ; 157 FIRE_BALLS
    DW _w_stink_cloud               ; 158 STINKING_CLOUD
    DW _w_acid_ball                 ; 159 ACID_BALLS
    DW _w_wonder                    ; 160 WONDER

_w_magic_msl:   LD BC, (2 << 8) | 6  : LD D, ELEM_NONE      : JP _ieb_bolt
_w_lightning:
    LD   BC, (3 << 8) | 8
    LD   D, ELEM_LIGHTNING
    CALL _ieb_bolt
    LD   A, HSTR_PIW_WAND_BOLT
    JP   msg_print_huff
_w_frost:
    LD   BC, (4 << 8) | 8
    LD   D, ELEM_FROST
    CALL _ieb_bolt
    LD   A, HSTR_PIW_WAND_FROST
    JP   msg_print_huff
_w_fire_bolts:  LD BC, (6 << 8) | 8  : LD D, ELEM_FIRE      : JP _ieb_bolt
_ieb_bolt:
    LD   A, B
    LD   (eff_arg0), A
    LD   A, C
    LD   (eff_arg1), A
    LD   A, D
    LD   (eff_arg2), A
    XOR  A
    LD   (eff_arg3), A              ; bonus = 0 for wands (range is fixed 20 in bolt_core)
    JP   tramp_spell_eff_bolt

_w_stink_cloud:
    CALL _ieb_trace_mon
    JP   NC, .sc_miss
    CALL monster_get_ptr
    LD   DE, MX_CONFUSE
    ADD  HL, DE
    LD   (HL), 10
    LD   A, HSTR_PIW_WAND_CLOUD
    JP   msg_print_huff
.sc_miss:
    LD   A, HSTR_PIW_WAND_MISS
    JP   msg_print_huff

_w_lit_ball:    LD A, 24 : LD E, ELEM_LIGHTNING : JP _ieb_ball
_w_cold_ball:   LD A, 33 : LD E, ELEM_FROST     : JP _ieb_ball
_w_fire_ball:   LD A, 49 : LD E, ELEM_FIRE      : JP _ieb_ball
_w_acid_ball:   LD A, 40 : LD E, ELEM_ACID
_ieb_ball:
    LD   (eff_arg0), A
    LD   A, E
    LD   (eff_arg1), A
    XOR  A
    LD   (ball_harm), A
    JP   tramp_spell_eff_ball

_w_stone_mud:   LD A, 23 : JP tramp_spell_eff_area
_w_poly:        XOR A    : JP tramp_spell_eff_poly
_w_slow_mon:    LD A, 8  : JP tramp_spell_eff_area
_w_sleep_mon:
    CALL _ieb_trace_mon
    RET  NC
    LD   C, A                       ; C = monster slot
    CALL monster_get_ptr
    LD   DE, MX_TYPE
    ADD  HL, DE
    LD   E, (HL)
    LD   D, 0
    LD   HL, cr_cdefense
    ADD  HL, DE
    LD   A, (HL)
    AND  CD_NO_SLEEP
    RET  NZ
    LD   A, 20
    CALL rng_range
    ADD  A, 10
    LD   B, A
    LD   A, C
    CALL monster_apply_sleep
    LD   HL, zp_dirty_count
    INC  (HL)
    RET
_w_dest_traps:  JP _ieb_wand_dest_traps
_w_tele_away:   LD A, 10 : JP tramp_spell_eff_area

_w_confuse_mon:
    CALL _ieb_trace_mon
    RET  NC
    CALL monster_get_ptr
    PUSH HL
    LD   DE, MX_TYPE
    ADD  HL, DE
    LD   C, (HL)
    LD   B, 0
    LD   HL, cr_cdefense
    ADD  HL, BC
    LD   A, (HL)
    AND  CD_NO_SLEEP
    POP  HL
    JP   Z, .do_cm
    LD   A, HSTR_PIQ_NOTHING
    JP   msg_print_huff
.do_cm:
    PUSH HL
    LD   DE, MX_FLAGS
    ADD  HL, DE
    LD   A, (HL)
    OR   MF_CONFUSED
    LD   (HL), A
    POP  HL
    LD   DE, MX_CONFUSE
    ADD  HL, DE
    LD   A, 10
    CALL rng_range
    ADD  A, 10
    LD   (HL), A
    LD   A, HSTR_PIW_WAND_CLOUD
    JP   msg_print_huff

_w_light:
    LD   A, 22
    JP   tramp_spell_eff_area

_w_heal_mon:
    CALL _ieb_trace_mon
    RET  NC
    CALL monster_get_ptr
    LD   DE, MX_HP_LO
    ADD  HL, DE
    LD   B, 4
    LD   C, 6
    PUSH HL
    CALL roll_dice_bc               ; HL = 4d6
    EX   DE, HL
    POP  HL
    LD   A, (HL)
    ADD  A, E
    LD   (HL), A
    INC  HL
    LD   A, (HL)
    ADC  A, D
    JP   P, .hm_ok
    LD   A, 0x7F
.hm_ok:
    LD   (HL), A
    RET

_w_haste_mon:
    CALL _ieb_trace_mon
    RET  NC
_ieb_haste_slot_a:
    CALL monster_get_ptr
    LD   DE, MX_SPEED_CNT
    ADD  HL, DE
    LD   A, (HL)
    CP   2
    RET  Z                          ; cap at +2 (signed)
    INC  (HL)
    RET

_w_drain_life:
    CALL _ieb_trace_mon
    RET  NC
    LD   E, A
    CALL monster_get_ptr
    LD   BC, MX_TYPE
    ADD  HL, BC
    LD   C, (HL)
    LD   B, 0
    LD   HL, cr_mflags
    ADD  HL, BC
    LD   A, (HL)
    AND  CF_UNDEAD                  ; immune!
    RET  NZ
    LD   D, 50
    LD   A, E
    JP   _ieb_dmg_mon_a_d

_w_wall_build:
    ; Beam along proj_dir building TILE_WALL_H | FLAG_VISITED, skipping items, stopping at monster/wall
    LD   A, (abi_player_x)
    LD   (proj_x), A
    LD   A, (abi_player_y)
    LD   (proj_y), A
    LD   B, 20
.wb_lp:
    PUSH BC
    CALL _ieb_step_ray
    JP   C, .wb_pop
    LD   A, (proj_y)
    LD   B, A
    LD   A, (proj_x)
    LD   C, A
    CALL map_get_tile
    JP   C, .wb_pop
    CALL tile_is_walkable_a
    JP   NC, .wb_pop
    PUSH BC
    CALL monster_find_at
    POP  BC
    JP   C, .wb_pop
    PUSH BC
    CALL floor_item_find_at
    POP  BC
    JP   C, .wb_next                ; skip squares holding items
    CALL _ieb_remove_trap_bc
    CALL map_get_tile
    AND  TILE_FLAG_MASK
    OR   TILE_WALL_H | FLAG_VISITED
    CALL map_set_tile
.wb_next:
    POP  BC
    DEC  B
    JP   NZ, .wb_lp
    JP   .wb_done
.wb_pop:
    POP  BC
.wb_done:
    CALL los_update_visibility
    LD   HL, zp_dirty_count
    INC  (HL)
    RET

_w_clone_mon:
    CALL _ieb_trace_mon
    RET  NC
    CALL monster_get_ptr
    LD   DE, MX_TYPE
    ADD  HL, DE
    LD   A, (HL)
    LD   C, A
    LD   B, 0
    PUSH HL
    LD   HL, cr_level
    ADD  HL, BC
    LD   A, (HL)
    POP  HL
    CP   100                        ; win creatures never clone
    RET  NC
    LD   A, C
    PUSH AF                         ; save cr_type
    DEC  HL                         ; MX_Y
    LD   B, (HL)
    DEC  HL                         ; MX_X
    LD   C, (HL)
    CALL find_adjacent_empty_tile
    JP   NC, .no_sp
    POP  AF
    CALL monster_spawn_awake        ; MON-041 clone awake
    LD   HL, zp_dirty_count
    INC  (HL)
    RET
.no_sp:
    POP  AF
    RET

_w_disarm:
    ; Scan ray clearing TILE_TRAP & chest locks/traps along path
    LD   B, 20
    LD   A, (abi_player_x)
    LD   (proj_x), A
    LD   A, (abi_player_y)
    LD   (proj_y), A
.dl_lp:
    PUSH BC
    CALL _ieb_step_ray
    JP   C, .dl_pop_ret
    CALL map_get_tile
    JP   C, .dl_pop_ret
    LD   D, A
    CALL tile_is_walkable_a
    JP   NC, .dl_pop_ret
    PUSH DE
    CALL _ieb_remove_trap_bc
    POP  DE
    LD   A, D
    AND  TILE_TYPE_MASK
    CP   TILE_TRAP
    JP   NZ, .chk_chest
    LD   A, D
    AND  TILE_FLAG_MASK
    OR   FLAG_VISITED
    CALL map_set_tile
.chk_chest:
    CALL floor_item_find_at
    JP   NC, .dl_next
    LD   E, A
    LD   D, 0
    LD   HL, fi_meta_hi
    ADD  HL, DE
    LD   A, (HL)
    AND  ITEM_PAGE_BIT
    JP   NZ, .dl_next               ; all chests live on page 0
    LD   (item_cur_page), A         ; A = 0
    LD   HL, fi_item_id
    ADD  HL, DE
    LD   A, (HL)
    CALL item_get_category_a
    CP   ICAT_CHEST
    JP   NZ, .dl_next
    CALL _ieb_chest_disarm_slot_de
.dl_next:
    POP  BC
    DEC  B
    JP   NZ, .dl_lp
    JP   .dl_vis
.dl_pop_ret:
    POP  BC
.dl_vis:
    LD   HL, zp_dirty_count
    INC  (HL)
    RET

_w_wonder:
    LD   A, 13
    CALL rng_range
    CP   10
    JP   NC, .bolt
    LD   E, A
    LD   D, 0
    LD   HL, _ieb_wonder_slots
    ADD  HL, DE
    LD   A, (HL)
    SUB  ITEM_SLOT_WAND_OF_LIGHT
    JP   _ieb_wand_idx
.bolt:
    SUB  10
    LD   E, A
    LD   D, 0
    LD   HL, _ieb_wonder_dice
    ADD  HL, DE
    LD   B, (HL)
    LD   C, 8
    LD   HL, _ieb_wonder_elems
    ADD  HL, DE
    LD   D, (HL)
    JP   _ieb_bolt

_ieb_wonder_slots:
    DB ITEM_SLOT_WAND_OF_HEAL_MONSTER, ITEM_SLOT_WAND_OF_HASTE_MONSTER
    DB ITEM_SLOT_WAND_OF_CLONE_MONSTER, ITEM_SLOT_WAND_OF_MAGIC_MISSILE
    DB ITEM_SLOT_WAND_OF_CONFUSE_MONSTER, ITEM_SLOT_WAND_OF_SLEEP_MONSTER
    DB ITEM_SLOT_WAND_OF_TRAP_DOOR_DESTRUCTION, ITEM_SLOT_WAND_OF_POLYMORPH
    DB ITEM_SLOT_WAND_OF_DISARMING, ITEM_SLOT_WAND_OF_WALL_BUILDING
_ieb_wonder_dice:
    DB 3, 4, 6
_ieb_wonder_elems:
    DB ELEM_LIGHTNING, ELEM_FROST, ELEM_FIRE

; ============================================================================
; +3: ovl_items_eff_b_staff — All 25 VMS Staves (Slots 161..185)
; ============================================================================
ovl_items_eff_b_staff:
    LD   A, (eff_arg1)
    SUB  ITEM_SLOT_STAFF_OF_LIGHT
    RET  C
    CP   25
    RET  NC
    LD   HL, _ieb_staff_tbl
    JP   _ieb_dispatch_hl_a

_ieb_staff_tbl:
    DW _st_light                    ; 161 LIGHT
    DW _ieb_det_doors               ; 162 DOOR_STAIR_LOCATION
    DW _ieb_det_traps               ; 163 TRAP_LOCATION
    DW _st_det_treas                ; 164 TREASURE_LOCATION
    DW _st_det_objs                 ; 165 OBJECT_LOCATION
    DW _st_teleport                 ; 166 TELEPORTATION
    DW _st_quake                    ; 167 EARTHQUAKES
    DW _st_summon                   ; 168 SUMMONING_L10
    DW _st_summon                   ; 169 SUMMONING_L50
    DW _st_destruction              ; 170 DESTRUCTION
    DW _st_starlite                 ; 171 STARLITE
    DW _st_haste_mon                ; 172 HASTE_MONSTERS
    DW _st_slow_mon                 ; 173 SLOW_MONSTERS
    DW _st_sleep_all                ; 174 SLEEP_MONSTERS
    DW _st_cure_light               ; 175 CURE_LIGHT_WOUNDS
    DW _st_det_invis                ; 176 DETECT_INVISIBLE
    DW _st_speed                    ; 177 SPEED
    DW _st_slowness                 ; 178 SLOWNESS
    DW _st_mass_poly                ; 179 MASS_POLYMORPH
    DW _st_remove_curse             ; 180 REMOVE_CURSE
    DW _st_det_evil                 ; 181 DETECT_EVIL
    DW _st_curing                   ; 182 CURING
    DW _st_dispel_evil              ; 183 DISPEL_EVIL
    DW _st_darkness                 ; 184 DARKNESS_L50
    DW _st_darkness                 ; 185 DARKNESS_L5

_st_light:
_st_starlite:   LD A, 22 : JP tramp_spell_eff_area
_st_det_treas:  LD A, 18 : JP tramp_spell_eff_area
_st_destruction: LD A, 12 : JP tramp_spell_eff_area
_st_quake:      LD A, 13 : JP tramp_spell_eff_area
_st_sleep_all:  JP _ieb_sleep_all
_st_det_evil:   JP _ieb_st_det_evil
_st_det_objs:   LD A, 19 : JP tramp_spell_eff_area
_st_mass_poly:  LD A, 1  : JP tramp_spell_eff_poly

_st_teleport:
    XOR  A
    CALL _ieb_teleport
    LD   A, HSTR_PIQ_TELEPORT
    CALL msg_print_huff
    SCF
    RET

_st_det_invis:
    LD   HL, zp_eff_see_inv
    LD   A, 24
    LD   B, 25
    CALL _ieb_add_timer
    CALL monster_update_visibility_all
    LD   A, HSTR_PIQ_EYES_TINGLE
    JP   msg_print_huff

_st_remove_curse:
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

_st_dispel_evil:
    LD   A, (abi_player_lvl)
    LD   B, A
    ADD  A, B
    JP   NC, .de2
    LD   A, 255
    JP   .de3
.de2:
    ADD  A, B
    JP   NC, .de3
    LD   A, 255
.de3:
    LD   (eff_arg0), A
    LD   A, 1
    CALL tramp_spell_eff_area
    LD   A, (bss_scratch + 7)
    OR   A
    RET  NZ
    LD   A, HSTR_PIQ_NOTHING
    JP   msg_print_huff

_st_summon:
    LD   A, 4
    CALL rng_range
    INC  A
    LD   B, 0
    CALL _ieb_summon_many           ; 1d4 awake MON-040/041
    LD   A, HSTR_PIQ_AIR_CRACKLE
    JP   msg_print_huff

_st_haste_mon:
    LD   B, 0
.lp:
    LD   A, B
    CALL monster_get_ptr
    LD   DE, MX_TYPE
    ADD  HL, DE
    LD   A, (HL)
    CP   EMPTY_SLOT
    JP   Z, .nx
    LD   DE, MX_FLAGS - MX_TYPE
    ADD  HL, DE
    LD   A, (HL)
    AND  MF_VISIBLE                 ; MF_VISIBLE only
    JP   Z, .nx
    LD   A, B
    CALL _ieb_haste_slot_a
.nx:
    INC  B
    LD   A, B
    CP   MAX_MONSTERS
    JP   C, .lp
    RET

_st_slow_mon:
    LD   B, 0
.lp:
    LD   A, B
    CALL monster_get_ptr
    LD   DE, MX_TYPE
    ADD  HL, DE
    LD   A, (HL)
    CP   EMPTY_SLOT
    JP   Z, .nx
    LD   DE, MX_FLAGS - MX_TYPE
    ADD  HL, DE
    LD   A, (HL)
    AND  MF_VISIBLE                 ; MF_VISIBLE only
    JP   Z, .nx
    LD   DE, MX_SPEED_CNT - MX_FLAGS
    ADD  HL, DE
    LD   A, (HL)
    CP   -2 & 0xFF
    JP   Z, .nx                     ; cap at -2 (signed)
    DEC  (HL)
.nx:
    INC  B
    LD   A, B
    CP   MAX_MONSTERS
    JP   C, .lp
    RET

_st_cure_light:
    LD   BC, 0x0108
    CALL roll_dice_bc
    INC  A                          ; 1d8 + 1
    LD   B, A
    LD   HL, (player_data + PL_MHP_LO)
    EX   DE, HL
    LD   HL, (player_data + PL_HP_LO)
    CALL cmp_hl_de
    RET  NC
    LD   L, B
    LD   H, 0
    PUSH BC
    CALL eff_heal
    POP  AF
    CP   5
    LD   B, HSTR_PIQ_LITTLE_BETTER
    JP   C, .cl_msg
    CP   15
    LD   B, HSTR_EFF_POISON_END
    JP   C, .cl_msg
    CP   35
    LD   B, HSTR_PIQ_MUCH_BETTER
    JP   C, .cl_msg
    LD   B, HSTR_PIQ_VERY_GOOD
.cl_msg:
    LD   A, B
    JP   msg_print_huff

_st_speed:
    LD   A, 30
    CALL rng_range
    ADD  A, 16
    LD   HL, zp_eff_speed
    LD   E, HSTR_PIQ_SPEED
    JP   _st_add_u7_msg

_st_slowness:
    LD   A, 16
    CALL rng_range
    ADD  A, 15
    LD   HL, zp_eff_slow
    LD   E, HSTR_PIQ_DIZZY
_st_add_u7_msg:
    ADD  A, (HL)
    JP   C, .cap
    CP   128
    JP   C, .ok
.cap:
    LD   A, 127                     ; clamp 0..127
.ok:
    LD   (HL), A
    LD   A, E
    JP   msg_print_huff

_st_curing:
    LD   A, 7
    CALL _ieb_cure_timers
    LD   A, HSTR_PIQ_MIND_CLEAR
    JP   msg_print_huff

_st_darkness:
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
    CALL _ieb_mark_vis_dirty
    LD   A, (zp_eff_blind)
    OR   A
    RET  NZ
    LD   A, 5
    CALL rng_range
    ADD  A, 2
    LD   (zp_eff_blind), A
    LD   A, HSTR_PIQ_CANT_SEE
    JP   msg_print_huff

; ============================================================================
; +6: ovl_items_eff_b_spawn_level — Populate Dungeon Floor Gold, Items & Chests
; ============================================================================
ovl_items_eff_b_spawn_level:
    LD   A, (abi_player_dlvl)
    OR   A
    RET  Z                          ; town spawns no dungeon loot

    ; 1. Gold piles: min(16, 2 + rng(3) + dlvl / 2)
    LD   B, A                       ; B = dlvl
    LD   A, 3
    CALL rng_range
    ADD  A, 2
    LD   D, A
    LD   A, B
    OR   A
    RRA
    ADD  A, D
    CP   17
    JP   C, .gcnt_ok
    LD   A, 16
.gcnt_ok:
    LD   B, A
.gold_lp:
    PUSH BC
    XOR  A
    LD   HL, fi_add_p1
    LD   D, 6
.zg:
    LD   (HL), A
    INC  HL
    DEC  D
    JP   NZ, .zg
    LD   A, ITEM_SLOT_GOLD_LARGE + 1
    CALL rng_range
    LD   (fi_add_id), A
    ; Value = rng_u16(dlvl * 10) + 5
    LD   A, (abi_player_dlvl)
    LD   E, A
    LD   D, 0
    LD   A, 10
    CALL mul_de_a                   ; HL = dlvl * 10 (<= 990)
    CALL _ieb_rng_u16
    LD   DE, 5
    ADD  HL, DE
    LD   A, L
    LD   (fi_add_qty), A
    LD   A, H
    LD   (fi_add_qty_hi), A
    XOR  A
    CALL find_random_floor
    JP   NC, .gnext
    LD   A, C
    LD   (fi_add_x), A
    LD   A, B
    LD   (fi_add_y), A
    CALL floor_item_add
.gnext:
    POP  BC
    DEC  B
    JP   NZ, .gold_lp

    ; 2. Objects & chests: min(8, 1 + rng(2) + dlvl / 3)
    LD   A, (abi_player_dlvl)
    LD   L, A
    LD   H, 0
    LD   C, 3
    CALL div_hl_c                   ; L = dlvl / 3
    LD   A, 2
    CALL rng_range
    INC  A
    ADD  A, L
    CP   9
    JP   C, .ocnt_ok
    LD   A, 8
.ocnt_ok:
    LD   B, A
.obj_lp:
    PUSH BC
    CALL tramp_chest_pick_item
    CALL tramp_item_mgt_roll_enchant
    ; Ammo stack = 7d6 (7..42)
    LD   A, (fi_add_ego)
    AND  ITEM_PAGE_BIT
    LD   (item_cur_page), A
    LD   A, (fi_add_id)
    CALL icat_select_id
    JP   C, .place_obj
    CALL icat_get_level_missile
    LD   A, B
    OR   A
    JP   P, .place_obj
    LD   B, 7
    LD   C, 6
    CALL roll_dice_bc
    LD   A, L
    LD   (fi_add_qty), A
.place_obj:
    XOR  A
    CALL find_random_floor
    JP   NC, .onext
    LD   A, C
    LD   (fi_add_x), A
    LD   A, B
    LD   (fi_add_y), A
    CALL floor_item_add
.onext:
    POP  BC
    DEC  B
    JP   NZ, .obj_lp

    ; 3. Phase 3: Treasure Room / Vault / Nest Gold (dlvl >= 3)
    LD   A, (abi_player_dlvl)
    CP   3
    JP   C, .spawn_done

    LD   A, RT_VAULT
    CALL _ieb_find_special_room
    JP   NC, .chk_nest
    ; Vault: room E, dlvl + 8, 4..8 items
    LD   D, E                       ; D = room idx
    LD   A, (abi_player_dlvl)
    ADD  A, 8
    LD   E, A                       ; E = boosted dlvl
    LD   A, 5
    CALL rng_range
    ADD  A, 4
    LD   B, A
    JP   .treasure_lp

.chk_nest:
    CALL _ieb_spawn_nest_gold
    LD   A, (room_count)
    OR   A
    JP   Z, .spawn_done
    CALL rng_range
    LD   D, A                       ; D = random room idx
    LD   A, (abi_player_dlvl)
    ADD  A, 5
    LD   E, A                       ; E = dlvl + 5
    LD   A, 3
    CALL rng_range
    ADD  A, 2
    LD   B, A

.treasure_lp:
    ; B = count, D = room_idx, E = treasure_dlvl
    PUSH BC
    PUSH DE
    LD   A, D
    CALL _ieb_random_floor_in_room  ; CF=1 if TILE_FLOOR: B=y, C=x
    JP   NC, .t_next
    LD   A, C
    LD   (fi_add_x), A
    LD   A, B
    LD   (fi_add_y), A
    POP  DE
    PUSH DE
    LD   A, (abi_player_dlvl)
    PUSH AF
    LD   A, E
    LD   (abi_player_dlvl), A
    CALL tramp_chest_pick_item
    CALL tramp_item_mgt_roll_enchant
    POP  AF
    LD   (abi_player_dlvl), A
    LD   A, 1
    LD   (fi_add_qty), A
    CALL floor_item_add
.t_next:
    POP  DE
    POP  BC
    DEC  B
    JP   NZ, .treasure_lp

.spawn_done:
    LD   HL, zp_dirty_count
    INC  (HL)
    RET

; _ieb_rng_u16 — Uniform [0, HL-1] from HL (returns 0 if HL <= 1). Clobbers: AF, BC, DE
_ieb_rng_u16:
    LD   A, H
    OR   L
    RET  Z
    EX   DE, HL                     ; DE = N
.rej:
    CALL rng_next_u16
    LD   A, H
    AND  0x03                       ; 10-bit mask (< 1024; covers max 990)
    LD   H, A
    CALL cmp_hl_de
    JP   NC, .rej
    RET

; _ieb_find_special_room — A = RT_*. Output: CF=1, E = room_idx; CF=0 none
_ieb_find_special_room:
    LD   B, A
    LD   A, (room_count)
    OR   A
    RET  Z
    LD   C, A
    LD   E, 0
    LD   HL, room_type
.lp:
    LD   A, (HL)
    CP   B
    JP   Z, .hit
    INC  HL
    INC  E
    DEC  C
    JP   NZ, .lp
    OR   A
    RET
.hit:
    SCF
    RET

; _ieb_random_floor_in_room — A = room_idx. Output: CF=1 if TILE_FLOOR: B=y, C=x
_ieb_random_floor_in_room:
    LD   E, A
    LD   D, 0
    PUSH DE
    LD   HL, room_w
    ADD  HL, DE
    LD   A, (HL)
    CALL rng_range
    POP  DE
    PUSH DE
    LD   HL, room_x
    ADD  HL, DE
    ADD  A, (HL)
    LD   C, A                       ; C = x
    POP  DE
    PUSH DE
    PUSH BC
    LD   HL, room_h
    ADD  HL, DE
    LD   A, (HL)
    CALL rng_range
    POP  BC
    POP  DE
    LD   HL, room_y
    ADD  HL, DE
    ADD  A, (HL)
    LD   B, A                       ; B = y
    PUSH BC
    CALL map_get_tile
    POP  BC
    AND  TILE_TYPE_MASK
    CP   TILE_FLOOR
    JP   Z, .ok
    OR   A
    RET
.ok:
    SCF
    RET

; _ieb_spawn_nest_gold — Spawn 2..4 gold piles in RT_NEST (ID=0, qty=rng_range_16(dlvl*10)+5)
_ieb_spawn_nest_gold:
    LD   A, RT_NEST
    CALL _ieb_find_special_room
    RET  NC
    LD   D, E                       ; D = nest room idx
    LD   A, 3
    CALL rng_range
    ADD  A, 2
    LD   B, A
.lp:
    PUSH BC
    PUSH DE
    XOR  A
    LD   HL, fi_add_p1
    LD   C, 6
.z:
    LD   (HL), A
    INC  HL
    DEC  C
    JP   NZ, .z
    POP  DE
    PUSH DE
    LD   A, D
    CALL _ieb_random_floor_in_room
    JP   NC, .next
    LD   A, C
    LD   (fi_add_x), A
    LD   A, B
    LD   (fi_add_y), A
    XOR  A
    LD   (fi_add_id), A             ; ITEM_SLOT_GOLD_SMALL
    LD   A, (abi_player_dlvl)
    LD   E, A
    LD   D, 0
    LD   A, 10
    CALL mul_de_a                   ; HL = dlvl * 10
    CALL _mc_rng_range_16           ; HL = [0, dlvl*10 - 1]
    LD   DE, 5
    ADD  HL, DE                     ; HL = [5, dlvl*10 + 4]
    LD   A, L
    LD   (fi_add_qty), A
    LD   A, H
    LD   (fi_add_qty_hi), A
    CALL floor_item_add
.next:
    POP  DE
    POP  BC
    DEC  B
    JP   NZ, .lp
    RET

; ============================================================================
; +9: ovl_items_eff_b_identify — Interactive Identify -> IF_IDENTIFIED & id_mark_known
; ============================================================================
ovl_items_eff_b_identify:
    LD   A, PIW_FILTER_IDENTIFY
    LD   B, HSTR_PIQ_IDENTIFY_PROMPT
    LD   HL, 0
    CALL tramp_item_mgt_select_inv  ; CF=1, A=slot, C=item_id
    RET  NC

    LD   E, A
    LD   D, 0                       ; DE = slot
    LD   HL, inv_flags
    ADD  HL, DE
    LD   A, (HL)
    AND  (~IF_SENSED) & 0xFF
    OR   IF_IDENTIFIED
    LD   (HL), A

    PUSH DE
    CALL _ieb_stage_inv_de
    LD   A, (itemdesc_item_id)
    CALL id_mark_known
    POP  DE

    LD   A, HSTR_PIQ_THISIS         ; "This is a ~"
    LD   DE, temp_str_buf
    CALL huff_decode_string
    LD   HL, temp_str_buf
.f0:
    LD   A, (HL)
    OR   A
    JP   Z, .at0
    INC  HL
    JP   .f0
.at0:
    EX   DE, HL
    DEC  DE
    LD   A, (DE)
    CP   '~'
    JP   Z, .fmt
    INC  DE
.fmt:
    LD   A, 1
    LD   (itemdesc_qty), A          ; omit stack count on Identify
    CALL item_format_staged
    LD   A, '.'
    LD   (DE), A
    INC  DE
    XOR  A
    LD   (DE), A
    LD   HL, temp_str_buf
    CALL msg_print_str
    CALL tramp_modal_recalc_equipment
    LD   HL, zp_dirty_count
    INC  (HL)
    SCF
    RET

; ============================================================================
; +12: ovl_items_eff_b_teleport — Silent player teleport via find_random_floor
; Input: A = range limit (10 = phase door, 0 = full map)
; ============================================================================
ovl_items_eff_b_teleport:
_ieb_teleport:
    CALL find_random_floor          ; CF=1, B=y, C=x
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
    CALL monster_update_visibility_all
    CALL status_mark_dirty
    LD   HL, zp_dirty_count
    INC  (HL)
    SCF
    RET

; ============================================================================
; +15: ovl_items_eff_b_summon_many — Spawn up to A awake summon/undead monsters
; Input: A = count, B = 0 summon / 1 undead
; ============================================================================
ovl_items_eff_b_summon_many:
_ieb_summon_many:
    OR   A
    RET  Z
    LD   C, A                       ; C = remaining, B = is_undead
.lp:
    PUSH BC
    LD   A, (abi_player_y)
    LD   B, A
    LD   A, (abi_player_x)
    LD   C, A
    CALL find_adjacent_empty_tile   ; CF=1, B=ty, C=tx
    JP   NC, .stop
    POP  DE                         ; D = is_undead, E = remaining
    PUSH DE
    PUSH BC                         ; [ty, tx]
    LD   A, D
    OR   A
    JP   Z, .norm
    CALL pick_undead_creature_type
    JP   .sp
.norm:
    CALL pick_summon_creature_type
.sp:
    POP  BC                         ; B=ty, C=tx
    CALL monster_spawn_awake
    POP  BC
    DEC  C
    JP   NZ, .lp
    LD   HL, zp_dirty_count
    INC  (HL)
    RET
.stop:
    POP  BC
    LD   HL, zp_dirty_count
    INC  (HL)
    RET

; ============================================================================
; Internal Helpers
; ============================================================================

_ieb_dispatch_hl_a:
    ADD  A, A
    LD   E, A
    LD   D, 0
    ADD  HL, DE
    LD   E, (HL)
    INC  HL
    LD   D, (HL)
    EX   DE, HL
    JP   (HL)

_ieb_stage_inv_de:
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

_ieb_cure_timers:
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

_ieb_add_timer:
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

_ieb_remove_trap_bc:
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

_ieb_step_ray:
    ; Step (proj_x, proj_y) one cell along (proj_dir) -> CF=1 if out of bounds
    LD   A, (proj_dir)
    AND  0x07
    LD   E, A
    LD   D, 0
    LD   HL, dir_dx
    ADD  HL, DE
    LD   A, (proj_x)
    ADD  A, (HL)
    LD   C, A
    LD   HL, dir_dy
    ADD  HL, DE
    LD   A, (proj_y)
    ADD  A, (HL)
    LD   B, A
    LD   A, C
    CP   MAP_COLS
    JP   NC, .oob
    LD   A, B
    CP   MAP_ROWS
    JP   NC, .oob
    LD   A, C
    LD   (proj_x), A
    LD   A, B
    LD   (proj_y), A
    OR   A
    RET
.oob:
    SCF
    RET

_ieb_trace_mon:
    ; Trace ray up to 20 tiles along proj_dir. CF=1 hit monster A (proj_x/y saved at last open)
    LD   A, (abi_player_x)
    LD   (proj_x), A
    LD   A, (abi_player_y)
    LD   (proj_y), A
    LD   B, 20
.lp:
    PUSH BC
    LD   A, (proj_dir)
    AND  0x07
    LD   E, A
    LD   D, 0
    LD   HL, dir_dx
    ADD  HL, DE
    LD   A, (proj_x)
    ADD  A, (HL)
    LD   C, A
    LD   HL, dir_dy
    ADD  HL, DE
    LD   A, (proj_y)
    ADD  A, (HL)
    LD   B, A
    CALL map_get_tile
    JP   C, .wall
    PUSH AF
    CALL tile_is_walkable_a
    JP   NC, .wall_pop
    LD   A, C
    LD   (proj_x), A
    LD   A, B
    LD   (proj_y), A
    POP  AF
    AND  FLAG_OCCUPIED
    JP   Z, .nx
    CALL monster_find_at
    JP   NC, .nx
    POP  BC
    SCF
    RET
.wall_pop:
    POP  AF
.wall:
    POP  BC
    OR   A
    RET
.nx:
    POP  BC
    DEC  B
    JP   NZ, .lp
    OR   A
    RET

_ieb_dmg_mon_a_d:
    PUSH AF
    CALL monster_get_ptr
    PUSH HL
    INC  HL
    INC  HL
    LD   C, (HL)                    ; C = cr_type
    POP  HL
    PUSH BC                         ; C = cr_type
    LD   BC, MX_HP_LO
    ADD  HL, BC
    LD   A, (HL)
    SUB  D
    LD   E, A
    INC  HL
    LD   A, (HL)
    SBC  A, 0
    JP   C, .dead
    LD   B, A
    OR   E
    JP   Z, .dead
    DEC  HL
    LD   (HL), E
    INC  HL
    LD   (HL), B
    POP  BC                         ; C = cr_type
    POP  AF                         ; A = slot
    PUSH BC
    CALL monster_wake
    LD   A, HSTR_EB_SPELL_HITS
    LD   DE, line_buf
    CALL huff_decode_string
    LD   HL, line_buf
.fnul:
    LD   A, (HL)
    OR   A
    JP   Z, .app_the
    INC  HL
    JP   .fnul
.app_the:
    EX   DE, HL                     ; DE -> NUL after prefix
    LD   HL, _ieb_s_the_lc
    CALL _ieb_strcpy
    POP  BC
    LD   A, C
    JP   _ieb_mon_msg_end
.dead:
    POP  BC                         ; C = cr_type
    POP  AF                         ; A = slot
    PUSH AF
    LD   DE, line_buf
    LD   HL, _ieb_s_slay_p
    CALL _ieb_strcpy
    LD   A, C
    CALL monster_get_name_ptr
    CALL _ieb_strcpy
    LD   A, '.'
    LD   (DE), A
    INC  DE
    XOR  A
    LD   (DE), A
    LD   HL, line_buf
    CALL msg_print_str
    POP  AF                         ; A = slot
    JP   tramp_modal_kill_monster
_ieb_mon_msg_end:
    CALL monster_get_name_ptr
    CALL _ieb_strcpy
    LD   A, '.'
    LD   (DE), A
    INC  DE
    XOR  A
    LD   (DE), A
    LD   HL, line_buf
    JP   msg_print_str

_ieb_strcpy:
    LD   A, (HL)
    LD   (DE), A
    OR   A
    RET  Z
    INC  HL
    INC  DE
    JP   _ieb_strcpy

_ieb_s_the_lc:      DB " the ", 0
_ieb_s_slay_p:      DB "You have slain the ", 0
_ieb_s_doors_stairs: DB "You sense doors and stairs.", 0

_ieb_mark_vis_dirty:
    LD   A, 1
    LD   (vis_room_revealed), A
    LD   HL, zp_dirty_count
    INC  (HL)
    RET

_ieb_chest_disarm_slot_de:
    LD   HL, fi_p1
    ADD  HL, DE
    LD   A, (HL)
    AND  (0xFF ^ (CHEST_P1_TRAP_MASK | CHEST_P1_LOCKED))
    LD   (HL), A
    RET

_ieb_map_dims:
    LD   A, (abi_player_dlvl)
    OR   A
    LD   C, TOWN_MAP_COLS
    LD   B, TOWN_MAP_ROWS
    RET  Z
    LD   C, MAP_COLS
    LD   B, MAP_ROWS
    RET

_ieb_det_traps:
    XOR  A
    LD   (bss_scratch + 0), A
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
    CALL _ieb_mark_vis_dirty
    LD   A, (bss_scratch + 0)
    OR   A
    LD   A, HSTR_DF_FOUND_TRAP
    JP   NZ, .dt_msg
    LD   A, HSTR_DF_FOUND_NOTHING
.dt_msg:
    JP   msg_print_huff

_ieb_det_doors:
    CALL _ieb_map_dims              ; C=cols, B=rows
    DEC  C
    LD   A, C
    LD   (bss_scratch + 0), A
    DEC  B
    LD   A, B
    LD   (bss_scratch + 1), A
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
    CALL _ieb_mark_vis_dirty
    LD   HL, _ieb_s_doors_stairs
    JP   msg_print_str

_ieb_sleep_all:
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
    LD   B, E
    LD   E, MX_FLAGS
    LD   D, 0
    ADD  HL, DE
    LD   A, (HL)
    AND  MF_VISIBLE
    JP   Z, .sl_nx
    LD   E, B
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

_ieb_st_det_evil:
    XOR  A
    LD   (bss_scratch + 0), A
    LD   C, 0
.sde_lp:
    LD   A, C
    CALL monster_get_ptr
    JP   C, .sde_done
    PUSH HL
    INC  HL
    INC  HL
    LD   E, (HL)
    POP  HL
    LD   A, E
    CP   EMPTY_SLOT
    JP   Z, .sde_nx
    LD   D, 0
    PUSH HL
    LD   HL, cr_mflags
    ADD  HL, DE
    LD   A, (HL)
    AND  CF_EVIL
    POP  HL
    JP   Z, .sde_nx
    LD   DE, MX_FLAGS
    ADD  HL, DE
    LD   A, (HL)
    OR   MF_DETECTED
    LD   (HL), A
    LD   A, 1
    LD   (bss_scratch + 0), A
.sde_nx:
    INC  C
    LD   A, C
    CP   MAX_MONSTERS
    JP   C, .sde_lp
.sde_done:
    LD   A, (bss_scratch + 0)
    OR   A
    JP   Z, .sde_none
    LD   (eff_detect_evil_mode), A
    LD   (vis_room_revealed), A
    LD   HL, zp_dirty_count
    INC  (HL)
    LD   A, HSTR_PIQ_SENSE
    JP   msg_print_huff
.sde_none:
    LD   A, HSTR_PIQ_NOTHING
    JP   msg_print_huff

_ieb_wand_dest_traps:
    LD   A, (abi_player_x)
    LD   (proj_x), A
    LD   A, (abi_player_y)
    LD   (proj_y), A
    LD   B, 20
.wd_lp:
    PUSH BC
    CALL _ieb_step_ray
    JP   C, .wd_pop
    CALL map_get_tile
    JP   C, .wd_pop
    LD   E, A
    CALL tile_is_walkable_a
    JP   C, .wd_clr
    LD   A, E
    AND  TILE_TYPE_MASK
    CP   TILE_DOOR_CLOSED
    JP   Z, .wd_clr
    CP   TILE_SECRET
    JP   NZ, .wd_pop
.wd_clr:
    CALL _ieb_dest_tile_bc
    POP  BC
    DEC  B
    JP   NZ, .wd_lp
    JP   _ieb_mark_vis_dirty
.wd_pop:
    POP  BC
    JP   _ieb_mark_vis_dirty

_ieb_dest_tile_bc:
    CALL _ieb_remove_trap_bc        ; preserves B, C
    CALL map_get_tile
    RET  C
    LD   E, A
    AND  FLAG_HAS_ITEM
    JP   Z, .dtb_tile
    PUSH DE
    CALL _ieb_disarm_chest_at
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
    CALL _ieb_clear_door_state_at   ; preserves B, C
    POP  DE
.dtb_flr:
    LD   A, E
    AND  TILE_FLAG_MASK
    OR   FLAG_VISITED
    JP   map_set_tile

_ieb_clear_door_state_at:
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

_ieb_disarm_chest_at:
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
    CALL _ieb_chest_disarm_slot_de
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
    SAVEBIN "ovl_items_eff_b.ovl", ovl_start, ovl_end - ovl_start
