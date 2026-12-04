; ovl_spell_eff_b.asm — Moria8 CP/M 8080 Bolt, Ball, Polymorph & Area Effects Overlay
; (OVL_SPELL_EFF_B = 24, DAT slot 29)
;
; Fixed vector jump table at OVL_WINDOW_BASE (0x5600):
;   +0:  JP ovl_spell_eff_b_bolt  (eff_arg0=dice, eff_arg1=sides, eff_arg2=elem, eff_arg3=bonus, proj_dir)
;   +3:  JP ovl_spell_eff_b_ball  (eff_arg0=dmg, eff_arg1=elem, ball_harm, proj_dir)
;   +6:  JP ovl_spell_eff_b_poly  (A=0 directional poly, A=1 mass poly)
;   +9:  JP ovl_spell_eff_b_area  (A=sub_op 0..25 shared with OVL_ITEMS_EFF / OVL_SPELL_EFF)
;
; Pure Intel 8080 assembly (sjasmplus v1.24.0, pure 0xNN hex syntax, DEVICE NOSLOT64K).
; Never keep live state in overlay-local RAM across any tramp_* call!

    DEVICE NOSLOT64K

    INCLUDE "memory.inc"
    INCLUDE "defs.inc"
    INCLUDE "dat_toc.inc"
    INCLUDE "item_ids_z80.inc"
    DEFINE HUFF_CONSTS_ONLY 1
    INCLUDE "huff_ascii.inc"
    UNDEFINE HUFF_CONSTS_ONLY
    DEFINE MONSTER_IDX_CONSTS_ONLY 1
    INCLUDE "monster_idx_z80.inc"
    UNDEFINE MONSTER_IDX_CONSTS_ONLY
    INCLUDE "main_exp.inc"

    ORG  OVL_WINDOW_BASE        ; 0x5600

ovl_start:
    JP   ovl_spell_eff_b_bolt
    JP   ovl_spell_eff_b_ball
    JP   ovl_spell_eff_b_poly
    JP   ovl_spell_eff_b_area

; ============================================================================
; +0: ovl_spell_eff_b_bolt — Directional elemental/physical bolt (range 20)
; Input: eff_arg0=dice, eff_arg1=sides, eff_arg2=elem, eff_arg3=bonus, proj_dir
; Output: CF = 1 executed, CF = 0 direction cancelled
; ============================================================================
ovl_spell_eff_b_bolt:
    CALL _oseb_ensure_dir
    RET  NC

    LD   A, (eff_arg0)
    LD   B, A
    LD   A, (eff_arg1)
    LD   C, A
    CALL roll_dice_bc           ; HL = rolled damage
    LD   A, (eff_arg3)          ; flat damage bonus (0 or 1)
    CALL hl_add_a
    LD   D, 19                  ; max 19 steps (proj_steps=20, dec:bne)
    PUSH HL

    LD   A, (abi_player_y)
    LD   B, A
    LD   A, (abi_player_x)
    LD   C, A

.trace:
    CALL _oseb_step_bc
    PUSH DE
    CALL map_get_tile
    POP  DE
    JP   C, .miss

    PUSH AF
    CALL tile_is_walkable_a
    JP   NC, .miss_pop
    POP  AF
    AND  FLAG_OCCUPIED
    JP   NZ, .hit_check
    DEC  D
    JP   NZ, .trace
    JP   .miss

.miss_pop:
    POP  AF
.miss:
    POP  HL
    SCF
    RET

.hit_check:
    CALL monster_find_at
    JP   NC, .miss
    POP  DE
    LD   B, A
    LD   A, (eff_arg2)
    CALL _oseb_apply_bolt_dmg
    SCF
    RET

; ============================================================================
; +3: ovl_spell_eff_b_ball — Directional 3x3 AoE ball spell (range 20)
; Input: eff_arg0=base_dmg, eff_arg1=elem, ball_harm, proj_dir
; Output: CF = 1 executed, CF = 0 cancelled
; ============================================================================
ovl_spell_eff_b_ball:
    CALL _oseb_ensure_dir
    JP   C, .dir_ok
    XOR  A
    LD   (ball_harm), A
    RET

.dir_ok:
    LD   A, (abi_player_y)
    LD   B, A
    LD   A, (abi_player_x)
    LD   C, A
    LD   D, 19

.trace:
    LD   H, B
    LD   L, C
    CALL _oseb_step_bc
    PUSH HL
    PUSH DE
    CALL map_get_tile
    POP  DE
    POP  HL
    JP   C, .use_prev
    PUSH AF
    CALL tile_is_walkable_a
    JP   NC, .use_prev_pop
    POP  AF
    AND  FLAG_OCCUPIED
    JP   NZ, .explode
    DEC  D
    JP   NZ, .trace
    JP   .use_prev

.use_prev_pop:
    POP  AF
.use_prev:
    LD   B, H
    LD   C, L

.explode:
    LD   A, C
    LD   (proj_x), A
    LD   A, B
    LD   (proj_y), A

    LD   E, -1
.dy_lp:
    LD   D, -1
.dx_lp:
    LD   A, (proj_y)
    ADD  A, E
    CP   MAP_ROWS
    JP   NC, .cell_nxt
    LD   B, A
    LD   A, (proj_x)
    ADD  A, D
    CP   MAP_COLS
    JP   NC, .cell_nxt
    LD   C, A

    PUSH DE
    CALL map_get_tile
    JP   C, .no_mon
    AND  FLAG_OCCUPIED
    JP   Z, .no_mon
    CALL monster_find_at
    JP   NC, .no_mon

    LD   B, A
    LD   A, (eff_arg0)
    LD   E, A
    LD   D, 0
    LD   A, (eff_arg1)
    CALL _oseb_apply_ball_dmg

.no_mon:
    POP  DE
.cell_nxt:
    INC  D
    LD   A, D
    CP   2
    JP   NZ, .dx_lp
    INC  E
    LD   A, E
    CP   2
    JP   NZ, .dy_lp

    XOR  A
    LD   (ball_harm), A
    LD   HL, zp_dirty_count
    INC  (HL)
    SCF
    RET

; ============================================================================
; +6: ovl_spell_eff_b_poly — MON-042 Polymorph (A=0 directional, A=1 mass <=20)
; ============================================================================
ovl_spell_eff_b_poly:
    OR   A
    JP   NZ, .mass_poly

    CALL _oseb_ensure_dir
    RET  NC
    CALL _oseb_trace_mon
    JP   NC, .p_done
    CALL _oseb_try_poly_slot
.p_done:
    LD   HL, zp_dirty_count
    INC  (HL)
    SCF
    RET

.mass_poly:
    LD   C, 0
.snap:
    LD   A, C
    CALL monster_get_ptr
    LD   A, 0
    JP   C, .sn_st
    INC  HL
    INC  HL
    LD   A, (HL)
    CP   EMPTY_SLOT
    LD   A, 0
    JP   Z, .sn_st
    LD   A, 1
.sn_st:
    LD   E, C
    LD   D, 0
    LD   HL, bss_scratch
    ADD  HL, DE
    LD   (HL), A
    INC  C
    LD   A, C
    CP   MAX_MONSTERS
    JP   C, .snap

    LD   C, 0
.m_lp:
    LD   HL, bss_scratch
    LD   A, C
    CALL hl_add_a
    LD   A, (HL)
    OR   A
    JP   Z, .m_nxt

    LD   A, C
    CALL _oseb_get_live_mon
    JP   C, .m_nxt
    CALL _oseb_dist_to_player
    CP   MONS_MAX_SIGHT
    JP   NC, .m_nxt

    PUSH HL
    INC  HL
    INC  HL
    LD   A, (HL)
    LD   HL, cr_level
    CALL hl_add_a
    LD   A, (HL)
    POP  HL
    CP   MONS_LEVEL_MAX + 1
    JP   NC, .m_nxt

    LD   A, C
    PUSH BC
    CALL _oseb_do_poly_slot
    POP  BC
.m_nxt:
    INC  C
    LD   A, C
    CP   MAX_MONSTERS
    JP   C, .m_lp

    LD   HL, zp_dirty_count
    INC  (HL)
    SCF
    RET

