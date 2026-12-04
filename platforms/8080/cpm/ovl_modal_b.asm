; ============================================================================
; ovl_modal_b.asm — Population, Wanderer Spawn, XP Award & Run Area-Affect
;                   (OVL_MODAL_B = 21, DAT slot 26)
; ============================================================================
; Fixed vector jump table at OVL_WINDOW_BASE (0x5600):
;   +0 : JP ovl_modal_b_populate_town
;   +3 : JP ovl_modal_b_populate_dungeon
;   +6 : JP ovl_modal_b_place_wanderer
;   +9 : JP ovl_modal_b_award_xp       (HL = 16-bit XP; 0 triggers leveldown check)
;   +12: JP ovl_modal_b_run_area_affect -> CF=1 stop running, CF=0 continue
; ============================================================================
; ABI / Contract Invariants:
;   - Zero cross-overlay direct calls (only resident core/* symbols via main_exp.inc).
;   - Pure Intel 8080 assembly (zero Z80-only instructions, 0xNN hex syntax).
;   - Assembled with sjasmplus v1.24.0 (DEVICE NOSLOT64K).
; ============================================================================

    DEVICE NOSLOT64K

    INCLUDE "memory.inc"
    INCLUDE "defs.inc"
    INCLUDE "dat_toc.inc"
    DEFINE HUFF_CONSTS_ONLY 1
    INCLUDE "huff_ascii.inc"
    UNDEFINE HUFF_CONSTS_ONLY
    IFNDEF CATALOG_COUNT
    DEFINE MONSTER_IDX_CONSTS_ONLY 1
    INCLUDE "monster_idx_z80.inc"
    UNDEFINE MONSTER_IDX_CONSTS_ONLY
    ENDIF
    INCLUDE "main_exp.inc"

    ORG  OVL_WINDOW_BASE

ovl_start:
    JP   ovl_modal_b_populate_town    ; +0
    JP   ovl_modal_b_populate_dungeon ; +3
    JP   ovl_modal_b_place_wanderer   ; +6
    JP   ovl_modal_b_award_xp         ; +9
    JP   ovl_modal_b_run_area_affect  ; +12

; ============================================================================
; Overlay-local transient scratch & lookup tables
; ============================================================================
_omb_run_dir_tmp:   DB 0
_omb_run_cyc:       DB 0
_omb_run_px:        DB 0
_omb_run_py:        DB 0
_omb_r_tx:          DB 0
_omb_r_ty:          DB 0
_omb_r_scan:        DB 0
_omb_r_end:         DB 0
_omb_r_dira:        DB 0
_omb_r_dirb:        DB 0
_omb_r_check:       DB 0
_omb_r_found:       DB 0

_omb_tmp24:         DB 0, 0, 0
_omb_pop_rem:       DB 0
_omb_grp_rem:       DB 0
_omb_sr_fixed:      DB 0
_omb_sr_type:       DB 0
_omb_sr_cnt:        DW 0
_omb_rx:            DB 0
_omb_ry:            DB 0
_omb_rw:            DB 0
_omb_rh:            DB 0

_omb_run_cycle:
    DB   7, 3, 5, 0, 4, 2, 6, 1, 7, 3, 5, 0
_omb_run_home:
    DB   3, 7, 5, 9, 4, 2, 6, 8

; ============================================================================
; +0: ovl_modal_b_populate_town — Spawn 4-7 random townspeople (types 32..39)
; ============================================================================
ovl_modal_b_populate_town:
    LD   HL, monster_table
    LD   BC, MAX_MONSTERS * MONSTER_ENTRY_SIZE
    LD   A, EMPTY_SLOT
    CALL memset_hl_bc_a
    XOR  A
    LD   (zp_mon_count), A
    LD   (abi_mon_count), A
    CALL catalog_init_town_creatures
    LD   A, 4
    CALL rng_range
    ADD  A, 4                   ; 4..7 townspeople (core/6502/monster.s:1170)
    LD   D, A
.town_lp:
    LD   A, D
    OR   A
    JP   Z, .town_done
    LD   E, 64                  ; retry budget per townie
.town_try:
    PUSH DE
    LD   A, 64
    CALL rng_range
    INC  A
    LD   C, A                   ; x in 1..64
    LD   A, 20
    CALL rng_range
    INC  A
    LD   B, A                   ; y in 1..20

    ; Dist > 2 from (TOWN_START_X, TOWN_START_Y)
    LD   A, C
    SUB  TOWN_START_X
    JP   NC, .tdx
    CPL
    INC  A
.tdx:
    LD   H, A
    LD   A, B
    SUB  TOWN_START_Y
    JP   NC, .tdy
    CPL
    INC  A
.tdy:
    CP   H
    JP   NC, .tmax
    LD   A, H
.tmax:
    CP   3
    JP   C, .town_retry

    CALL store_door_lookup      ; must NOT be a store door
    JP   C, .town_retry

    CALL map_get_tile
    JP   C, .town_retry
    AND  (TILE_TYPE_MASK | FLAG_OCCUPIED)
    JP   NZ, .town_retry

    LD   A, TOWN_CREATURE_COUNT
    CALL rng_range              ; preserves BC
    ADD  A, TOWN_CREATURE_BASE
    CALL monster_spawn_one      ; A=cr_type, B=y, C=x -> CF=1, A=slot
    JP   NC, .town_retry

    POP  DE
    JP   .town_next

.town_retry:
    POP  DE
    DEC  E
    JP   NZ, .town_try

.town_next:
    DEC  D
    JP   .town_lp

.town_done:
    OR   A
    RET

; ============================================================================
; +3: ovl_modal_b_populate_dungeon — Populate win boss, dungeon floor monsters & rooms
; ============================================================================
ovl_modal_b_populate_dungeon:
    CALL catalog_reset_slots

    ; Place win boss BEFORE normal dungeon monster spawn loop on dlvl >= 50 && !WINNER
    ; so Evil Iggy / Balrog always gets a species slot even if 32 normal species spawn.
.chk_win_mon:
    LD   A, (abi_player_dlvl)
    CP   CAT_WIN_LEVEL
    JP   C, .win_done
    LD   A, (zp_game_flags)
    AND  GAME_FLAG_WINNER
    JP   NZ, .win_done

    LD   A, 2
    CALL rng_range
    OR   A
    LD   DE, CATALOG_BALROG_ID
    JP   NZ, .win_id_ok
    LD   DE, CATALOG_IGGY_ID
.win_id_ok:
    CALL catalog_slot_for_id    ; A = cr_type (0..31)
    LD   (_omb_sr_type), A
    LD   D, 32
.win_try:
    PUSH DE
    XOR  A
    CALL find_random_floor      ; CF=1, B=y, C=x
    POP  DE
    JP   NC, .win_next
    CALL _omb_cheb_player
    CP   MONS_MAX_SIGHT + 1
    JP   NC, .win_spawn
.win_next:
    DEC  D
    JP   NZ, .win_try
    JP   .win_done              ; core/6502/monster_catalog.s: abort if all 32 tries fail
.win_spawn:
    LD   A, (_omb_sr_type)
    CALL monster_spawn_awake

.win_done:
    ; Base count = randint(8) + 14 + clamp(dlvl/3, 2, 10), capped <= MAX_MONSTERS - CAT_GEN_RESERVE (42)
    LD   A, (abi_player_dlvl)
    LD   L, A
    LD   E, 0                   ; L / 3
.div3:
    LD   A, L
    CP   3
    JP   C, .div3_done
    SUB  3
    LD   L, A
    INC  E
    JP   .div3
.div3_done:
    LD   A, E
    CP   2
    JP   NC, .c_lo
    LD   A, 2
.c_lo:
    CP   11
    JP   C, .c_hi
    LD   A, 10
.c_hi:
    ADD  A, 14
    LD   B, A
    LD   A, 8
    CALL rng_range
    INC  A
    ADD  A, B
    LD   (_omb_pop_rem), A

.pop_lp:
    LD   A, (zp_mon_count)
    CP   MAX_MONSTERS - CAT_GEN_RESERVE
    JP   NC, .special_rooms
    LD   A, (_omb_pop_rem)
    OR   A
    JP   Z, .special_rooms
    DEC  A
    LD   (_omb_pop_rem), A

    XOR  A                      ; unlimited map range
    CALL find_random_floor      ; CF=1, B=y, C=x
    JP   NC, .pop_lp
    LD   A, B
    LD   (_omb_ry), A
    LD   A, C
    LD   (_omb_rx), A
    PUSH BC
    CALL pick_creature_type     ; A = cr_type (clobbers BC)
    POP  BC
    LD   (_omb_sr_type), A
    CALL monster_spawn_one      ; A=cr_type, B=y, C=x -> CF=1, A=slot
    JP   NC, .pop_lp

    ; Check CF_GROUP pack mates (1..3 adjacent)
    LD   A, (_omb_sr_type)
    LD   E, A
    LD   D, 0
    LD   HL, cr_mflags
    ADD  HL, DE
    LD   A, (HL)
    AND  CF_GROUP
    JP   Z, .pop_lp
    LD   A, 3
    CALL rng_range
    INC  A
    LD   (_omb_grp_rem), A
.grp_lp:
    LD   A, (_omb_grp_rem)
    OR   A
    JP   Z, .pop_lp
    DEC  A
    LD   (_omb_grp_rem), A
    LD   A, (_omb_ry)
    LD   B, A
    LD   A, (_omb_rx)
    LD   C, A
    CALL find_adjacent_empty_tile ; B=y, C=x -> CF=1, B=ny, C=nx
    JP   NC, .pop_lp
    LD   A, (_omb_sr_type)
    CALL monster_spawn_one
    JP   NC, .pop_lp
    JP   .grp_lp

.special_rooms:
    LD   A, (room_count)
    OR   A
    JP   Z, .pop_done
    LD   B, A
    LD   C, 0                   ; room index
.sr_lp:
    PUSH BC
    LD   B, 0
    LD   HL, room_type
    ADD  HL, BC
    LD   A, (HL)
    OR   A
    JP   Z, .sr_next
    CP   RT_PIT
    JP   Z, .do_pit
    CP   RT_NEST
    JP   Z, .do_nest
    JP   .sr_next

.do_pit:
    CALL pick_creature_type
    LD   (_omb_sr_type), A
    LD   A, 5
    CALL rng_range
    ADD  A, 4                   ; 4..8
    LD   B, A
    LD   A, 1
    CALL _omb_fill_room_mons
    JP   .sr_next

.do_nest:
    LD   A, (abi_player_dlvl)
    PUSH AF
    SUB  2
    JP   C, .n_dl1
    OR   A
    JP   NZ, .n_dl_ok
.n_dl1:
    LD   A, 1
.n_dl_ok:
    LD   (abi_player_dlvl), A
    LD   A, 4
    CALL rng_range
    ADD  A, 3                   ; 3..6
    LD   B, A
    XOR  A
    CALL _omb_fill_room_mons
    POP  AF
    LD   (abi_player_dlvl), A

.sr_next:
    POP  BC
    INC  C
    DEC  B
    JP   NZ, .sr_lp

.pop_done:
    OR   A
    RET

; ============================================================================
; +6: ovl_modal_b_place_wanderer — MON-039 ambient wanderer (>20 dist, count<26)
; ============================================================================
ovl_modal_b_place_wanderer:
    LD   A, (zp_mon_count)
    CP   MAX_MONSTERS - CAT_GEN_RESERVE
    JP   NC, .no_spawn

    LD   D, 32
.w_try:
    PUSH DE
    XOR  A
    CALL find_random_floor      ; CF=1, B=y, C=x
    POP  DE
    JP   NC, .w_next
    CALL _omb_cheb_player
    CP   MONS_MAX_SIGHT + 1
    JP   C, .w_next

    PUSH BC
    CALL pick_creature_type     ; handles dlvl==0 town vs dungeon (clobbers BC)
    POP  BC
    CALL monster_spawn_awake
    JP   NC, .no_spawn
    LD   HL, zp_dirty_count
    INC  (HL)
    SCF
    RET

.w_next:
    DEC  D
    JP   NZ, .w_try

.no_spawn:
    OR   A
    RET

; ============================================================================
; +9: ovl_modal_b_award_xp — Add 16-bit HL XP to PL_XP, update PL_MAX_XP, levelup
; ============================================================================
ovl_modal_b_award_xp:
    LD   A, H
    OR   L
    PUSH AF                     ; Z=1 iff called with HL==0 (XP drain / recalc)
    LD   E, 0
    CALL _omb_add_xp_24
    POP  AF
    CALL Z, _omb_check_leveldown
    RET

; ============================================================================
; +12: ovl_modal_b_run_area_affect — UMoria CJS newly-adjacent check (player_run.s)
; Output: CF = 1 -> stop running, CF = 0 -> continue running
; ============================================================================
ovl_modal_b_run_area_affect:
    LD   A, (zp_eff_blind)
    OR   A
    RET  NZ                     ; CF = 0 from OR A -> blind: keep running

.ra_setup:
    LD   A, (run_prev_dir)
    AND  7
    LD   E, A
    LD   D, 0
    LD   HL, _omb_run_home
    ADD  HL, DE
    LD   B, (HL)                ; home index
    LD   A, B
    LD   (_omb_run_cyc), A
    LD   (_omb_r_scan), A
    LD   (_omb_r_end), A
    LD   A, E
    CP   4
    JP   C, .ra_cardinal
    LD   HL, _omb_r_scan
    DEC  (HL)
    LD   HL, _omb_r_end
    INC  (HL)
.ra_cardinal:
    LD   HL, _omb_r_scan
    DEC  (HL)
    LD   HL, _omb_r_end
    INC  (HL)
    LD   A, 0xFF
    LD   (_omb_r_dira), A
    LD   (_omb_r_dirb), A
    CALL _omb_run_base_player

.ra_scan:
    LD   A, (_omb_r_scan)
    CALL _omb_run_cyc_lookup
    LD   (_omb_run_dir_tmp), A
    CALL _omb_run_classify
    JP   C, .ra_stop            ; visible item, door, stair, trap, monster -> stop
    LD   E, A                   ; E = 0 closed, 1 open

    LD   A, (run_flags)
    AND  RUNF_OPEN
    JP   Z, .ra_corridor

    ; Open room/edge running: track left/right flank wall transitions
    LD   HL, _omb_run_cyc
    LD   A, (_omb_r_scan)
    CP   (HL)
    JP   Z, .ra_next            ; skip center dir
    LD   C, RUNF_BREAK_RIGHT
    JP   C, .ra_side_mask
    LD   C, RUNF_BREAK_LEFT
.ra_side_mask:
    LD   B, C                   ; B = side mask
    LD   A, E
    OR   A
    JP   Z, .ra_side_closed
    LD   A, (run_flags)
    AND  B
    JP   NZ, .ra_stop           ; previously broken side opened again -> stop
    JP   .ra_next
.ra_side_closed:
    LD   A, B
    XOR  (RUNF_BREAK_LEFT | RUNF_BREAK_RIGHT)
    LD   HL, run_flags
    AND  (HL)
    JP   NZ, .ra_stop           ; opposite side already closed earlier -> stop
    LD   A, (HL)
    OR   B
    LD   (HL), A
    JP   .ra_next

.ra_corridor:
    LD   A, E
    OR   A
    JP   Z, .ra_next            ; closed -> keep scanning
    LD   A, (_omb_r_dira)
    OR   A
    JP   P, .ra_second
    LD   A, (_omb_run_dir_tmp)
    LD   (_omb_r_dira), A
    JP   .ra_next
.ra_second:
    LD   A, (_omb_r_dirb)
    OR   A
    JP   P, .ra_stop            ; 3rd open direction -> junction, stop
    LD   A, (_omb_r_scan)
    DEC  A
    CALL _omb_run_cyc_lookup
    LD   HL, _omb_r_dira
    CP   (HL)
    JP   NZ, .ra_stop           ; non-adjacent open directions -> stop
    LD   A, (_omb_run_dir_tmp)
    CP   4
    JP   C, .ra_new_straight
    LD   (_omb_r_dirb), A
    LD   A, (_omb_r_scan)
    SUB  2
    CALL _omb_run_cyc_lookup
    LD   (_omb_r_check), A
    JP   .ra_next
.ra_new_straight:
    LD   B, (HL)                ; old dir_a -> dir_b (diagonal)
    LD   (_omb_r_dira), A
    LD   A, B
    LD   (_omb_r_dirb), A
    LD   A, (_omb_r_scan)
    INC  A
    CALL _omb_run_cyc_lookup
    LD   (_omb_r_check), A

.ra_next:
    LD   HL, _omb_r_scan
    INC  (HL)
    LD   A, (_omb_r_end)
    CP   (HL)
    JP   NC, .ra_scan

    ; Scan finished: evaluate corridor directions / corners
    LD   A, (run_flags)
    AND  RUNF_OPEN
    JP   NZ, .ra_cont
    LD   A, (_omb_r_dirb)
    OR   A
    JP   P, .ra_corner
    LD   A, (_omb_r_dira)
    OR   A
    JP   M, .ra_cont            ; 0 open dirs -> next step will hit dead-end
    LD   (zp_run_dir), A
    LD   (run_prev_dir), A
.ra_cont:
    OR   A                      ; CF=0 continue
    RET

.ra_corner:
    ; Step base to player + dir_a
    LD   A, (_omb_r_dira)
    CALL _omb_dir_delta         ; B = py+dy, C = px+dx
    LD   L, C
    LD   H, B
    LD   (_omb_r_tx), HL
    LD   A, (_omb_r_dira)
    CALL _omb_run_wall
    JP   NC, .ra_potential
    LD   A, (_omb_r_check)
    CALL _omb_run_wall
    JP   NC, .ra_potential
    ; Known corner: cut diagonally along dir_b
    LD   A, (_omb_r_dirb)
    LD   (zp_run_dir), A
    LD   (run_prev_dir), A
    JP   .ra_cont

.ra_potential:
    LD   A, (_omb_r_dira)
    CALL _omb_run_nothing
    JP   NC, .ra_stop
    LD   A, (_omb_r_dirb)
    CALL _omb_run_nothing
    JP   NC, .ra_stop
    LD   A, (_omb_r_dira)
    LD   (zp_run_dir), A
    LD   A, (_omb_r_dirb)
    LD   (run_prev_dir), A
    JP   .ra_cont

.ra_stop:
    SCF
    RET

; ============================================================================
; Private CJS Run Helpers
; ============================================================================
_omb_dir_delta:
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
    RET

_omb_run_cyc_lookup:
    LD   E, A
    LD   D, 0
    LD   HL, _omb_run_cycle
    ADD  HL, DE
    LD   A, (HL)
    RET

_omb_run_base_player:
    LD   HL, (abi_player_x)
    LD   (_omb_r_tx), HL
    RET

_omb_run_get_tile:
    LD   E, A
    LD   D, 0
    LD   HL, dir_dx
    ADD  HL, DE
    LD   A, (_omb_r_tx)
    ADD  A, (HL)
    LD   (_omb_run_px), A
    LD   C, A
    CP   MAP_COLS
    JP   NC, .oob
    LD   HL, dir_dy
    ADD  HL, DE
    LD   A, (_omb_r_ty)
    ADD  A, (HL)
    LD   (_omb_run_py), A
    LD   B, A
    CP   MAP_ROWS
    JP   NC, .oob
    CALL map_get_tile
    JP   C, .oob
    LD   (_omb_r_found), A
    RET
.oob:
    LD   A, TILE_WALL_H | FLAG_VISITED
    LD   (_omb_r_found), A
    RET

_omb_run_tile_displayed:
    LD   A, (zp_eff_blind)
    OR   A
    JP   NZ, .no
    LD   A, (abi_player_dlvl)
    OR   A
    JP   Z, .yes
    LD   A, (_omb_r_found)
    AND  FLAG_VISITED
    JP   NZ, .yes
    LD   A, (inv_item_id + EQUIP_LIGHT)
    INC  A
    JP   Z, .rad_ok
    LD   A, (inv_p1 + EQUIP_LIGHT)
    OR   A
    JP   Z, .no
.rad_ok:
    LD   A, (abi_light_rad)
    LD   B, A                   ; B = effective light radius
    LD   HL, (abi_player_x)     ; L=px, H=py
    LD   A, (_omb_run_px)
    SUB  L
    JP   NC, .dx_p
    CPL
    INC  A
.dx_p:
    LD   C, A
    LD   A, (_omb_run_py)
    SUB  H
    JP   NC, .dy_p
    CPL
    INC  A
.dy_p:
    CP   C
    JP   NC, .got_d
    LD   A, C
.got_d:
    CP   B
    JP   Z, .in_rad
    JP   NC, .no
.in_rad:
    CP   2
    JP   C, .yes                ; dist <= 1 from player is always LOS-clear
    LD   E, L
    LD   D, H
    LD   HL, (_omb_run_px)      ; L=tx, H=ty
    LD   C, L
    LD   B, H
    JP   los_check
.yes:
    SCF
    RET
.no:
    OR   A
    RET

_omb_run_terrain_class:
    LD   A, (_omb_r_found)
    AND  TILE_TYPE_MASK
    JP   Z, .open
    CP   TILE_DOOR_OPEN
    JP   C, .wall
    CP   TILE_MAGMA
    JP   C, .obj
    CP   TILE_TRAP
    JP   Z, .obj
.wall:
    XOR  A
    SCF
    RET
.obj:
    LD   A, 0xFF
    OR   A
    RET
.open:
    LD   A, 1
    OR   A
    RET

_omb_run_mon_visible:
    CALL monster_find_at
    JP   NC, .none
    PUSH AF
    CALL monster_update_visibility_one
    POP  AF
    CALL monster_get_ptr
    LD   DE, MX_FLAGS
    ADD  HL, DE
    LD   A, (HL)
    AND  MF_VISIBLE
    RET
.none:
    XOR  A
    RET

_omb_run_wall:
    CALL _omb_run_get_tile
    CALL _omb_run_tile_displayed
    RET  NC
    JP   _omb_run_terrain_class

_omb_run_nothing:
    CALL _omb_run_get_tile
    CALL _omb_run_tile_displayed
    CCF
    RET  NC                     ; displayed -> CF=0
    LD   A, (_omb_r_found)
    AND  FLAG_OCCUPIED
    JP   Z, .blank
    LD   HL, (_omb_run_px)
    LD   C, L
    LD   B, H
    CALL _omb_run_mon_visible
    JP   NZ, .not_blank
.blank:
    SCF
    RET
.not_blank:
    OR   A
    RET

_omb_run_classify:
    CALL _omb_run_get_tile
    CALL _omb_run_tile_displayed
    JP   NC, .open_unseen
    LD   A, (abi_player_dlvl)
    OR   A
    JP   NZ, .not_store
    LD   HL, (_omb_run_px)
    LD   C, L
    LD   B, H
    CALL store_door_lookup
    RET  C
.not_store:
    LD   A, (_omb_r_found)
    LD   B, A
    AND  FLAG_HAS_ITEM
    JP   NZ, .stop
    LD   A, B
    AND  FLAG_OCCUPIED
    JP   Z, .feat
    LD   HL, (_omb_run_px)
    LD   C, L
    LD   B, H
    CALL _omb_run_mon_visible
    JP   NZ, .stop
.feat:
    CALL _omb_run_terrain_class
    OR   A
    JP   M, .stop
    RET                         ; 0 or 1 with CF=0
.stop:
    SCF
    RET
.open_unseen:
    LD   A, 1
    OR   A
    RET

; ============================================================================
; Private Population & XP Helpers
; ============================================================================

; _omb_cheb_player — Chebyshev distance between (B=y, C=x) and player -> A.
; Preserves: BC, DE
_omb_cheb_player:
    LD   A, (abi_player_x)
    SUB  C
    JP   NC, .dx
    CPL
    INC  A
.dx:
    LD   H, A
    LD   A, (abi_player_y)
    SUB  B
    JP   NC, .dy
    CPL
    INC  A
.dy:
    CP   H
    RET  NC
    LD   A, H
    RET

; _omb_fill_room_mons — Spawn up to B monsters inside room C.
; Input: C = room_idx, B = count, A = 1 (fixed _omb_sr_type) or 0 (pick each)
_omb_fill_room_mons:
    LD   (_omb_sr_fixed), A
    LD   H, B
    LD   L, C
    LD   (_omb_sr_cnt), HL      ; L=room_idx, H=count
    LD   A, C
    LD   E, A
    LD   D, 0
    LD   HL, room_x
    ADD  HL, DE
    LD   A, (HL)
    LD   (_omb_rx), A
    LD   HL, room_y
    ADD  HL, DE
    LD   A, (HL)
    LD   (_omb_ry), A
    LD   HL, room_w
    ADD  HL, DE
    LD   A, (HL)
    OR   A
    RET  Z
    LD   (_omb_rw), A
    LD   HL, room_h
    ADD  HL, DE
    LD   A, (HL)
    OR   A
    RET  Z
    LD   (_omb_rh), A

.lp:
    LD   A, (zp_mon_count)
    CP   MAX_MONSTERS - CAT_GEN_RESERVE
    RET  NC
    LD   A, (_omb_sr_cnt + 1)
    OR   A
    RET  Z
    DEC  A
    LD   (_omb_sr_cnt + 1), A

    LD   A, (_omb_rw)
    CALL rng_range
    LD   HL, _omb_rx
    ADD  A, (HL)
    LD   C, A                   ; x in rx .. rx+rw-1
    LD   A, (_omb_rh)
    CALL rng_range
    LD   HL, _omb_ry
    ADD  A, (HL)
    LD   B, A                   ; y in ry .. ry+rh-1

    LD   A, (abi_player_x)
    CP   C
    JP   NZ, .chk_tile
    LD   A, (abi_player_y)
    CP   B
    JP   Z, .lp
.chk_tile:
    CALL map_get_tile
    JP   C, .lp
    AND  (TILE_TYPE_MASK | FLAG_OCCUPIED)
    JP   NZ, .lp

    LD   A, (_omb_sr_fixed)
    OR   A
    JP   NZ, .use_fixed
    PUSH BC
    CALL pick_creature_type     ; clobbers BC
    POP  BC
    JP   .spawn
.use_fixed:
    LD   A, (_omb_sr_type)
.spawn:
    CALL monster_spawn_one
    JP   .lp

; _omb_mul_bc_a — 16x8 unsigned BC * A -> 24-bit E:HL
_omb_mul_bc_a:
    LD   HL, 0
    LD   E, 0
    LD   D, A
    LD   A, 8
.lp:
    PUSH AF
    ADD  HL, HL
    LD   A, E
    RLA
    LD   E, A
    LD   A, D
    ADD  A, A
    LD   D, A
    JP   NC, .nx
    ADD  HL, BC
    JP   NC, .nx
    INC  E
.nx:
    POP  AF
    DEC  A
    JP   NZ, .lp
    RET

; _omb_div_24_b — Divide 24-bit E:HL by B (1..255) -> quotient E:HL, rem C
_omb_div_24_b:
    LD   D, 24
    LD   C, 0                   ; C = rem
.lp:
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
    LD   C, A
    DEC  D
    JP   NZ, .lp
    RET

; _omb_add_xp_24 — Add 24-bit E:HL to PL_XP_0..2, update PL_MAX_XP, check levelups.
_omb_add_xp_24:
    LD   A, (player_data + PL_XP_0)
    ADD  A, L
    LD   (player_data + PL_XP_0), A
    LD   A, (player_data + PL_XP_1)
    ADC  A, H
    LD   (player_data + PL_XP_1), A
    LD   A, (player_data + PL_XP_2)
    ADC  A, E
    JP   NC, .xp_ok
    LD   A, 0xFF
    LD   (player_data + PL_XP_0), A
    LD   (player_data + PL_XP_1), A
.xp_ok:
    LD   (player_data + PL_XP_2), A

.lvl_chk:
    LD   A, (player_data + PL_LEVEL)
    CP   40
    JP   NC, _omb_sync_exit
    CALL _omb_cmp_xp_thresh     ; CF=1 if PL_XP < _omb_tmp24
    JP   C, _omb_sync_exit

.do_lvlup:
    LD   HL, player_data + PL_LEVEL
    INC  (HL)
    CALL player_calc_hp
    LD   HL, (player_data + PL_MHP_LO)
    LD   (player_data + PL_HP_LO), HL
    CALL player_calc_combat
    LD   A, 1
    LD   (levelup_magic_pending), A

    ; Halve excess XP above _omb_tmp24
    LD   HL, (_omb_tmp24)
    EX   DE, HL
    LD   A, (player_data + PL_XP_2)
    LD   B, A
    LD   HL, (player_data + PL_XP_0)
    CALL sub_hl_de
    LD   A, (_omb_tmp24 + 2)
    LD   C, A
    LD   A, B
    SBC  A, C                   ; A:HL = excess24
    OR   A
    RRA
    LD   B, A
    LD   A, H
    RRA
    LD   H, A
    LD   A, L
    RRA
    LD   L, A
    LD   A, (player_data + PL_XP_FRAC_HI)
    RRA
    LD   (player_data + PL_XP_FRAC_HI), A
    LD   A, (player_data + PL_XP_FRAC_LO)
    RRA
    LD   (player_data + PL_XP_FRAC_LO), A
    ADD  HL, DE
    LD   A, B
    ADC  A, C
    LD   (player_data + PL_XP_0), HL
    LD   (player_data + PL_XP_2), A

    LD   A, HSTR_CMB_LVLUP
    LD   DE, line_buf
    CALL huff_decode_string
.lvl_tilde:
    LD   A, (DE)
    OR   A
    JP   Z, .lvl_num
    CP   '~'
    JP   Z, .lvl_num
    INC  DE
    JP   .lvl_tilde
.lvl_num:
    LD   A, (player_data + PL_LEVEL)
    CALL fmt_u8_dec
    LD   A, '.'
    LD   (DE), A
    INC  DE
    XOR  A
    LD   (DE), A
    LD   HL, line_buf
    CALL msg_print_str
    CALL sound_bell
    JP   .lvl_chk

_omb_sync_exit:
    LD   A, (player_data + PL_XP_2)
    LD   HL, player_data + PL_MAX_XP_2
    CP   (HL)
    JP   C, .max_ok
    JP   NZ, .upd_max2
    LD   A, (player_data + PL_XP_1)
    DEC  HL
    CP   (HL)
    JP   C, .max_ok
    JP   NZ, .upd_max2
    LD   A, (player_data + PL_XP_0)
    DEC  HL
    CP   (HL)
    JP   C, .max_ok
.upd_max2:
    LD   HL, player_data + PL_XP_0
    LD   DE, player_data + PL_MAX_XP_0
    LD   BC, 3
    CALL memcpy_hl_de_bc
.max_ok:
    CALL player_sync_to_abi
    JP   status_mark_dirty

; _omb_check_leveldown — Drop player level(s) when XP was drained below thresh(PL_LEVEL - 1)
_omb_check_leveldown:
    LD   B, 0                   ; B = dropped flag
.ld_lp:
    LD   HL, player_data + PL_LEVEL
    LD   A, (HL)
    CP   2
    JP   C, .ld_done
    DEC  (HL)
    PUSH BC
    CALL _omb_cmp_xp_thresh     ; CF=1 if PL_XP < thresh(PL_LEVEL - 1)
    POP  BC
    JP   C, .ld_drop
    LD   HL, player_data + PL_LEVEL
    INC  (HL)
    JP   .ld_done
.ld_drop:
    LD   B, 1
    JP   .ld_lp
.ld_done:
    LD   A, B
    OR   A
    RET  Z
    CALL player_calc_hp
    CALL player_calc_combat
    LD   A, 1
    LD   (levelup_magic_pending), A
    JP   _omb_sync_exit

; _omb_cmp_xp_thresh — Return CF=1 if 24-bit PL_XP < thresh(PL_LEVEL).
_omb_cmp_xp_thresh:
    CALL _omb_calc_xp_thresh
    LD   A, (player_data + PL_XP_2)
    LD   HL, _omb_tmp24 + 2
    CP   (HL)
    RET  NZ
    LD   A, (player_data + PL_XP_1)
    DEC  HL
    CP   (HL)
    RET  NZ
    LD   A, (player_data + PL_XP_0)
    DEC  HL
    CP   (HL)
    RET

; _omb_calc_xp_thresh — 24-bit threshold for current PL_LEVEL -> _omb_tmp24
_omb_calc_xp_thresh:
    LD   A, (player_data + PL_EXPFACT)
    OR   A
    JP   NZ, .ef_ok
    LD   A, 100
.ef_ok:
    PUSH AF                     ; save expfact
    LD   A, (player_data + PL_LEVEL)
    CP   29
    JP   NC, .late
    DEC  A
    ADD  A, A
    LD   E, A
    LD   D, 0
    LD   HL, _omb_xp_early
    ADD  HL, DE
    LD   C, (HL)
    INC  HL
    LD   B, (HL)
    POP  AF
    CALL _omb_mul_bc_a          ; E:HL = base16 * expfact
    LD   B, 100
    CALL _omb_div_24_b          ; E:HL = / 100
    JP   .store
.late:
    SUB  29
    ADD  A, A
    LD   E, A
    LD   D, 0
    LD   HL, _omb_xp_late
    ADD  HL, DE
    LD   C, (HL)
    INC  HL
    LD   B, (HL)
    POP  AF
    CALL _omb_mul_bc_a
.store:
    LD   (_omb_tmp24), HL
    LD   A, E
    LD   (_omb_tmp24 + 2), A
    RET

_omb_xp_early:
    DW 10, 25, 45, 70, 100, 140, 200, 280, 380, 500
    DW 650, 850, 1100, 1400, 1800, 2300, 2900, 3600, 4400, 5400
    DW 6800, 8400, 10200, 12500, 17500, 25000, 35000, 50000
_omb_xp_late:
    DW 750, 1000, 1500, 2000, 3000, 4000, 5000, 7500, 15000, 25000, 50000

ovl_end:
    ASSERT_OVL_FIT ovl_start, ovl_end
    SAVEBIN "ovl_modal_b.ovl", ovl_start, ovl_end - ovl_start