; ============================================================================
; +9: ovl_spell_eff_b_area — Shared area/utility sub-effects (A = sub_op 0..25)
; ============================================================================
ovl_spell_eff_b_area:
    CP   26
    JP   NC, .bad_op
    ADD  A, A
    LD   HL, _oseb_area_tbl
    CALL hl_add_a
    CALL ld_hl_ind_hl
    JP   (HL)
.bad_op:
    OR   A
    RET

_oseb_area_tbl:
    DW _oseb_sub_map            ; 0  magic_mapping
    DW _oseb_sub_dispel_evil    ; 1  dispel_evil (eff_arg0=dmg, MF_VISIBLE)
    DW _oseb_sub_dispel_und     ; 2  dispel_undead (eff_arg0=dmg, MF_VISIBLE)
    DW _oseb_sub_turn_und       ; 3  turn_undead
    DW _oseb_sub_sleep_dir      ; 4  sleep_dir
    DW _oseb_sub_sleep_adj      ; 5  sleep_adj
    DW _oseb_sub_sleep_all      ; 6  sleep_all
    DW _oseb_sub_confuse_dir    ; 7  confuse_dir
    DW _oseb_sub_slow_dir       ; 8  slow_dir
    DW _oseb_sub_confuse_dir    ; 9  blind_dir
    DW _oseb_sub_tele_other     ; 10 teleport_other
    DW _oseb_sub_dest_traps     ; 11 destroy_traps_doors
    DW _oseb_sub_dest_area      ; 12 destroy_area
    DW _oseb_sub_earthquake     ; 13 earthquake
    DW _oseb_sub_genocide       ; 14 genocide
    DW _oseb_sub_mass_geno      ; 15 mass_genocide
    DW _oseb_sub_det_evil       ; 16 detect_evil_panel
    DW _oseb_sub_det_mons       ; 17 detect_monsters
    DW _oseb_sub_det_treas      ; 18 detect_treasures
    DW _oseb_sub_det_objs       ; 19 detect_objects
    DW _oseb_sub_det_traps      ; 20 detect_traps
    DW _oseb_sub_det_doors      ; 21 detect_doors_stairs
    DW _oseb_sub_light_room     ; 22 light_room (2d8 vs CD_LIGHT)
    DW _oseb_sub_wall_mud       ; 23 wall_to_mud (100 vs CD_STONE)
    DW _oseb_sub_glyph          ; 24 glyph_of_warding
    DW _oseb_sub_holy_word      ; 25 holy_word

; ============================================================================
; Area Sub-Op Implementations (0..25)
; ============================================================================

; 0: Sense Surroundings / Magic Mapping
_oseb_sub_map:
    LD   A, (abi_player_dlvl)
    OR   A
    LD   D, TOWN_MAP_COLS
    LD   E, TOWN_MAP_ROWS
    JP   Z, .dims_ok
    LD   D, MAP_COLS
    LD   E, MAP_ROWS
.dims_ok:
    LD   A, D
    DEC  A
    LD   (bss_scratch + 4), A   ; max_col
    LD   A, E
    DEC  A
    LD   (bss_scratch + 5), A   ; max_row

    LD   A, 20
    CALL rng_range
    LD   B, A
    LD   A, (abi_view_x)
    SUB  B
    JP   NC, .x0_ok
    XOR  A
.x0_ok:
    LD   (bss_scratch + 0), A

    LD   A, 20
    CALL rng_range
    LD   B, A
    LD   A, (abi_view_x)
    ADD  A, VIEW_COLS - 1
    JP   C, .x1_clamp
    ADD  A, B
    JP   C, .x1_clamp
    LD   HL, bss_scratch + 4
    CP   (HL)
    JP   C, .x1_ok
.x1_clamp:
    LD   A, (bss_scratch + 4)
.x1_ok:
    LD   (bss_scratch + 1), A

    LD   A, 10
    CALL rng_range
    LD   B, A
    LD   A, (abi_view_y)
    SUB  B
    JP   NC, .y0_ok
    XOR  A
.y0_ok:
    LD   (bss_scratch + 2), A

    LD   A, 10
    CALL rng_range
    LD   B, A
    LD   A, (abi_view_y)
    ADD  A, VIEW_ROWS - 1
    JP   C, .y1_clamp
    ADD  A, B
    JP   C, .y1_clamp
    LD   HL, bss_scratch + 5
    CP   (HL)
    JP   C, .y1_ok
.y1_clamp:
    LD   A, (bss_scratch + 5)
.y1_ok:
    LD   (bss_scratch + 3), A

    LD   A, (bss_scratch + 2)
    LD   B, A                   ; B = y
.ylp:
    LD   A, (bss_scratch + 0)
    LD   C, A                   ; C = x
.xlp:
    CALL map_get_tile
    JP   C, .nxt
    LD   E, A
    AND  TILE_TYPE_MASK
    OR   A                      ; only TILE_FLOOR triggers 3x3 reveal
    JP   NZ, .nxt
    LD   A, E
    OR   FLAG_VISITED
    CALL map_set_tile

    ; Reveal 8 adjacent non-floor, non-secret walls/doors/features
    LD   D, 7
.adj_lp:
    PUSH BC
    PUSH DE
    LD   E, D
    LD   D, 0
    LD   HL, dir_dx
    ADD  HL, DE
    LD   A, C
    ADD  A, (HL)
    LD   C, A
    LD   HL, dir_dy
    ADD  HL, DE
    LD   A, B
    ADD  A, (HL)
    LD   B, A
    CALL map_get_tile
    JP   C, .adj_pop
    LD   E, A
    AND  TILE_TYPE_MASK
    OR   A                      ; skip floor
    JP   Z, .adj_pop
    CP   TILE_SECRET            ; skip secret door
    JP   Z, .adj_pop
    LD   A, E
    OR   FLAG_VISITED
    CALL map_set_tile
.adj_pop:
    POP  DE
    POP  BC
    DEC  D
    JP   P, .adj_lp

.nxt:
    LD   HL, bss_scratch + 1
    LD   A, C
    CP   (HL)
    JP   Z, .xdone
    INC  C
    JP   .xlp
.xdone:
    LD   HL, bss_scratch + 3
    LD   A, B
    CP   (HL)
    JP   Z, .done
    INC  B
    JP   .ylp
.done:
    LD   A, 1
    LD   (vis_room_revealed), A
    LD   HL, zp_dirty_count
    INC  (HL)
    SCF
    RET

; 1 / 2: Dispel Evil (CF_EVIL) / Dispel Undead (CF_UNDEAD), MF_VISIBLE only
_oseb_sub_dispel_evil:
    LD   A, CF_EVIL
    JP   _oseb_dispel_flagged
_oseb_sub_dispel_und:
    LD   A, CF_UNDEAD

_oseb_dispel_flagged:
    LD   (eff_arg1), A
    XOR  A
    LD   (bss_scratch + 7), A
    LD   A, (eff_arg0)
    OR   A
    JP   NZ, .nz
    SCF
    RET
.nz:
    LD   C, 0                   ; C = slot 0..47
.lp:
    LD   A, C
    CALL monster_get_ptr
    JP   C, .nxt
    PUSH HL
    INC  HL
    INC  HL
    LD   B, (HL)                ; B = MX_TYPE
    LD   A, B
    CP   EMPTY_SLOT
    JP   Z, .pop_nxt
    INC  HL
    INC  HL
    INC  HL                     ; MX_FLAGS
    LD   A, (HL)
    AND  MF_VISIBLE
    JP   Z, .pop_nxt            ; MF_VISIBLE only

    LD   HL, cr_mflags
    LD   A, B
    CALL hl_add_a
    LD   A, (eff_arg1)
    AND  (HL)
    JP   Z, .pop_nxt

    LD   HL, bss_scratch + 7
    INC  (HL)
    LD   A, (eff_arg0)
    CALL rng_range
    INC  A                      ; A = 1..dmg
    LD   E, A
    LD   D, 0
    POP  HL                     ; mon_ptr
    PUSH BC
    CALL _oseb_sub_mon_hp_no_wake ; CF=1 killed, CF=0 survived
    POP  BC                     ; B = cr_type, C = slot
    LD   A, B                   ; A = cr_type
    JP   C, .killed
    PUSH BC
    LD   DE, _oseb_s_shud
    CALL _oseb_print_mon_msg
    POP  BC
    JP   .nxt
.killed:
    PUSH BC
    LD   A, B
    LD   DE, _oseb_s_diss
    CALL _oseb_print_mon_msg
    POP  BC
    PUSH BC
    LD   A, C
    CALL tramp_modal_kill_monster
    POP  BC
    JP   .nxt

.pop_nxt:
    POP  HL
.nxt:
    INC  C
    LD   A, C
    CP   MAX_MONSTERS
    JP   C, .lp

    LD   HL, zp_dirty_count
    INC  (HL)
    SCF
    RET

; 3: Turn Undead
_oseb_sub_turn_und:
    CALL _oseb_sub_turn_und_core
    OR   A
    JP   NZ, .tu_done
    LD   A, HSTR_PIQ_NOTHING
    CALL msg_print_huff
.tu_done:
    SCF
    RET

_oseb_sub_turn_und_core:
    XOR  A
    LD   (bss_scratch + 7), A
    LD   C, 0
.lp:
    LD   A, C
    CALL monster_get_ptr
    JP   C, .nxt
    PUSH HL
    INC  HL
    INC  HL
    LD   B, (HL)                ; B = cr_type
    LD   A, B
    CP   EMPTY_SLOT
    JP   Z, .pop_nxt
    INC  HL
    INC  HL
    INC  HL
    LD   A, (HL)
    AND  MF_VISIBLE
    JP   Z, .pop_nxt

    LD   E, B
    LD   D, 0
    LD   HL, cr_mflags
    ADD  HL, DE
    LD   A, (HL)
    AND  CF_UNDEAD
    JP   Z, .pop_nxt

    LD   HL, bss_scratch + 7
    INC  (HL)
    LD   HL, cr_level
    ADD  HL, DE
    LD   A, (abi_player_lvl)
    CP   (HL)
    JP   NC, .turn_it
    LD   A, 5
    CALL rng_range
    OR   A
    JP   Z, .turn_it

    POP  HL
    PUSH BC
    LD   A, B
    CALL _oseb_print_unaffected
    POP  BC
    JP   .nxt

.turn_it:
    POP  HL
    PUSH BC
    PUSH HL
    LD   DE, MX_SLEEP_CUR
    ADD  HL, DE
    LD   (HL), 0                ; clear sleep without wake/disturb
    POP  HL
    LD   DE, MX_CONFUSE
    ADD  HL, DE
    LD   A, (abi_player_lvl)
    LD   (HL), A
    LD   A, B
    LD   DE, _oseb_s_runs
    CALL _oseb_print_mon_msg
    POP  BC
    JP   .nxt

.pop_nxt:
    POP  HL
.nxt:
    INC  C
    LD   A, C
    CP   MAX_MONSTERS
    JP   C, .lp
    LD   A, (bss_scratch + 7)
    SCF
    RET

; 4/5/6: Sleep I (dir) / Sleep II (adj) / Sleep III (all MF_VISIBLE)
_oseb_sub_sleep_dir:
    CALL _oseb_ensure_dir
    RET  NC
    CALL _oseb_trace_mon
    JP   NC, .done
    CALL _oseb_try_sleep
.done:
    SCF
    RET

_oseb_sub_sleep_adj:
    XOR  A
    LD   (bss_scratch + 0), A   ; seen
    LD   (bss_scratch + 1), A   ; hits
    LD   C, 0
.lp:
    LD   A, C
    CALL _oseb_get_live_mon
    JP   C, .nxt
    CALL _oseb_dist_to_player
    CP   2
    JP   NC, .nxt
    LD   HL, bss_scratch + 0
    INC  (HL)
    LD   A, C
    PUSH BC
    CALL _oseb_try_sleep
    POP  BC
    JP   NC, .nxt
    LD   HL, bss_scratch + 1
    INC  (HL)
.nxt:
    INC  C
    LD   A, C
    CP   MAX_MONSTERS
    JP   C, .lp
    LD   A, (bss_scratch + 1)
    OR   A
    LD   HL, _oseb_s_slp_ok
    JP   NZ, .msg
    LD   A, (bss_scratch + 0)
    OR   A
    LD   HL, _oseb_s_slp_no
    JP   NZ, .msg
    LD   A, HSTR_PIQ_NOTHING
    CALL msg_print_huff
    SCF
    RET
.msg:
    CALL msg_print_str
    SCF
    RET

_oseb_sub_sleep_all:
    XOR  A
    LD   (bss_scratch + 1), A   ; hits
    LD   C, 0
.lp:
    LD   A, C
    CALL _oseb_get_live_mon
    JP   C, .nxt
    LD   DE, MX_FLAGS
    ADD  HL, DE
    LD   A, (HL)
    AND  MF_VISIBLE
    JP   Z, .nxt
    LD   A, C
    PUSH BC
    CALL _oseb_try_sleep
    POP  BC
    JP   NC, .nxt
    LD   HL, bss_scratch + 1
    INC  (HL)
.nxt:
    INC  C
    LD   A, C
    CP   MAX_MONSTERS
    JP   C, .lp
    LD   A, (bss_scratch + 1)
    OR   A
    JP   NZ, .hit
    LD   A, HSTR_PIQ_NOTHING
    CALL msg_print_huff
    SCF
    RET
.hit:
    LD   HL, _oseb_s_slp_ok
    CALL msg_print_str
    SCF
    RET

; 7/9: Confuse / Blind Creature directional
_oseb_sub_confuse_dir:
    CALL _oseb_ensure_dir
    JP   NC, .imm
    CALL _oseb_trace_mon        ; CF=1, A=slot, HL=ptr
    JP   NC, .imm
    CALL _oseb_get_cr_cdef      ; B=cr_type, D=cdefense
    LD   A, D
    AND  CD_NO_SLEEP
    JP   NZ, .imm
    LD   DE, MX_CONFUSE
    ADD  HL, DE
    LD   (HL), 10
    LD   A, HSTR_PIW_WAND_CLOUD
    CALL msg_print_huff
    SCF
    RET
.imm:
    LD   A, HSTR_PIQ_NOTHING
    CALL msg_print_huff
    SCF
    RET

; 8: Slow Monster directional
_oseb_sub_slow_dir:
    CALL _oseb_ensure_dir
    RET  NC
    CALL _oseb_trace_mon
    JP   NC, .done
    PUSH HL
    LD   DE, MX_SLEEP_CUR
    ADD  HL, DE
    LD   (HL), 0
    POP  HL
    LD   DE, MX_SPEED_CNT
    ADD  HL, DE
    LD   (HL), 0xFF             ; -1 slow speed
    LD   HL, _oseb_s_slow
    CALL msg_print_str
.done:
    SCF
    RET

; 10: Teleport Other directional
_oseb_sub_tele_other:
    CALL _oseb_ensure_dir
    RET  NC
    CALL _oseb_trace_mon        ; A=slot, HL=ptr
    JP   NC, .done
    PUSH HL
    XOR  A                      ; range = 0 (anywhere on floor)
    CALL find_random_floor      ; CF=1, B=new_y, C=new_x
    JP   NC, .fail_pop
    CALL map_get_tile
    JP   C, .fail_pop
    LD   E, A
    AND  FLAG_OCCUPIED
    JP   NZ, .fail_pop
    LD   A, E
    OR   FLAG_OCCUPIED
    CALL map_set_tile           ; mark new tile occupied
    LD   D, B
    LD   E, C                   ; DE = new_y, new_x
    POP  HL                     ; HL = mon_ptr
    ; Clear old FLAG_OCCUPIED
    PUSH DE
    LD   C, (HL)                ; old_x
    INC  HL
    LD   B, (HL)                ; old_y
    CALL map_get_tile
    AND  ~FLAG_OCCUPIED
    CALL map_set_tile
    POP  DE
    DEC  HL
    LD   (HL), E                ; MX_X
    INC  HL
    LD   (HL), D                ; MX_Y
    LD   DE, MX_SLEEP_CUR - MX_Y
    ADD  HL, DE
    LD   (HL), 0                ; clear sleep without monster_wake
    LD   HL, zp_dirty_count
    INC  (HL)
    SCF
    RET
.fail_pop:
    POP  HL
.done:
    SCF
    RET

; 11: Destroy Traps & Doors
_oseb_sub_dest_traps:
    LD   E, 7
.dir_lp:
    LD   D, 0
    LD   HL, dir_dy
    ADD  HL, DE
    LD   A, (abi_player_y)
    ADD  A, (HL)
    LD   B, A
    LD   HL, dir_dx
    ADD  HL, DE
    LD   A, (abi_player_x)
    ADD  A, (HL)
    LD   C, A
    PUSH DE
    CALL map_get_tile
    JP   C, .dir_nxt
    LD   H, A
    AND  TILE_TYPE_MASK
    CP   TILE_TRAP
    JP   NZ, .chk_door
    LD   A, H
    AND  TILE_FLAG_MASK             ; TILE_FLOOR (0) keeping flags
    CALL map_set_tile
    CALL _oseb_remove_trap_at
    JP   .dir_nxt
.chk_door:
    CP   TILE_DOOR_CLOSED
    JP   Z, .open_d
    CP   TILE_SECRET
    JP   NZ, .dir_nxt
.open_d:
    LD   A, H
    AND  TILE_FLAG_MASK
    OR   TILE_DOOR_OPEN | FLAG_VISITED
    CALL map_set_tile
    CALL _oseb_clear_door_state_at
.dir_nxt:
    POP  DE
    DEC  E
    JP   P, .dir_lp

    ; Second pass: remove any adjacent trap entries (incl. hidden traps)
    LD   E, 0
.tr_lp:
    LD   A, (trap_count)
    CP   E
    JP   C, .tr_done
    JP   Z, .tr_done
    LD   D, 0
    LD   HL, trap_y
    ADD  HL, DE
    LD   B, (HL)
    LD   HL, trap_x
    ADD  HL, DE
    LD   C, (HL)
    PUSH DE
    LD   D, B
    LD   E, C
    CALL _oseb_dist_de_player
    POP  DE
    OR   A
    JP   Z, .tr_nxt             ; keep any trap on player's own tile
    CP   2
    JP   NC, .tr_nxt
    PUSH DE
    CALL _oseb_remove_trap_at
    POP  DE
    JP   .tr_lp
.tr_nxt:
    INC  E
    JP   .tr_lp
.tr_done:
    LD   A, 1
    LD   (vis_room_revealed), A
    LD   HL, zp_dirty_count
    INC  (HL)
    SCF
    RET

; 12: Word of Destruction (cold-spilled to OVL_ITEMS)
_oseb_sub_dest_area:
    XOR  A
    JP   tramp_items_world_cold

; 13: Earthquake (cold-spilled to OVL_ITEMS)
_oseb_sub_earthquake:
    LD   A, 1
    JP   tramp_items_world_cold

; 14: Genocide
_oseb_sub_genocide:
    LD   A, HSTR_PM_TITLE_PRAY
    CALL msg_print_huff
    CALL input_get_key
    CP   'A'
    JP   C, .done
    CP   'Z' + 1
    JP   C, .sym_ok
    CP   'a'
    JP   C, .done
    CP   'z' + 1
    JP   NC, .done
.sym_ok:

    LD   B, A                   ; target display char
    LD   C, 0
.lp:
    LD   A, C
    CALL monster_get_ptr
    JP   C, .nxt
    PUSH HL
    INC  HL
    INC  HL
    LD   A, (HL)
    CP   EMPTY_SLOT
    JP   Z, .pop_nxt
    LD   E, A
    CALL monster_is_balrog_slot
    JP   Z, .pop_nxt
    LD   D, 0
    LD   HL, cr_display
    ADD  HL, DE
    LD   A, (HL)
    CP   B
    POP  HL
    JP   NZ, .nxt
    LD   A, C
    PUSH BC
    CALL monster_remove
    POP  BC
    JP   .nxt
.pop_nxt:
    POP  HL
.nxt:
    INC  C
    LD   A, C
    CP   MAX_MONSTERS
    JP   C, .lp
    LD   A, 1
    LD   (vis_room_revealed), A
    LD   HL, zp_dirty_count
    INC  (HL)
.done:
    SCF
    RET

; 15: Mass Genocide
_oseb_sub_mass_geno:
    LD   C, 0
.lp:
    LD   A, C
    CALL monster_get_ptr
    JP   C, .nxt
    PUSH HL
    INC  HL
    INC  HL
    LD   A, (HL)
    CP   EMPTY_SLOT
    JP   Z, .pop_nxt
    CALL monster_is_balrog_slot
    JP   Z, .pop_nxt
    POP  HL
    LD   E, (HL)                ; mx
    INC  HL
    LD   D, (HL)                ; my
    PUSH BC
    PUSH DE
    CALL _oseb_dist_de_player
    POP  DE
    POP  BC
    CP   21
    JP   NC, .nxt
    PUSH BC
    LD   HL, (abi_player_x)
    LD   C, L
    LD   B, H                   ; B=py, C=px
    CALL los_check
    POP  BC
    JP   NC, .nxt
    LD   A, C
    PUSH BC
    CALL monster_remove
    POP  BC
    JP   .nxt
.pop_nxt:
    POP  HL
.nxt:
    INC  C
    LD   A, C
    CP   MAX_MONSTERS
    JP   C, .lp
    LD   A, 1
    LD   (vis_room_revealed), A
    LD   HL, zp_dirty_count
    INC  (HL)
    LD   HL, _oseb_s_blow
    CALL msg_print_str
    SCF
    RET

; 16: Detect Evil (current-panel reveal)
_oseb_sub_det_evil:
    LD   C, 0
    LD   D, 0
.lp:
    LD   A, C
    CALL monster_get_ptr
    JP   C, .nxt
    LD   B, (HL)                ; x
    INC  HL
    LD   E, (HL)                ; y
    INC  HL
    LD   A, (HL)                ; cr_type
    CP   EMPTY_SLOT
    JP   Z, .nxt

    PUSH HL
    PUSH DE
    LD   HL, cr_mflags
    CALL hl_add_a
    LD   A, (HL)
    AND  CF_EVIL
    POP  DE
    POP  HL
    JP   Z, .nxt

    PUSH HL
    LD   HL, abi_view_x
    LD   A, B
    SUB  (HL)
    CP   VIEW_COLS
    JP   NC, .oob
    LD   HL, abi_view_y
    LD   A, E
    SUB  (HL)
    CP   VIEW_ROWS
.oob:
    POP  HL
    JP   NC, .nxt

    INC  HL
    INC  HL
    INC  HL
    LD   A, (HL)
    OR   MF_DETECTED
    LD   (HL), A
    LD   D, 1
.nxt:
    INC  C
    LD   A, C
    CP   MAX_MONSTERS
    JP   C, .lp

    LD   A, D
    OR   A
    JP   Z, .none
    LD   (eff_detect_evil_mode), A
    LD   (vis_room_revealed), A
    LD   HL, zp_dirty_count
    INC  (HL)
    LD   HL, _oseb_s_det_evil
    CALL msg_print_str
    SCF
    RET
.none:
    LD   HL, _oseb_s_no_evil
    CALL msg_print_str
    SCF
    RET

; 17: Detect Monsters
_oseb_sub_det_mons:
    XOR  A
    LD   (eff_detect_evil_mode), A
    LD   A, 20
    LD   (eff_detect_timer), A
    LD   A, 1
    LD   (vis_room_revealed), A
    LD   HL, zp_dirty_count
    INC  (HL)
    LD   C, 0
.lp:
    LD   A, C
    CALL monster_get_ptr
    JP   C, .nxt
    INC  HL
    INC  HL
    LD   A, (HL)
    CP   EMPTY_SLOT
    JP   NZ, .found
.nxt:
    INC  C
    LD   A, C
    CP   MAX_MONSTERS
    JP   C, .lp
    LD   HL, _oseb_s_no_mon
    CALL msg_print_str
    SCF
    RET
.found:
    LD   A, HSTR_PIQ_SENSE
    CALL msg_print_huff
    SCF
    RET

; 18: Detect Treasures & 19: Detect Objects
_oseb_sub_det_treas:
    LD   A, 1
    JP   _oseb_det_items
_oseb_sub_det_objs:
    XOR  A

_oseb_det_items:
    LD   (bss_scratch + 0), A   ; 1 = gold only, 0 = all items
    LD   C, 0
.lp:
    LD   B, 0
    LD   HL, fi_item_id
    ADD  HL, BC
    LD   A, (HL)
    CP   FI_EMPTY
    JP   Z, .nxt

    LD   A, (bss_scratch + 0)
    OR   A
    JP   Z, .mark
    LD   HL, fi_meta_hi
    ADD  HL, BC
    LD   A, (HL)
    AND  ITEM_PAGE_BIT
    LD   (item_cur_page), A
    LD   HL, fi_item_id
    ADD  HL, BC
    LD   A, (HL)
    PUSH BC
    CALL item_get_category_a
    POP  BC
    CP   ICAT_GOLD
    JP   NZ, .nxt
.mark:
    PUSH BC
    LD   B, 0
    LD   HL, fi_x
    ADD  HL, BC
    LD   E, (HL)
    LD   HL, fi_y
    ADD  HL, BC
    LD   B, (HL)
    LD   C, E
    CALL map_get_tile
    JP   C, .pop_nxt
    OR   FLAG_VISITED | FLAG_LIT
    CALL map_set_tile
    LD   A, 1
    LD   (vis_room_revealed), A
    LD   HL, zp_dirty_count
    INC  (HL)
.pop_nxt:
    POP  BC
.nxt:
    INC  C
    LD   A, C
    CP   MAX_FLOOR_ITEMS
    JP   C, .lp

    LD   HL, _oseb_s_det_tr
    LD   A, (bss_scratch + 0)
    OR   A
    JP   NZ, .msg_tr
    LD   HL, _oseb_s_det_ob
.msg_tr:
    CALL msg_print_str
    SCF
    RET

; 20: Detect Traps
_oseb_sub_det_traps:
    LD   A, (trap_count)
    OR   A
    JP   Z, .chk_chests
    LD   C, 0
.tlp:
    PUSH BC
    LD   B, 0
    LD   HL, trap_x
    ADD  HL, BC
    LD   E, (HL)
    LD   HL, trap_y
    ADD  HL, BC
    LD   B, (HL)
    LD   C, E
    CALL map_get_tile
    JP   C, .tp_pop
    AND  FLAG_LIT | FLAG_HAS_ITEM | FLAG_OCCUPIED
    OR   TILE_TRAP | FLAG_VISITED
    CALL map_set_tile
.tp_pop:
    POP  BC
    INC  C
    LD   A, (trap_count)
    CP   C
    JP   NZ, .tlp

.chk_chests:
    LD   C, 0
.clp:
    LD   B, 0
    LD   HL, fi_item_id
    ADD  HL, BC
    LD   A, (HL)
    CP   FI_EMPTY
    JP   Z, .c_nxt
    LD   HL, fi_meta_hi
    ADD  HL, BC
    LD   A, (HL)
    AND  ITEM_PAGE_BIT
    LD   (item_cur_page), A
    LD   HL, fi_item_id
    ADD  HL, BC
    LD   A, (HL)
    PUSH BC
    CALL item_get_category_a
    POP  BC
    CP   ICAT_CHEST
    JP   NZ, .c_nxt
    LD   B, 0
    LD   HL, fi_p1
    ADD  HL, BC
    LD   A, (HL)
    OR   A
    JP   M, .c_nxt              ; CHEST_P1_OPENED? Skip opened
    AND  CHEST_P1_TRAP_MASK
    JP   Z, .c_nxt              ; Skip untrapped
    LD   A, (HL)
    OR   CHEST_P1_TRAP_FOUND    ; mark armed chest trap found
    LD   (HL), A
.c_nxt:
    INC  C
    LD   A, C
    CP   MAX_FLOOR_ITEMS
    JP   C, .clp

    LD   A, 1
    LD   (vis_room_revealed), A
    LD   HL, zp_dirty_count
    INC  (HL)
    SCF
    RET

; 21: Detect Doors & Stairs
_oseb_sub_det_doors:
    LD   B, 1
.ylp:
    LD   C, 1
.xlp:
    CALL map_get_tile
    JP   C, .nxt
    LD   E, A
    AND  TILE_TYPE_MASK
    CP   TILE_SECRET
    JP   NZ, .chk_ds
    LD   A, E
    AND  TILE_FLAG_MASK
    OR   TILE_DOOR_CLOSED | FLAG_VISITED
    CALL map_set_tile
    JP   .nxt
.chk_ds:
    CP   TILE_STAIRS_UP
    JP   Z, .mark
    CP   TILE_STAIRS_DN
    JP   NZ, .nxt
.mark:
    LD   A, E
    OR   FLAG_VISITED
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

; 22: Light Room
_oseb_sub_light_room:
    LD   A, (room_count)
    OR   A
    JP   Z, .corridor_3x3
    LD   B, A
    LD   C, 0
.r_lp:
    LD   E, C
    LD   D, 0
    LD   HL, room_x
    ADD  HL, DE
    LD   A, (HL)
    DEC  A
    LD   (bss_scratch + 2), A   ; x0 = rx - 1
    LD   HL, room_w
    ADD  HL, DE
    LD   L, (HL)
    ADD  A, L
    INC  A
    LD   (bss_scratch + 3), A   ; x1 = rx + rw
    LD   A, (abi_player_x)
    LD   HL, bss_scratch + 2
    CP   (HL)
    JP   C, .r_nx
    INC  HL
    CP   (HL)
    JP   Z, .x_ok
    JP   NC, .r_nx
.x_ok:
    LD   HL, room_y
    ADD  HL, DE
    LD   A, (HL)
    DEC  A
    LD   (bss_scratch + 0), A   ; y0 = ry - 1
    LD   HL, room_h
    ADD  HL, DE
    LD   L, (HL)
    ADD  A, L
    INC  A
    LD   (bss_scratch + 1), A   ; y1 = ry + rh
    LD   A, (abi_player_y)
    LD   HL, bss_scratch + 0
    CP   (HL)
    JP   C, .r_nx
    INC  HL
    CP   (HL)
    JP   Z, .in_room
    JP   C, .in_room
.r_nx:
    INC  C
    DEC  B
    JP   NZ, .r_lp

.corridor_3x3:
    LD   A, 1
    LD   (vis_room_revealed), A
    LD   A, (abi_player_y)
    DEC  A
    LD   (bss_scratch + 0), A
    ADD  A, 2
    LD   (bss_scratch + 1), A
    LD   A, (abi_player_x)
    DEC  A
    LD   (bss_scratch + 2), A
    ADD  A, 2
    LD   (bss_scratch + 3), A
    JP   .hit_cd_light

.in_room:
    LD   HL, room_lit
    ADD  HL, DE
    LD   (HL), 1
    LD   A, (bss_scratch + 0)
    LD   B, A
.ly:
    LD   A, (bss_scratch + 2)
    LD   C, A
.lx:
    CALL map_get_tile
    JP   C, .lnx
    OR   FLAG_LIT | FLAG_VISITED
    CALL map_set_tile
.lnx:
    LD   HL, bss_scratch + 3
    LD   A, C
    CP   (HL)
    JP   Z, .ly_nx
    INC  C
    JP   .lx
.ly_nx:
    LD   HL, bss_scratch + 1
    LD   A, B
    CP   (HL)
    JP   Z, .hit_cd_light
    INC  B
    JP   .ly

.hit_cd_light:
    ; Damage CD_LIGHT (0x10) monsters inside box for 2d8
    LD   C, 0
.mlp:
    LD   A, C
    CALL monster_get_ptr
    JP   C, .mnx
    LD   B, (HL)                ; mx
    INC  HL
    LD   D, (HL)                ; my
    INC  HL
    LD   A, (HL)                ; cr_type
    CP   EMPTY_SLOT
    JP   Z, .mnx

    LD   HL, bss_scratch + 0
    LD   A, D
    CP   (HL)
    JP   C, .mnx
    INC  HL
    CP   (HL)
    JP   Z, .yin
    JP   NC, .mnx
.yin:
    INC  HL
    LD   A, B
    CP   (HL)
    JP   C, .mnx
    INC  HL
    CP   (HL)
    JP   Z, .xin
    JP   NC, .mnx
.xin:
    LD   A, C
    CALL monster_get_ptr
    INC  HL
    INC  HL
    LD   A, (HL)
    LD   HL, cr_cdefense
    CALL hl_add_a
    LD   A, (HL)
    AND  CD_LIGHT
    JP   Z, .mnx

    PUSH BC
    LD   B, 2
    LD   C, 8
    CALL roll_dice_bc           ; HL = 2d8
    EX   DE, HL
    POP  BC
    PUSH BC
    LD   B, C                   ; slot
    XOR  A                      ; raw light damage
    CALL _oseb_apply_silent_surv_dmg
    POP  BC

.mnx:
    INC  C
    LD   A, C
    CP   MAX_MONSTERS
    JP   C, .mlp

    LD   A, 1
    LD   (vis_room_revealed), A
    LD   HL, zp_dirty_count
    INC  (HL)
    LD   A, HSTR_PIQ_LIGHT
    CALL msg_print_huff
    SCF
    RET

; 23: Wall to Mud
_oseb_sub_wall_mud:
    CALL _oseb_ensure_dir
    RET  NC

    LD   A, (abi_player_y)
    LD   B, A
    LD   A, (abi_player_x)
    LD   C, A
    CALL _oseb_step_bc
    ; Check interior bounds (edges immutable)
    LD   A, C
    OR   A
    JP   Z, .trace_ray
    CP   MAP_COLS - 1
    JP   NC, .trace_ray
    LD   A, B
    OR   A
    JP   Z, .trace_ray
    CP   MAP_ROWS - 1
    JP   NC, .trace_ray

    CALL map_get_tile
    JP   C, .trace_ray
    LD   E, A
    AND  TILE_TYPE_MASK
    CP   TILE_WALL_H
    JP   C, .trace_ray
    CP   TILE_DOOR_OPEN
    JP   C, .adj_dig
    CP   TILE_MAGMA
    JP   Z, .adj_dig
    CP   TILE_QUARTZ
    JP   Z, .adj_dig
    CP   TILE_SECRET
    JP   NZ, .trace_ray

.adj_dig:
    LD   A, E
    AND  FLAG_HAS_ITEM          ; FLAG_HAS_ITEM on any dug wall/vein/secret tile?
    JP   NZ, .vein_gold
.set_floor:
    LD   A, E
    AND  FLAG_OCCUPIED | FLAG_HAS_ITEM
    OR   TILE_FLOOR | FLAG_VISITED | FLAG_LIT
    CALL map_set_tile
    LD   A, 1
    LD   (vis_room_revealed), A
    LD   HL, zp_dirty_count
    INC  (HL)
    ; Check stone monster at dug tile
    CALL monster_find_at
    JP   NC, .adj_done
.hit_stone:
    PUSH AF
    CALL monster_get_ptr
    INC  HL
    INC  HL
    LD   A, (HL)
    LD   HL, cr_cdefense
    CALL hl_add_a
    LD   A, (HL)
    AND  CD_STONE
    POP  BC                     ; B = slot
    JP   Z, .adj_done
    LD   DE, 100
    XOR  A
    CALL _oseb_apply_bolt_dmg
.adj_done:
    SCF
    RET

.trace_ray:
    CALL _oseb_trace_mon        ; 20-tile ray -> CF=1, A=slot
    JP   NC, .adj_done
    JP   .hit_stone

.vein_gold:
    ASSERT (fi_add_ego - fi_add_x) == 10
    PUSH BC
    PUSH DE
    LD   HL, fi_add_x
    LD   (HL), C
    INC  HL                     ; fi_add_y
    LD   (HL), B
    INC  HL                     ; fi_add_id
    PUSH HL
    LD   A, 2
    CALL rng_range              ; 50/50 GOLD_SMALL (0) / GOLD_LARGE (1)
    POP  HL
    LD   (HL), A
    INC  HL                     ; fi_add_qty
    PUSH HL
    LD   A, (abi_player_dlvl)
    LD   E, A
    LD   D, 0
    LD   A, 3
    CALL mul_de_a               ; HL = dlvl * 3
    LD   DE, 5
    ADD  HL, DE                 ; HL = 5 + dlvl * 3
    CALL _mc_rng_range_16       ; HL = [0, 4 + dlvl * 3]
    ADD  HL, HL
    INC  HL                     ; HL = 2 * roll + 1
    EX   DE, HL
    POP  HL
    LD   (HL), E                ; low byte
    INC  HL                     ; fi_add_p1 (gold qty high byte)
    LD   (HL), D
    LD   B, 6
    XOR  A
.z_gold:
    INC  HL
    LD   (HL), A
    DEC  B
    JP   NZ, .z_gold
    CALL floor_item_add
    POP  DE
    POP  BC
    JP   C, .gold_ok
    LD   A, E
    AND  ~FLAG_HAS_ITEM         ; clear ghost FLAG_HAS_ITEM when fi_* full
    LD   E, A
    JP   .set_floor
.gold_ok:
    PUSH BC
    PUSH DE
    LD   A, HSTR_TUN_FOUND
    CALL msg_print_huff
    POP  DE
    POP  BC
    JP   .set_floor

; 24: Glyph of Warding
_oseb_sub_glyph:
    LD   A, (abi_player_y)
    LD   B, A
    LD   A, (abi_player_x)
    LD   C, A
    CALL _oseb_find_fi_at
    JP   NC, .chk_table
    LD   A, HSTR_PMU_GLYPH_BLOCK
    CALL msg_print_huff
    SCF
    RET
.chk_table:
    LD   D, 0xFF
    LD   E, 0
.lp:
    LD   HL, glyph_active
    LD   A, E
    CALL hl_add_a
    LD   A, (HL)
    OR   A
    JP   NZ, .chk_dup
    LD   A, D
    CP   0xFF
    JP   NZ, .nxt
    LD   D, E
    JP   .nxt
.chk_dup:
    LD   HL, glyph_x
    LD   A, E
    CALL hl_add_a
    LD   A, (HL)
    CP   C
    JP   NZ, .nxt
    LD   HL, glyph_y
    LD   A, E
    CALL hl_add_a
    LD   A, (HL)
    CP   B
    JP   Z, .ok_ret
.nxt:
    INC  E
    LD   A, E
    CP   MAX_GLYPHS
    JP   C, .lp

    LD   A, D
    CP   0xFF
    JP   Z, .full_ret

    LD   E, A
    LD   D, 0
    LD   HL, glyph_active
    ADD  HL, DE
    LD   (HL), 1
    LD   HL, glyph_x
    ADD  HL, DE
    LD   (HL), C
    LD   HL, glyph_y
    ADD  HL, DE
    LD   (HL), B
.ok_ret:
    LD   A, 1
    LD   (vis_room_revealed), A
    LD   HL, zp_dirty_count
    INC  (HL)
    LD   A, HSTR_PMU_GLYPH_OK
    CALL msg_print_huff
.full_ret:
    SCF
    RET

; 25: Holy Word
_oseb_sub_holy_word:
    LD   HL, eff_fear_timer
    LD   A, (HL)
    OR   A
    JP   Z, .no_fear
    LD   (HL), 0
    LD   A, HSTR_EFF_FEAR_END
    CALL msg_print_huff
.no_fear:
    XOR  A
    LD   (zp_eff_poison), A

    LD   A, 0xFF
    CALL player_restore_stat_a
    CALL player_calc_combat

    LD   HL, (player_data + PL_MHP_LO)
    LD   (player_data + PL_HP_LO), HL
    CALL player_sync_to_abi
    CALL status_mark_dirty
    LD   A, HSTR_PIQ_VERY_GOOD
    CALL msg_print_huff

    LD   A, 3
    LD   (eff_invuln_timer), A

    LD   A, (abi_player_lvl)
    ADD  A, A
    JP   NC, .d2
    LD   A, 255
.d2:
    ADD  A, A
    JP   NC, .d4
    LD   A, 255
.d4:
    LD   (eff_arg0), A
    CALL _oseb_sub_dispel_evil
    JP   _oseb_sub_turn_und_core

; ============================================================================
; Shared Effect Helpers
; ============================================================================

; Ensure proj_dir is 0..7; if 0xFF, prompt via tramp_modal_direction_prompt
_oseb_ensure_dir:
    LD   A, (proj_dir)
    CP   8
    JP   C, .ok
    CALL tramp_modal_direction_prompt
    RET  NC
    LD   (proj_dir), A
.ok:
    SCF
    RET

; Advance (B=y, C=x) one step in (proj_dir)
_oseb_step_bc:
    PUSH HL
    PUSH DE
    LD   A, (proj_dir)
    AND  0x07
    LD   E, A
    LD   D, 0
    LD   HL, dir_dx
    ADD  HL, DE
    LD   A, C
    ADD  A, (HL)
    LD   C, A
    LD   HL, dir_dy
    ADD  HL, DE
    LD   A, B
    ADD  A, (HL)
    LD   B, A
    POP  DE
    POP  HL
    RET

; Trace ray from player in (proj_dir) up to range 20 to first monster
_oseb_trace_mon:
    LD   A, (abi_player_y)
    LD   B, A
    LD   A, (abi_player_x)
    LD   C, A
    LD   D, 20
.lp:
    CALL _oseb_step_bc
    PUSH DE
    CALL map_get_tile
    POP  DE
    JP   C, .miss
    PUSH AF
    CALL tile_is_walkable_a
    JP   NC, .miss_pop
    POP  AF
    AND  FLAG_OCCUPIED
    JP   NZ, .hit
    DEC  D
    JP   NZ, .lp
    JP   .miss
.miss_pop:
    POP  AF
.miss:
    OR   A
    RET
.hit:
    JP   monster_find_at

_oseb_apply_bolt_dmg:
    LD   H, 3                   ; bit 0 = hit_msg, bit 1 = wake_on_survive
    JP   _oseb_apply_dmg_common
_oseb_apply_silent_surv_dmg:
    LD   H, 2                   ; silent survive, wakes
    JP   _oseb_apply_dmg_common
_oseb_apply_ball_dmg:
    LD   H, 0                   ; silent survive, no monster_wake
_oseb_apply_dmg_common:
    ; B = slot, A = elem, DE = base_dmg, H = hit_msg_flag
    PUSH HL                     ; [hit_msg_flag]
    PUSH BC
    PUSH AF
    PUSH DE
    LD   A, B
    CALL monster_get_ptr        ; HL = mon_ptr (preserves B)
    POP  DE
    JP   C, .bad_slot
    POP  AF
    POP  BC                     ; B = slot, A = elem, DE = base_dmg, HL = mon_ptr

    PUSH HL                     ; [mon_ptr, hit_msg_flag]
    INC  HL
    INC  HL
    LD   C, (HL)                ; C = cr_type
    PUSH BC                     ; [slot/type, mon_ptr, hit_msg_flag]
    CALL _oseb_scale_dmg        ; DE = scaled_dmg
    POP  BC                     ; B = slot, C = cr_type
    POP  HL                     ; HL = mon_ptr

    PUSH BC                     ; [slot/type, hit_msg_flag]
    CALL _oseb_sub_mon_hp_no_wake ; CF=1 killed, CF=0 alive
    POP  BC                     ; B = slot, C = cr_type
    POP  HL                     ; H = hit_msg_flag
    JP   C, .killed

    LD   A, H
    AND  0x02
    JP   Z, .chk_hit_msg
    PUSH BC
    PUSH HL
    LD   A, B
    CALL monster_wake
    POP  HL
    POP  BC
.chk_hit_msg:
    LD   A, H
    AND  0x01
    RET  Z

    ; Bolt hit message: "Your spell hits the <name>."
    PUSH BC
    LD   A, HSTR_EB_SPELL_HITS
    LD   DE, line_buf
    CALL huff_decode_string
    LD   HL, line_buf
.fnul_h:
    LD   A, (HL)
    OR   A
    JP   Z, .app_h
    INC  HL
    JP   .fnul_h
.app_h:
    EX   DE, HL
    LD   HL, _oseb_s_the_lc
    CALL _oseb_strcpy
    POP  BC
    LD   A, C
    CALL monster_get_name_ptr
    CALL _oseb_strcpy
    LD   A, '.'
    LD   (DE), A
    INC  DE
    XOR  A
    LD   (DE), A
    LD   HL, line_buf
    JP   msg_print_str

.killed:
    PUSH BC
    LD   DE, line_buf
    LD   HL, _oseb_s_slay_p
    CALL _oseb_strcpy
    LD   A, C
    CALL monster_get_name_ptr
    CALL _oseb_strcpy
    LD   A, '.'
    LD   (DE), A
    INC  DE
    XOR  A
    LD   (DE), A
    LD   HL, line_buf
    CALL msg_print_str
    POP  BC
    LD   A, B
    JP   tramp_modal_kill_monster

.bad_slot:
    POP  AF
    POP  BC
    POP  HL
    RET

; Subtract DE from MX_HP_LO/HI of mon_ptr HL without waking or printing.
_oseb_sub_mon_hp_no_wake:
    INC  HL
    INC  HL
    INC  HL                     ; MX_HP_LO
    LD   A, (HL)
    SUB  E
    LD   (HL), A
    INC  HL
    LD   A, (HL)
    SBC  A, D
    LD   (HL), A
    JP   C, .killed
    OR   A
    JP   NZ, .alive
    DEC  HL
    LD   A, (HL)
    OR   A
    JP   Z, .killed
.alive:
    OR   A
    RET
.killed:
    SCF
    RET

; Scale DE by elem A (ELEM_*) and ball_harm vs monster cr_type C
_oseb_scale_dmg:
    OR   A
    JP   Z, .chk_harm           ; ELEM_NONE
    LD   B, A                   ; B = elem

    LD   H, 0
    CP   ELEM_FROST
    JP   NZ, .c_fire
    LD   H, CD_FROST
    LD   B, MS_BREATH_FROST
    JP   .do_elem
.c_fire:
    CP   ELEM_FIRE
    JP   NZ, .c_psn
    LD   H, CD_FIRE
    LD   B, MS_BREATH_FIRE
    JP   .do_elem
.c_psn:
    CP   ELEM_POISON
    JP   NZ, .c_acd
    LD   H, CD_POISON
    LD   B, MS_BREATH_GAS
    JP   .do_elem
.c_acd:
    CP   ELEM_LIGHTNING
    JP   Z, .c_lit
    CP   ELEM_ACID
    JP   NZ, .chk_harm
    LD   H, CD_ACID
    LD   B, MS_BREATH_ACID
    JP   .do_elem
.c_lit:
    LD   H, CD_LIGHT            ; M8 Lightning Bolt 2x vs CD_LIGHT
    LD   B, MS_BREATH_LIGHTNING

.do_elem:
    PUSH DE
    PUSH HL
    LD   HL, cr_cdefense
    LD   A, C
    CALL hl_add_a
    LD   A, (HL)
    POP  HL
    POP  DE
    AND  H
    JP   Z, .chk_breath_res
    EX   DE, HL
    ADD  HL, HL
    EX   DE, HL
    JP   .chk_harm

.chk_breath_res:
    PUSH DE
    LD   HL, cr_spell_flags
    LD   A, C
    CALL hl_add_a
    LD   A, (HL)
    AND  MSF_BREATH
    JP   Z, .no_res
    LD   HL, cr_spell_chance
    LD   A, C
    CALL hl_add_a
    LD   A, (HL)
    POP  DE
    RRCA
    RRCA
    RRCA
    RRCA
    AND  0x07
    CP   B
    JP   Z, .div4
    CP   MS_BREATH_ALL
    JP   NZ, .chk_harm
.div4:
    CALL _oseb_shr_de
    CALL _oseb_shr_de
    JP   .chk_harm
.no_res:
    POP  DE

.chk_harm:
    LD   A, (ball_harm)
    OR   A
    RET  Z
    LD   B, A
    PUSH DE
    LD   HL, cr_mflags
    LD   A, C
    CALL hl_add_a
    LD   A, (HL)
    POP  DE
    AND  B
    RET  Z
    EX   DE, HL
    ADD  HL, HL
    EX   DE, HL
    RET

_oseb_shr_de:
    LD   A, D
    OR   A
    RRA
    LD   D, A
    LD   A, E
    RRA
    LD   E, A
    RET

; Try to sleep monster slot A
_oseb_try_sleep:
    CALL _oseb_get_live_mon
    JP   C, .fail
    CALL _oseb_get_cr_cdef      ; B=cr_type, D=cdefense, E=cr_level
    PUSH AF
    LD   A, D
    AND  CD_NO_SLEEP
    JP   NZ, .imm_pop
    PUSH DE
    LD   A, 40
    CALL rng_range
    INC  A
    POP  DE
    CP   E
    JP   C, .imm_pop
    POP  AF
    LD   B, 255
    CALL monster_apply_sleep
    SCF
    RET
.imm_pop:
    POP  AF
.fail:
    OR   A
    RET

; Try polymorph on slot A
_oseb_try_poly_slot:
    CALL _oseb_get_live_mon
    RET  C
    CALL _oseb_get_cr_cdef      ; B=cr_type, E=cr_level
    PUSH AF
    LD   A, B
    CALL monster_is_balrog_slot
    JP   Z, .res_pop
    LD   A, E
    CP   MONS_LEVEL_MAX + 1
    JP   NC, .res_pop
    PUSH DE
    LD   A, 40
    CALL rng_range
    POP  DE
    CP   E
    JP   C, .res_pop
    POP  AF
    JP   _oseb_do_poly_slot
.res_pop:
    POP  AF
    LD   A, B
    JP   _oseb_print_unaffected

_oseb_do_poly_slot:
    ; A = slot, HL = mon_ptr
    LD   C, (HL)                ; MX_X
    INC  HL
    LD   B, (HL)                ; MX_Y
    PUSH BC                     ; save y, x across monster_remove
    CALL monster_remove
    CALL pick_any_creature_type ; A = new cr_type
    POP  BC                     ; B = y, C = x
    JP   monster_spawn_awake

; Return CF=0, HL=mon_ptr if slot A is valid & occupied (!EMPTY_SLOT); preserves A, BC, DE
_oseb_get_live_mon:
    CALL monster_get_ptr
    RET  C
    PUSH BC
    LD   B, A                   ; save slot
    PUSH HL
    INC  HL
    INC  HL
    LD   A, (HL)                ; MX_TYPE
    POP  HL
    CP   EMPTY_SLOT
    LD   A, B                   ; restore slot
    POP  BC
    JP   Z, .empty
    OR   A                      ; CF = 0
    RET
.empty:
    SCF
    RET

; Read cr_type -> B, cr_cdefense -> D, cr_level -> E for mon_ptr HL (preserves A, HL)
_oseb_get_cr_cdef:
    PUSH AF
    PUSH HL
    INC  HL
    INC  HL
    LD   B, (HL)                ; cr_type
    LD   E, B
    LD   D, 0
    LD   HL, cr_level
    ADD  HL, DE
    LD   C, (HL)                ; level
    LD   HL, cr_cdefense
    ADD  HL, DE
    LD   D, (HL)                ; cdefense
    LD   E, C                   ; level
    POP  HL
    POP  AF
    RET

; VMS/Umoria distance from mon_ptr HL to (abi_player_x/y) -> A (preserves C, HL)
_oseb_dist_to_player:
    PUSH DE
    LD   E, (HL)                ; mx
    INC  HL
    LD   D, (HL)                ; my
    DEC  HL
    CALL _oseb_dist_de_player   ; A = max(dx, dy), E = min(dx, dy)
    LD   D, A
    LD   A, E
    OR   A
    RRA                         ; floor(min / 2)
    ADD  A, D                   ; max + floor(min / 2)
    JP   NC, .done
    LD   A, 0xFF
.done:
    POP  DE
    RET

; Chebyshev distance from (D=y, E=x) to player -> A = max(dx, dy), E = min(dx, dy) (preserves C, HL)
_oseb_dist_de_player:
    LD   A, (abi_player_x)
    SUB  E
    JP   NC, .dxp
    CPL
    INC  A
.dxp:
    LD   E, A                   ; E = dx
    LD   A, (abi_player_y)
    SUB  D
    JP   NC, .dyp
    CPL
    INC  A
.dyp:
    CP   E                      ; A = dy, E = dx
    RET  NC                     ; A >= E: A = max, E = min
    LD   D, A
    LD   A, E                   ; A = max = dx
    LD   E, D                   ; E = min = dy
    RET

; Clear door_state entry at (B=y, C=x) if present (preserves B, C)
_oseb_clear_door_state_at:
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

; Find first floor item at (B=y, C=x) -> CF=1 A=slot, CF=0 none (preserves B, C)
_oseb_find_fi_at:
    LD   E, 0
.lp:
    LD   HL, fi_item_id
    LD   A, E
    CALL hl_add_a
    LD   A, (HL)
    CP   FI_EMPTY
    JP   Z, .nx
    LD   HL, fi_x
    LD   A, E
    CALL hl_add_a
    LD   A, (HL)
    CP   C
    JP   NZ, .nx
    LD   HL, fi_y
    LD   A, E
    CALL hl_add_a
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

; Remove trap entry matching (B=y, C=x) from trap_x/trap_y (preserves B, C)
_oseb_remove_trap_at:
    LD   A, (trap_count)
    OR   A
    RET  Z
    LD   E, 0
.lp:
    LD   HL, trap_x
    LD   A, E
    CALL hl_add_a
    LD   A, (HL)
    CP   C
    JP   NZ, .nxt
    LD   HL, trap_y
    LD   A, E
    CALL hl_add_a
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
    LD   D, 0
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

; Print "The <monster name><suffix_DE>"
_oseb_print_unaffected:
    LD   DE, _oseb_s_unaff
_oseb_print_mon_msg:
    PUSH DE
    CALL monster_get_name_ptr   ; HL = ASCII name
    LD   DE, temp_str_buf
    PUSH HL
    LD   HL, _oseb_s_the
    CALL _oseb_strcpy
    POP  HL
    CALL _oseb_strcpy
    POP  HL
    CALL _oseb_strcpy
    XOR  A
    LD   (DE), A
    LD   HL, temp_str_buf
    JP   msg_print_str

_oseb_strcpy:
    LD   A, (HL)
    OR   A
    JP   Z, .done
    LD   (DE), A
    INC  HL
    INC  DE
    JP   _oseb_strcpy
.done:
    LD   (DE), A
    RET

; ============================================================================
; Strings
; ============================================================================
_oseb_s_the:      DB "The ", 0
_oseb_s_the_lc:   DB " the ", 0
_oseb_s_slay_p:   DB "You have slain the ", 0
_oseb_s_unaff:    DB " is unaffected.", 0
_oseb_s_shud:     DB " shudders.", 0
_oseb_s_diss:     DB " dissolves!", 0
_oseb_s_runs:     DB " runs frantically!", 0
_oseb_s_slow:     DB "It slows.", 0
_oseb_s_slp_ok:   DB "A monster falls asleep.", 0
_oseb_s_slp_no:   DB "A monster is unaffected.", 0
_oseb_s_det_evil: DB "You sense the presence of evil!", 0
_oseb_s_no_evil:  DB "You sense no evil nearby.", 0
_oseb_s_no_mon:   DB "You sense no creatures nearby.", 0
_oseb_s_det_tr:   DB "You sense treasure nearby.", 0
_oseb_s_det_ob:   DB "You sense objects nearby.", 0
_oseb_s_blow:     DB "There is a bright flash of light.", 0

ovl_end:
    ASSERT_OVL_FIT ovl_start, ovl_end

    SAVEBIN "ovl_spell_eff_b.ovl", ovl_start, ovl_end - ovl_start
