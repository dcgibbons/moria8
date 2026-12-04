; player_core.asm — Player struct sync, stats/combat/weight calculations,
; inventory & identification management, store category filter, and 24-bit gold.
;
; Pure Intel 8080 assembly (zero Z80-only instructions).
; Resident core module included once by platforms/8080/cpm/main.asm.
; Uses pure 0xNN hex syntax for sjasmplus v1.24.0 (DEVICE NOSLOT64K).

    IFNDEF CORE_8080_PLAYER_CORE_ASM
    DEFINE CORE_8080_PLAYER_CORE_ASM 1

    EXPORT player_init
    EXPORT player_sync_to_abi
    EXPORT player_sync_from_abi
    EXPORT player_weight_limit
    EXPORT player_calc_hp
    EXPORT player_sync_eq_stat_mod
    EXPORT player_step_equip_stat_c
    EXPORT player_healthy_c
    EXPORT player_drain_stat_a
    EXPORT player_restore_stat_a
    EXPORT player_calc_combat
    EXPORT player_str_tohit_adj
    EXPORT player_str_damage_adj
    EXPORT player_dex_tohit_adj
    EXPORT player_dex_ac_adj
    EXPORT player_con_hp_adj
    EXPORT inv_init
    EXPORT inv_add_item
    EXPORT inv_add_carried
    EXPORT inv_remove_item
    EXPORT inv_consume_one
    EXPORT inv_calc_weight
    EXPORT inv_slot_weight
    EXPORT inv_compact
    EXPORT id_is_known
    EXPORT id_mark_known
    EXPORT id_refresh_fixed_known
    EXPORT store_check_category
    EXPORT si_copy_from_inv
    EXPORT player_add_gold_24
    EXPORT player_sub_gold_24
    EXPORT player_cmp_gold_24

; ============================================================
; player_init — Zero player_data, background, zp_state, combat state, & inventory.
; Output: initialized clean character/world state
; Clobbers: AF, BC, DE, HL
; ============================================================
player_init:
    LD   HL, player_data
    LD   BC, PL_STRUCT_SIZE
    CALL memzero_hl_bc

    ; Spell order slots default to 99 (empty)
    LD   HL, player_data + PL_SPELL_ORDER
    LD   BC, 32
    LD   A, 99
    CALL memset_hl_bc_a

    LD   HL, player_background
    LD   BC, PL_BG_SIZE
    CALL memzero_hl_bc

    LD   HL, zp_state
    LD   BC, ZP_STATE_SIZE
    CALL memzero_hl_bc
    LD   A, 0xFF
    LD   (zp_run_dir), A

    XOR  A
    LD   (eff_fear_timer), A
    LD   (wizard_wall_walk_active), A
    LD   (level_force_regen), A
    LD   (pcc_eq_tohit), A
    LD   (pcc_eq_todam), A
    LD   (pcc_eq_ac), A
    LD   (pcc_ac_accum), A

    LD   HL, player_pflags
    LD   BC, 12
    CALL memzero_hl_bc

    CALL inv_init
    JP   player_sync_to_abi

; ============================================================
; player_sync_to_abi — Mirror player_data & zp_state fields into i8080_state.
; Clobbers: AF, BC, DE, HL
; ============================================================
player_sync_to_abi:
    LD   HL, (zp_turn)
    LD   (abi_turn), HL
    LD   A, (zp_game_flags)
    LD   (abi_game_flags), A

    LD   A, (player_data + PL_MAP_X)
    LD   (abi_player_x), A
    LD   A, (player_data + PL_MAP_Y)
    LD   (abi_player_y), A
    LD   A, (player_data + PL_DLEVEL)
    LD   (abi_player_dlvl), A
    LD   A, (player_data + PL_LEVEL)
    LD   (abi_player_lvl), A

    LD   HL, (player_data + PL_HP_LO)
    LD   (abi_player_hp), HL
    LD   HL, (player_data + PL_MHP_LO)
    LD   (abi_player_mhp), HL
    LD   A, (player_data + PL_MANA)
    LD   (abi_player_mp), A
    LD   A, (player_data + PL_MAX_MANA)
    LD   (abi_player_mmp), A

    LD   A, (player_data + PL_HUNGER)
    LD   (zp_hunger_state), A
    LD   (abi_hunger_state), A
    LD   A, (player_data + PL_LIGHT_RAD)
    LD   (zp_light_radius), A
    LD   (abi_light_rad), A

    LD   A, (zp_mon_count)
    LD   (abi_mon_count), A
    LD   A, (zp_item_count)
    LD   (abi_item_count), A
    LD   A, (zp_death_source)
    LD   (abi_death_source), A
    RET

; ============================================================
; player_sync_from_abi — Copy mutable i8080_state fields back into player_data & zp_state.
; Clobbers: AF, BC, DE, HL
; ============================================================
player_sync_from_abi:
    LD   HL, (abi_turn)
    LD   (zp_turn), HL
    LD   A, (abi_game_flags)
    LD   (zp_game_flags), A

    LD   A, (abi_player_x)
    LD   (player_data + PL_MAP_X), A
    LD   A, (abi_player_y)
    LD   (player_data + PL_MAP_Y), A
    LD   A, (abi_player_dlvl)
    LD   (player_data + PL_DLEVEL), A
    LD   A, (abi_player_lvl)
    LD   (player_data + PL_LEVEL), A

    LD   HL, (abi_player_hp)
    LD   (player_data + PL_HP_LO), HL
    LD   HL, (abi_player_mhp)
    LD   (player_data + PL_MHP_LO), HL
    LD   A, (abi_player_mp)
    LD   (player_data + PL_MANA), A
    LD   A, (abi_player_mmp)
    LD   (player_data + PL_MAX_MANA), A

    LD   A, (abi_hunger_state)
    LD   (zp_hunger_state), A
    LD   (player_data + PL_HUNGER), A
    LD   A, (abi_light_rad)
    LD   (zp_light_radius), A
    LD   (player_data + PL_LIGHT_RAD), A

    LD   A, (abi_mon_count)
    LD   (zp_mon_count), A
    LD   A, (abi_item_count)
    LD   (zp_item_count), A
    LD   A, (abi_death_source)
    LD   (zp_death_source), A
    RET

; ============================================================
; Stat Adjustment Helpers (matching core/6502/player.s thresholds)
; All preserve BC, DE, HL. Input: A = stat (3..118), Output: A = signed byte.
; ============================================================
player_str_tohit_adj:
    CALL _player_stat_lut
    DB   (-3 & 0xFF), 4, 5, 7, 18, 94, 109, 117, 0xFF

player_str_damage_adj:
    CALL _player_stat_lut
    DB   (-2 & 0xFF), 4, 5, 16, 17, 18, 94, 109, 117, 0xFF

player_dex_tohit_adj:
    CALL _player_stat_lut
    DB   (-3 & 0xFF), 4, 6, 8, 16, 17, 18, 69, 118, 0xFF

player_dex_ac_adj:
    CALL _player_stat_lut
    DB   (-4 & 0xFF), 4, 5, 6, 7, 15, 18, 59, 94, 117, 0xFF

player_con_hp_adj:
    CALL _player_stat_lut
    DB   (-4 & 0xFF), 4, 5, 6, 7, 17, 18, 94, 117, 0xFF

; _player_stat_lut — Walk inline [base_adj, thresh0, ..., 0xFF] following CALL.
; Input:  A = stat (3..118). Output: A = signed adjustment.
; Preserves: BC, DE, HL (returns directly to caller of player_*_adj).
_player_stat_lut:
    EX   (SP), HL
    PUSH BC
    LD   C, A
    LD   B, (HL)
.lp:
    INC  HL
    LD   A, (HL)
    CP   0xFF
    JP   Z, .hit
    LD   A, C
    CP   (HL)
    JP   C, .hit
    INC  B
    JP   .lp
.hit:
    LD   A, B
    POP  BC
    POP  HL
    RET

; ============================================================
; player_weight_limit — Compute carrying capacity in 0.1 lb units.
; Formula: min(PLAYER_WEIGHT_CAP=3000, PL_STR_CUR * 130 + PL_WEIGHT)
; Output: HL = weight limit (0..3000)
; Clobbers: AF, BC, DE, HL
; ============================================================
player_weight_limit:
    LD   A, (player_data + PL_STR_CUR)
    LD   H, 0
    LD   L, A
    LD   A, 130
    CALL mul_hl_a               ; HL = PL_STR_CUR * 130 (<= 15,340)
    LD   A, (player_data + PL_WEIGHT)
    LD   E, A
    LD   D, 0
    ADD  HL, DE
    LD   DE, PLAYER_WEIGHT_CAP + 1
    CALL cmp_hl_de
    RET  C
    LD   HL, PLAYER_WEIGHT_CAP
    RET

; ============================================================
; player_calc_hp — Recompute PL_MHP from Race/Class HD, Level, & CON.
; Clamps current HP down to MHP only if HP > MHP.
; Clobbers: AF, BC, DE, HL
; ============================================================
player_calc_hp:
    LD   A, (player_data + PL_RACE)
    CP   RACE_COUNT
    JP   C, .race_ok
    XOR  A
.race_ok:
    LD   E, A
    LD   D, 0
    LD   HL, .race_hd_tbl
    ADD  HL, DE
    LD   C, (HL)                ; C = race HD

    LD   A, (player_data + PL_CLASS)
    CP   CLASS_COUNT
    JP   C, .cls_ok
    XOR  A
.cls_ok:
    LD   E, A
    LD   HL, .class_hd_tbl
    ADD  HL, DE
    LD   A, (HL)
    ADD  A, C
    LD   C, A                   ; C = combined hit_die

    LD   A, (player_data + PL_CON_CUR)
    CALL player_con_hp_adj      ; A = signed CON adj
    LD   B, A                   ; B = con_adj
    LD   A, C
    OR   A
    RRA                         ; hit_die / 2
    ADD  A, B                   ; signed result
    OR   A
    JP   M, .min1
    JP   NZ, .hp_lvl_ok
.min1:
    LD   A, 1
.hp_lvl_ok:
    LD   E, A                   ; E = hp_per_lvl
    LD   D, 0
    LD   A, (player_data + PL_LEVEL)
    OR   A
    JP   Z, .lvl1
    DEC  A
.lvl1:
    CALL mul_de_a               ; HL = (level - 1) * hp_per_lvl
    LD   E, C
    LD   D, 0
    ADD  HL, DE                 ; HL = max HP
    LD   (player_data + PL_MHP_LO), HL
    LD   (abi_player_mhp), HL

    ; Clamp HP <= MHP
    EX   DE, HL                 ; DE = MHP
    LD   HL, (player_data + PL_HP_LO)
    CALL cmp_hl_de
    JP   C, .sync_ret
    EX   DE, HL                 ; HL = MHP
    LD   (player_data + PL_HP_LO), HL
    LD   (abi_player_hp), HL
.sync_ret:
    RET

.race_hd_tbl:
    DB   10, 9, 8, 6, 7, 9, 10, 12
.class_hd_tbl:
    DB   9, 0, 2, 6, 4, 6

; ============================================================
; _player_step_equip_ae — VMS 18/xx in_statt/de_statt stepping loop (MON-044).
; Input:  A = cur stat [3..118], E = signed residual [-128..+127], D = signed steps (-128..+127)
; Output: A = new cur stat [3..118], E = new signed residual [-128..+127]
; Preserves: BC, HL (clobbers AF, D, E)
; ============================================================
_player_step_equip_ae:
    INC  D
    DEC  D
    RET  Z
    JP   M, .dec_lp
.inc_lp:
    CP   18
    JP   NC, .inc_18
    CP   3
    JP   NZ, .inc_add1
    LD   A, E
    OR   A
    LD   A, 3                   ; preserves S flag
    JP   P, .inc_add1
    INC  E                      ; cur == 3 with negative res -> burn residual first
    JP   .inc_next
.inc_add1:
    INC  A
    JP   .inc_next
.inc_18:
    CP   118
    JP   Z, .inc_at118
    ADD  A, 10
    CP   119
    JP   C, .inc_next
    SUB  118
    JP   .inc_st118
.inc_at118:
    LD   A, E
    ADD  A, 10
    JP   P, .inc_st118
    LD   E, 127
    LD   A, 118
    RET
.inc_st118:
    LD   E, A
    LD   A, 118
.inc_next:
    DEC  D
    JP   NZ, .inc_lp
    RET

.dec_lp:
    CP   118
    JP   NZ, .dec_not118
    LD   A, E
    CP   10
    JP   C, .dec_drop118
    SUB  10
    LD   E, A
    LD   A, 118
    JP   .dec_next
.dec_drop118:
    ADD  A, 108
    LD   E, 0
    JP   .dec_next
.dec_not118:
    CP   28
    JP   C, .dec_chk19
    SUB  10
    JP   .dec_next
.dec_chk19:
    CP   19
    JP   C, .dec_chk4
    LD   A, 18                  ; VMS 19..27 -> 18 on negative step
    JP   .dec_next
.dec_chk4:
    CP   4
    JP   C, .dec_at3
    DEC  A
.dec_next:
    INC  D
    JP   NZ, .dec_lp
    RET
.dec_at3:
    ; D < 0: E + D overflows below -128 iff E < 0 and (E + D) >= 0
    LD   A, E
    OR   A
    JP   P, .dec_at3_add
    ADD  A, D
    JP   M, .dec_at3_ok
    LD   A, 0x80
    JP   .dec_at3_ok
.dec_at3_add:
    ADD  A, D
.dec_at3_ok:
    LD   E, A
    LD   A, 3
    RET

; ============================================================
; player_step_equip_stat_c — Apply signed equipment step delta A to stat C (0..5).
; Input:  C = stat index (0..5), A = signed delta (-128..+127)
; Output: A = new PL_STR_CUR[C], E = new player_stat_res[C]
; Preserves: BC (clobbers AF, D, E, HL)
; ============================================================
player_step_equip_stat_c:
    PUSH BC
    LD   B, 0
    LD   D, A
    LD   HL, player_stat_res
    ADD  HL, BC
    LD   E, (HL)
    PUSH HL
    LD   HL, player_data + PL_STR_CUR
    ADD  HL, BC
    LD   A, (HL)
    CALL _player_step_equip_ae
    LD   (HL), A
    POP  HL
    LD   (HL), E
    POP  BC
    RET

; ============================================================
; player_healthy_c — Compute healthy (PL_*_BASE[C] stepped by player_eq_stat_mod[C]).
; Input:  C = stat index (0..5)
; Output: A = stepped healthy stat [3..118], E = signed healthy residual
; Preserves: BC (clobbers AF, D, E, HL)
; ============================================================
player_healthy_c:
    PUSH BC
    LD   B, 0
    LD   HL, player_eq_stat_mod
    ADD  HL, BC
    LD   D, (HL)
    LD   HL, player_data + PL_STR_BASE
    ADD  HL, BC
    LD   A, (HL)
    CP   3
    JP   NC, .chkmax
    LD   A, 3
    JP   .clamped
.chkmax:
    CP   119
    JP   C, .clamped
    LD   A, 118
.clamped:
    LD   E, 0
    CALL _player_step_equip_ae
    POP  BC
    RET

; Signed saturating addition: (HL) = clamp_i8((HL) + A).
; Preserves: BC, DE, HL (clobbers AF).
_sat_add_m_a:
    PUSH DE
    LD   D, A                   ; D = addend
    XOR  (HL)                   ; bit 7 == 0 iff same sign
    JP   M, .diff_sign
    LD   A, (HL)
    ADD  A, D
    LD   E, A
    XOR  D                      ; bit 7 == 1 iff sum sign flipped (overflow)
    JP   P, .no_ovf
    LD   A, D
    OR   A
    LD   A, 0x7F
    JP   P, .store
    LD   A, 0x80
    JP   .store
.no_ovf:
    LD   A, E
    JP   .store
.diff_sign:
    LD   A, (HL)
    ADD  A, D
.store:
    LD   (HL), A
    POP  DE
    RET

; ============================================================
; player_sync_eq_stat_mod — Recompute signed equipment deltas player_eq_stat_mod[0..5].
; Clobbers: AF, BC, DE, HL
; ============================================================
player_sync_eq_stat_mod:
    LD   HL, player_eq_stat_mod
    LD   B, STAT_COUNT
    XOR  A
.z_mod:
    LD   (HL), A
    INC  HL
    DEC  B
    JP   NZ, .z_mod

    LD   C, EQUIP_WEAPON
.eq_loop:
    LD   B, 0
    LD   HL, inv_item_id
    ADD  HL, BC
    LD   A, (HL)
    CP   FI_EMPTY
    JP   Z, .eq_next
    LD   HL, inv_p1
    ADD  HL, BC
    LD   A, (HL)                ; A = inv_p1[C]
    OR   A
    JP   Z, .eq_next
    LD   D, A                   ; D = p1 mod
    CALL _equip_stat_mask_c     ; A = 6-bit mask (preserves BC, DE)
    OR   A
    JP   Z, .eq_next
    LD   E, A
    LD   HL, player_eq_stat_mod
    PUSH BC
    LD   B, STAT_COUNT
.bit_loop:
    LD   A, E
    RRCA
    LD   E, A
    JP   NC, .bit_skip
    LD   A, D
    CALL _sat_add_m_a
.bit_skip:
    INC  HL
    DEC  B
    JP   NZ, .bit_loop
    POP  BC
.eq_next:
    INC  C
    LD   A, C
    CP   EQUIP_END
    JP   C, .eq_loop
    RET

; ============================================================
; player_drain_stat_a — VMS de_statp runtime stat drain on PL_*_CUR[A] (MON-044).
; Input:  A = stat index (0..5)
; Output: CF = 1 if drained, CF = 0 if already < 4
; Clobbers: AF, BC, DE, HL
; ============================================================
player_drain_stat_a:
    LD   C, A
    LD   B, 0
    LD   HL, player_data + PL_STR_CUR
    ADD  HL, BC
    LD   A, (HL)
    CP   4
    JP   NC, .can
    OR   A
    RET
.can:
    CP   118
    JP   NZ, .dec_cur
    PUSH HL
    LD   HL, player_stat_res
    ADD  HL, BC
    LD   E, (HL)
    LD   A, E
    DEC  A
    CP   127                    ; 1..127 -> 0..126 (< 127 -> CF=1)
    JP   NC, .reload
    LD   A, 3
    CALL rng_range              ; 0..2
    INC  A                      ; r = 1..3
    LD   D, A
    LD   A, E
    SUB  D                      ; res - r; NC if res >= r
    JP   C, .spill_118
    LD   (HL), A
    POP  HL
    JP   .sync
.spill_118:
    ADD  A, 118                 ; 118 + (res - r) -> 116 or 117
    LD   (HL), 0
    POP  HL
    JP   .wr_cur_only
.reload:
    POP  HL
    LD   A, (HL)                ; == 118
.dec_cur:
    CP   19
    JP   C, .sub1
    CP   109
    JP   NC, .hi109
    LD   D, A
    LD   A, 10
    CALL rng_range              ; 0..9
    ADD  A, 6                   ; 1d10 + 5 (6..15)
    LD   E, A
    LD   A, D
    SUB  E
    CP   19
    JP   NC, .wr
    LD   A, 18
    JP   .wr
.hi109:
    LD   D, A
    LD   A, 3
    CALL rng_range              ; 0..2
    INC  A                      ; randint(3) = 1..3
    LD   E, A
    LD   A, D
    SUB  E
    JP   .wr
.sub1:
    DEC  A
.wr:
    PUSH HL
    LD   HL, player_stat_res
    ADD  HL, BC
    LD   (HL), 0
    POP  HL
.wr_cur_only:
    LD   (HL), A
.sync:
    LD   A, C
    CP   STAT_CON
    CALL Z, player_calc_hp
    CALL player_calc_combat
    CALL status_mark_dirty
    SCF
    RET

; ============================================================
; player_restore_stat_a — Restore PL_*_CUR[A] (0..5, or 0xFF = all) to
; stepped 18/xx healthy max (player_healthy_c) without wiping other drains.
; Output: CF = 1 if any stat raised, CF = 0 if none needed restore.
; Clobbers: AF, BC, DE, HL
; ============================================================
player_restore_stat_a:
    LD   B, A                   ; B = target (0..5 or 0xFF)
    LD   C, 0                   ; C = loop stat index 0..5
    LD   D, 0                   ; D = restored_any bitmask
.lp:
    LD   A, B
    CP   0xFF
    JP   Z, .chk_one
    CP   C
    JP   NZ, .nx
.chk_one:
    PUSH DE                     ; save D = restored_any
    CALL player_healthy_c       ; A = healthy_cur, E = healthy_res (B, C preserved)
    LD   D, A                   ; D = healthy_cur, E = healthy_res
    PUSH BC                     ; save target B and idx C
    LD   B, 0
    LD   HL, player_data + PL_STR_CUR
    ADD  HL, BC
    LD   A, (HL)
    CP   D
    JP   C, .do_wr
    JP   NZ, .skip_wr
    LD   HL, player_stat_res
    ADD  HL, BC
    LD   A, E
    XOR  0x80
    LD   B, A
    LD   A, (HL)
    XOR  0x80
    CP   B
    JP   NC, .skip_wr           ; cur_res >= healthy_res -> skip
    JP   .wr_res_only           ; HL = player_stat_res[C], cur already == D
.do_wr:
    LD   (HL), D
    LD   HL, player_stat_res
    ADD  HL, BC
.wr_res_only:
    LD   (HL), E
    POP  BC
    POP  DE
    LD   A, D
    OR   0x01
    LD   D, A
    LD   A, C
    CP   STAT_CON
    JP   NZ, .nx
    LD   A, D
    OR   0x02
    LD   D, A
    JP   .nx
.skip_wr:
    POP  BC
    POP  DE
.nx:
    INC  C
    LD   A, C
    CP   STAT_COUNT
    JP   C, .lp
    LD   A, D
    OR   A
    RET  Z
    AND  0x02
    CALL NZ, player_calc_hp
    CALL player_calc_combat
    CALL status_mark_dirty
    SCF
    RET

; _equip_stat_mask_c — Slot C -> A = 6-bit stat mask. Preserves BC, DE.
_equip_stat_mask_c:
    PUSH DE
    LD   D, 0
    LD   E, C
    LD   HL, inv_ego
    ADD  HL, DE
    LD   A, (HL)
    LD   E, A
    AND  EGO_ID_MASK
    JP   Z, .chk_item
    LD   HL, .ego_ids
    LD   D, .ego_ids_end - .ego_ids
.ego_lp:
    CP   (HL)
    JP   Z, .ego_hit
    INC  HL
    DEC  D
    JP   NZ, .ego_lp
.chk_item:
    LD   A, E
    AND  ITEM_PAGE_BIT
    JP   Z, .none
    LD   E, C
    LD   D, 0
    LD   HL, inv_item_id
    ADD  HL, DE
    LD   A, (HL)
    LD   HL, .p1_ids
    LD   D, .p1_ids_end - .p1_ids
.p1_lp:
    CP   (HL)
    JP   Z, .p1_hit
    INC  HL
    DEC  D
    JP   NZ, .p1_lp
.none:
    XOR  A
    POP  DE
    RET
.ego_hit:
    LD   DE, .ego_ids_end - .ego_ids
    ADD  HL, DE
    LD   A, (HL)
    POP  DE
    RET
.p1_hit:
    LD   DE, .p1_ids_end - .p1_ids
    ADD  HL, DE
    LD   A, (HL)
    POP  DE
    RET

.ego_ids:
    DB   EGO_HOLY_AVENGER, EGO_MAGI, EGO_CLUMSINESS, EGO_WEAKNESS
    DB   EGO_INTELLIGENCE, EGO_WISDOM, EGO_MIGHT, EGO_LORDLINESS
    DB   EGO_BEAUTY, EGO_STUPIDITY, EGO_DULLNESS, EGO_UGLINESS
.ego_ids_end:
.ego_masks:
    DB   0x01, 0x02, 0x08, 0x01, 0x02, 0x04, 0x19, 0x24, 0x20, 0x02, 0x04, 0x20
.p1_ids:
    DB   ITEM_SLOT_RING_OF_STRENGTH, ITEM_SLOT_AMULET_OF_WISDOM, ITEM_SLOT_AMULET_OF_THE_MAGI
    DB   ITEM_SLOT_AMULET_OF_CHARISMA, ITEM_SLOT_AMULET_OF_DOOM
    DB   ITEM_SLOT_RING_OF_WEAKNESS, ITEM_SLOT_RING_OF_STUPIDITY, ITEM_SLOT_RING_OF_GAIN_INTELLIGENCE
    DB   ITEM_SLOT_RING_OF_GAIN_DEXTERITY, ITEM_SLOT_RING_OF_GAIN_CONSTITUTION, ITEM_SLOT_RING_OF_WOE
.p1_ids_end:
.p1_masks:
    DB   0x01, 0x04, 0x02, 0x20, 0x3F, 0x01, 0x02, 0x02, 0x08, 0x10, 0x24

; ============================================================
; player_calc_combat — Recompute tohit, todam, AC, blows, weight limit, & sync ABI.
; Output: HL = carrying weight limit (0.1 lb)
; Clobbers: AF, BC, DE, HL
; ============================================================
player_calc_combat:
    ; Accumulate equipment combat bonuses from weapon + rings + gloves/cloak
    XOR  A
    LD   (pcc_eq_tohit), A
    LD   (pcc_eq_todam), A
    LD   (pcc_eq_ac), A

    ; Weapon slot (tohit/todam always added; Defender/Holy Avenger add inv_to_ac)
    LD   A, (inv_item_id + EQUIP_WEAPON)
    CP   FI_EMPTY
    JP   Z, .chk_rings
    LD   A, (inv_to_hit + EQUIP_WEAPON)
    LD   (pcc_eq_tohit), A
    LD   A, (inv_to_dam + EQUIP_WEAPON)
    LD   (pcc_eq_todam), A
    LD   A, (inv_ego + EQUIP_WEAPON)
    AND  EGO_ID_MASK
    LD   B, 5
    CP   EGO_DEFENDER
    JP   Z, .wpn_ac
    LD   B, 3
    CP   EGO_HOLY_AVENGER
    JP   NZ, .chk_rings
.wpn_ac:
    LD   A, B
    LD   (pcc_eq_ac), A
.chk_rings:
    LD   C, EQUIP_RING
    CALL _pcc_add_combat_ring
    LD   C, EQUIP_RING2
    CALL _pcc_add_combat_ring

    LD   A, (inv_item_id + EQUIP_HANDS)
    CP   FI_EMPTY
    JP   Z, .chk_cloak
    LD   A, (inv_ego + EQUIP_HANDS)
    AND  EGO_ID_MASK
    CP   EGO_SLAYING
    LD   C, EQUIP_HANDS
    CALL Z, _pcc_add_slot_hit_dam
.chk_cloak:
    LD   A, (inv_item_id + EQUIP_CLOAK)
    CP   FI_EMPTY
    JP   Z, .calc_totals
    LD   A, (inv_ego + EQUIP_CLOAK)
    AND  EGO_ID_MASK
    CP   EGO_ENVELOPING
    LD   C, EQUIP_CLOAK
    CALL Z, _pcc_add_slot_hit_dam

.calc_totals:
    LD   A, (player_data + PL_STR_CUR)
    CALL player_str_tohit_adj
    LD   C, A
    LD   A, (player_data + PL_DEX_CUR)
    CALL player_dex_tohit_adj
    ADD  A, C
    LD   HL, pcc_eq_tohit
    ADD  A, (HL)
    LD   (player_data + PL_TOHIT), A

    LD   A, (player_data + PL_STR_CUR)
    CALL player_str_damage_adj
    LD   HL, pcc_eq_todam
    ADD  A, (HL)
    LD   (player_data + PL_TODMG), A

    ; AC = DEX_AC + sum_{EQUIP_BODY..EQUIP_CLOAK}(base_ac + inv_to_ac)
    LD   A, (player_data + PL_DEX_CUR)
    CALL player_dex_ac_adj
    LD   (pcc_ac_accum), A

    LD   C, EQUIP_BODY
.ac_loop:
    LD   B, 0
    LD   HL, inv_item_id
    ADD  HL, BC
    LD   A, (HL)
    CP   FI_EMPTY
    JP   Z, .ac_next
    LD   D, A
    LD   HL, inv_ego
    ADD  HL, BC
    LD   A, (HL)
    AND  ITEM_PAGE_BIT
    LD   (item_cur_page), A
    LD   A, D
    CALL item_get_base_ac_a
    CALL _pcc_ac_add
    LD   HL, inv_to_ac
    ADD  HL, BC
    LD   A, (HL)
    CALL _pcc_ac_add
.ac_next:
    INC  C
    LD   A, C
    CP   EQUIP_END
    JP   C, .ac_loop

    LD   A, (pcc_ac_accum)
    OR   A
    JP   P, .ac_pos
    XOR  A
    JP   .ac_store
.ac_pos:
    CP   61
    JP   C, .ac_store
    LD   A, 60
.ac_store:
    LD   HL, pcc_eq_ac
    ADD  A, (HL)
    LD   (player_data + PL_AC), A

    LD   A, 1
    LD   (player_data + PL_BLOWS), A
    CALL player_sync_to_abi
    JP   player_weight_limit

; Ring combat bonus check for EQUIP_RING / EQUIP_RING2
_pcc_add_combat_ring:
    LD   B, 0
    LD   HL, inv_item_id
    ADD  HL, BC
    LD   A, (HL)
    CP   FI_EMPTY
    RET  Z
    LD   D, A                   ; save item_id
    LD   HL, inv_ego
    ADD  HL, BC
    LD   A, (HL)
    AND  ITEM_PAGE_BIT          ; Page 1 check
    RET  Z
    LD   A, D
    CP   ITEM_SLOT_RING_OF_SLAYING
    JP   Z, _pcc_add_slot_hit_dam
    CP   ITEM_SLOT_RING_OF_INCREASE_DAMAGE
    JP   Z, _pcc_add_slot_hit_dam
    CP   ITEM_SLOT_RING_OF_INCREASE_TO_HIT
    RET  NZ
_pcc_add_slot_hit_dam:
    LD   B, 0
    LD   HL, inv_to_hit
    ADD  HL, BC
    LD   A, (pcc_eq_tohit)
    ADD  A, (HL)
    LD   (pcc_eq_tohit), A
    LD   HL, inv_to_dam
    ADD  HL, BC
    LD   A, (pcc_eq_todam)
    ADD  A, (HL)
    LD   (pcc_eq_todam), A
    RET

; Signed saturating addition: pcc_ac_accum += A (clamped [-128, +127]). Preserves BC.
_pcc_ac_add:
    LD   HL, pcc_ac_accum
    JP   _sat_add_m_a

; ============================================================
; Inventory Management (0..21 Carried, 22..33 Equipped)
; ============================================================

; inv_init — Clear all 34 inventory/equipment slots and weight.
; Clobbers: AF, BC, DE, HL
inv_init:
    LD   HL, inv_item_id
    LD   BC, TOTAL_INV_SLOTS
    LD   A, FI_EMPTY
    CALL memset_hl_bc_a
    LD   HL, inv_qty
    LD   BC, TOTAL_INV_SLOTS * 7
    CALL memzero_hl_bc
    LD   HL, 0
    LD   (inven_weight_lo), HL
    ASSERT player_eq_stat_mod == (player_stat_res + STAT_COUNT)
    LD   HL, player_stat_res
    LD   B, STAT_COUNT * 2
    XOR  A
.zr:
    LD   (HL), A
    INC  HL
    DEC  B
    JP   NZ, .zr
    RET

; Helper: inv_slot_weight(A = id, B = qty, C = ego_byte) -> HL = 16-bit weight,
; CF = 1 if >= 65536 (or catalog error).
inv_slot_weight:
_inv_slot_weight:
    PUSH BC
    LD   D, A                   ; D = slot_lo
    LD   A, C
    AND  ITEM_PAGE_BIT
    LD   (item_cur_page), A
    LD   A, D
    CALL icat_select_id
    JP   C, .err
    CALL icat_get_weight        ; HL = unit weight (0.1 lb)
    JP   C, .err
    POP  BC                     ; B = qty, C = ego
    PUSH BC
    LD   A, C
    AND  EGO_ID_MASK
    CP   EGO_GREAT_MASS
    JP   NZ, .no_double
    ADD  HL, HL
    JP   C, .err
.no_double:
    ; 16x8 unsigned multiply HL * B with overflow carry check
    EX   DE, HL                 ; DE = unit_wt
    LD   HL, 0
    LD   A, B
    OR   A
    JP   Z, .ok                 ; qty 0 -> wt 0
    LD   B, 8
.mloop:
    ADD  HL, HL
    JP   C, .err
    RLCA
    JP   NC, .mskip
    ADD  HL, DE
    JP   C, .err
.mskip:
    DEC  B
    JP   NZ, .mloop
.ok:
    POP  BC
    OR   A
    RET
.err:
    POP  BC
    LD   HL, 0xFFFF
    SCF
    RET

; inv_calc_weight — Recompute 16-bit inven_weight_lo/hi across all 34 slots.
; Output: HL = total weight (0.1 lb, saturated at 0xFFFF)
; Preserves: item_cur_page (clobbers AF, BC, DE, HL)
inv_calc_weight:
    LD   A, (item_cur_page)
    PUSH AF
    LD   HL, 0
    LD   (inven_weight_lo), HL
    LD   C, 0
.loop:
    LD   B, 0
    LD   HL, inv_item_id
    ADD  HL, BC
    LD   A, (HL)
    CP   FI_EMPTY
    JP   Z, .next
    LD   D, A
    LD   HL, inv_qty
    ADD  HL, BC
    LD   A, (HL)
    OR   A
    JP   Z, .next
    LD   E, A                   ; E = qty
    LD   HL, inv_ego
    ADD  HL, BC                 ; B is still 0!
    LD   A, (HL)
    PUSH BC
    LD   B, E                   ; B = qty
    LD   C, A                   ; C = ego
    LD   A, D                   ; A = item_id
    CALL _inv_slot_weight       ; HL = slot weight, CF = overflow
    JP   C, .sat
    EX   DE, HL
    LD   HL, (inven_weight_lo)
    ADD  HL, DE
    JP   C, .sat
    LD   (inven_weight_lo), HL
    POP  BC
.next:
    INC  C
    LD   A, C
    CP   TOTAL_INV_SLOTS
    JP   C, .loop
    LD   HL, (inven_weight_lo)
.ret:
    POP  AF
    LD   (item_cur_page), A
    RET
.sat:
    POP  BC
    LD   HL, 0xFFFF
    LD   (inven_weight_lo), HL
    JP   .ret

; inv_compact — Compact carried pack slots 0..MAX_INV_SLOTS-1 preserving order.
; Clobbers: AF, BC, DE, HL
inv_compact:
    LD   D, 0                   ; D = write index
    LD   E, 0                   ; E = read index
.scan:
    LD   B, 0
    LD   C, E
    LD   HL, inv_item_id
    ADD  HL, BC
    LD   A, (HL)
    CP   FI_EMPTY
    JP   Z, .skip
    LD   A, D
    CP   E
    JP   Z, .adv
    ; Copy all 8 SoA bytes from slot E (C) to slot D
    PUSH DE
    LD   B, 8
    LD   HL, inv_item_id
    LD   A, E
    LD   E, D
    LD   D, A                   ; D=src, E=dst
.cp8:
    PUSH HL
    LD   A, L
    ADD  A, D
    LD   L, A
    JP   NC, .nc1
    INC  H
.nc1:
    LD   A, (HL)
    POP  HL
    PUSH HL
    PUSH AF
    LD   A, L
    ADD  A, E
    LD   L, A
    JP   NC, .nc2
    INC  H
.nc2:
    POP  AF
    LD   (HL), A
    POP  HL
    PUSH DE
    LD   DE, TOTAL_INV_SLOTS
    ADD  HL, DE
    POP  DE
    DEC  B
    JP   NZ, .cp8
    POP  DE
.adv:
    INC  D
.skip:
    INC  E
    LD   A, E
    CP   MAX_INV_SLOTS
    JP   C, .scan

    ; Clear remaining trailing slots [D..MAX_INV_SLOTS-1]
.clr:
    LD   A, D
    CP   MAX_INV_SLOTS
    RET  NC
    LD   C, A
    CALL _inv_clear_slot_c
    INC  D
    JP   .clr

; Clear all 8 arrays at slot C. Preserves BC, DE.
_inv_clear_slot_c:
    PUSH BC
    LD   B, 0
    LD   HL, inv_item_id
    ADD  HL, BC
    LD   (HL), FI_EMPTY
    LD   B, 7
    XOR  A
.lp:
    PUSH DE
    LD   DE, TOTAL_INV_SLOTS
    ADD  HL, DE
    POP  DE
    LD   (HL), A
    DEC  B
    JP   NZ, .lp
    POP  BC
    RET

; _inv_write_fi_add_to_c — Copy fi_add_* metadata into inventory slot C. Preserves BC.
_inv_write_fi_add_to_c:
    PUSH BC
    LD   B, 0
    LD   HL, inv_item_id
    ADD  HL, BC
    LD   DE, TOTAL_INV_SLOTS
    LD   A, (fi_add_id)
    LD   (HL), A
    ADD  HL, DE
    LD   A, (fi_add_qty)
    LD   (HL), A
    ADD  HL, DE
    LD   A, (fi_add_p1)
    LD   (HL), A
    ADD  HL, DE
    LD   A, (fi_add_to_hit)
    LD   (HL), A
    ADD  HL, DE
    LD   A, (fi_add_to_dam)
    LD   (HL), A
    ADD  HL, DE
    LD   A, (fi_add_to_ac)
    LD   (HL), A
    ADD  HL, DE
    LD   A, (fi_add_flags)
    AND  ITEM_META_FLAGS_MASK
    LD   (HL), A
    ADD  HL, DE
    LD   A, (fi_add_ego)
    LD   (HL), A
    POP  BC
    RET

; inv_add_item — Add fi_add_* item into carried pack (0..21), stacking when eligible.
; Input:  fi_add_id, fi_add_qty, fi_add_p1, fi_add_to_hit/dam/ac, fi_add_flags, fi_add_ego
; Output: CF = 1 & A = slot (0..21) on success; CF = 0 if pack full
; Clobbers: BC, DE, HL
inv_add_item:
    LD   A, (fi_add_qty)
    OR   A
    JP   Z, .full               ; reject qty=0
    LD   A, (fi_add_ego)
    AND  ITEM_PAGE_BIT
    LD   (item_cur_page), A
    LD   A, (fi_add_id)
    CP   FI_EMPTY
    JP   Z, .full
    CALL item_stacks_a
    JP   NC, .find_empty

    ; Check carried slots 0..21 for stackable match
    LD   C, 0
.match:
    LD   B, 0
    LD   HL, inv_item_id
    ADD  HL, BC
    LD   A, (fi_add_id)
    CP   (HL)
    JP   NZ, .m_next
    LD   DE, TOTAL_INV_SLOTS
    ADD  HL, DE                 ; inv_qty
    LD   A, (fi_add_qty)
    ADD  A, (HL)
    JP   C, .m_next             ; qty overflow (> 255)
    LD   D, A                   ; D = summed qty
    PUSH DE
    LD   DE, TOTAL_INV_SLOTS
    ADD  HL, DE                 ; inv_p1
    LD   A, (fi_add_p1)
    CP   (HL)
    JP   NZ, .m_pop_next
    ADD  HL, DE                 ; inv_to_hit
    LD   A, (fi_add_to_hit)
    CP   (HL)
    JP   NZ, .m_pop_next
    ADD  HL, DE                 ; inv_to_dam
    LD   A, (fi_add_to_dam)
    CP   (HL)
    JP   NZ, .m_pop_next
    ADD  HL, DE                 ; inv_to_ac
    ADD  HL, DE                 ; inv_flags
    ADD  HL, DE                 ; inv_ego
    LD   A, (fi_add_ego)
    CP   (HL)
    JP   NZ, .m_pop_next
    POP  DE
    LD   B, 0
    LD   HL, inv_qty
    ADD  HL, BC
    LD   (HL), D
    JP   .added
.m_pop_next:
    POP  DE
.m_next:
    INC  C
    LD   A, C
    CP   MAX_INV_SLOTS
    JP   C, .match

.find_empty:
    LD   C, 0
.escan:
    LD   B, 0
    LD   HL, inv_item_id
    ADD  HL, BC
    LD   A, (HL)
    CP   FI_EMPTY
    JP   Z, .put_empty
    INC  C
    LD   A, C
    CP   MAX_INV_SLOTS
    JP   C, .escan
.full:
    XOR  A
    OR   A                      ; CF = 0
    RET
.put_empty:
    CALL _inv_write_fi_add_to_c
.added:
    PUSH BC
    CALL inv_calc_weight
    POP  BC
    LD   A, C
    SCF                         ; CF = 1, A = slot
    RET

; inv_add_carried — Weight-checked inv_add_item matching VMS inven_check_weight.
; Input:  fi_add_* staged
; Output: CF = 1 & A = slot on success;
;         CF = 0 & A = HSTR_UIS_TOO_HEAVY or HSTR_UIS_PACK_FULL on refusal
; Clobbers: BC, DE, HL
inv_add_carried:
    LD   A, (fi_add_id)
    LD   HL, fi_add_qty
    LD   B, (HL)
    LD   HL, fi_add_ego
    LD   C, (HL)
    CALL _inv_slot_weight       ; HL = added weight, CF = overflow
    JP   C, .too_heavy
    EX   DE, HL
    LD   HL, (inven_weight_lo)
    ADD  HL, DE
    JP   C, .too_heavy          ; 16-bit candidate sum overflow
    PUSH HL                     ; [cand_wt]
    CALL player_weight_limit    ; HL = weight_limit
    POP  DE                     ; DE = cand_wt
    CALL cmp_hl_de              ; limit < cand_wt => CF = 1 (too heavy)
    JP   C, .too_heavy
    CALL inv_add_item
    RET  C
    LD   A, HSTR_UIS_PACK_FULL
    OR   A                      ; CF = 0
    RET
.too_heavy:
    LD   A, HSTR_UIS_TOO_HEAVY
    OR   A                      ; CF = 0
    RET

; inv_remove_item — Remove slot A (0..33), compacting carried pack if A < 22.
; Input:  A = slot index
; Clobbers: AF, BC, DE, HL
inv_remove_item:
    CP   TOTAL_INV_SLOTS
    RET  NC
    LD   C, A
    CALL _inv_clear_slot_c
    LD   A, C
    CP   MAX_INV_SLOTS
    CALL C, inv_compact
    JP   inv_calc_weight

; inv_consume_one — Decrement qty in slot A or remove slot if qty <= 1.
; Input:  A = slot index
; Clobbers: AF, BC, DE, HL
inv_consume_one:
    CP   TOTAL_INV_SLOTS
    RET  NC
    LD   C, A
    LD   B, 0
    LD   HL, inv_qty
    ADD  HL, BC
    LD   A, (HL)
    CP   2
    LD   A, C
    JP   C, inv_remove_item
    DEC  (HL)
    JP   inv_calc_weight

; ============================================================
; Item Identification & Flavour Shuffling
; ============================================================

; _id_locate — Compute byte ptr (HL -> id_known_bits[byte]) & mask (C) for
; paged item (item_cur_page, A). Preserves B, D, E.
_id_locate:
    PUSH DE
    CALL item_paged_to_logical  ; HL = 0..360
    LD   A, L
    AND  0x07
    LD   E, A
    LD   D, 0
    ; HL >>= 3 (preserves B, D, E)
    LD   A, H
    OR   A
    RRA
    LD   H, A
    LD   A, L
    RRA
    LD   L, A
    LD   A, H
    OR   A
    RRA
    LD   H, A
    LD   A, L
    RRA
    LD   L, A
    LD   A, H
    OR   A
    RRA
    LD   H, A
    LD   A, L
    RRA
    LD   L, A                   ; HL = logical_id >> 3 (0..45)
    PUSH HL
    LD   HL, .bit_masks
    ADD  HL, DE
    LD   C, (HL)                ; C = 1 << (id & 7)
    POP  HL
    LD   DE, id_known_bits
    ADD  HL, DE
    POP  DE
    RET
.bit_masks:
    DB   0x01, 0x02, 0x04, 0x08, 0x10, 0x20, 0x40, 0x80

; id_is_known — Test whether paged item (item_cur_page, A) is known.
; Input:  A = slot_lo (0..254), (item_cur_page)
; Output: A != 0, Z = 0, CF = 1 if KNOWN; A = 0, Z = 1, CF = 0 if UNKNOWN.
; Preserves: BC, DE, HL
id_is_known:
    PUSH BC
    PUSH HL
    CALL _id_locate
    LD   A, (HL)
    AND  C
    POP  HL
    POP  BC
    RET  Z                      ; Z=1, CF=0
    SCF                         ; Z=0, CF=1 (SCF keeps Z unchanged!)
    RET

; id_mark_known — Mark paged item (item_cur_page, A) as identified.
; Input:  A = slot_lo (0..254), (item_cur_page)
; Preserves: BC, DE, HL
id_mark_known:
    PUSH BC
    PUSH HL
    CALL _id_locate
    LD   A, (HL)
    OR   C
    LD   (HL), A
    POP  HL
    POP  BC
    RET

; id_refresh_fixed_known — Mark all fixed-description & fixed-flavour items known.
; Preserves: item_cur_page (clobbers AF, BC, DE, HL)
id_refresh_fixed_known:
    LD   A, (item_cur_page)
    PUSH AF
    XOR  A
    LD   (item_cur_page), A
    LD   B, ITEM_PAGE_SIZE
    CALL .scan_page
    LD   A, ITEM_PAGE_BIT
    LD   (item_cur_page), A
    LD   B, ITEM_TYPE_COUNT - ITEM_PAGE_SIZE
    CALL .scan_page
    POP  AF
    LD   (item_cur_page), A
    RET

.scan_page:
    LD   C, 0                   ; C = slot_lo (0..B-1)
.sp_loop:
    LD   A, C
    CALL item_get_category_a
    CP   ICAT_POTION
    JP   C, .mark
    CP   ICAT_AMULET
    JP   NC, .mark
    CP   ICAT_BOOK
    JP   Z, .mark
    LD   A, C
    CALL item_get_unknown_idx_a
    CP   0xFF
    JP   NZ, .sp_next
.mark:
    LD   A, C
    CALL id_mark_known
.sp_next:
    INC  C
    DEC  B
    JP   NZ, .sp_loop
    RET

; ============================================================
; store_check_category — Check whether store accepts/carries ICAT category.
; Input:  A = ICAT_* (0..20), B = store_id (0..7)
; Output: CF = 1 if accepted/sold here, CF = 0 if rejected
; Clobbers: AF, DE, HL
; ============================================================
store_check_category:
    PUSH BC
    LD   E, B
    LD   D, 0
    LD   C, A
    LD   A, B
    CP   STORE_COUNT
    JP   NC, .no
    LD   A, C
    CP   8
    JP   NC, .hi_cat
    LD   HL, .bit_masks
    LD   C, A
    LD   B, 0
    ADD  HL, BC
    LD   C, (HL)                ; C = bit mask
    LD   HL, .store_mask_lo
    ADD  HL, DE
    LD   A, (HL)
    AND  C
    JP   NZ, .yes
    JP   .no
.hi_cat:
    CP   ICAT_SPIKE
    JP   Z, .chk_spike
    CP   ICAT_CLOAK
    JP   Z, .chk_cloak
    CP   ICAT_AMULET
    JP   Z, .chk_amulet
    JP   NC, .no                ; CHEST(17), JUNK(20) buy nowhere
    SUB  8                      ; 0..7 for ICAT 8..15
    LD   HL, .bit_masks
    LD   C, A
    LD   B, 0
    ADD  HL, BC
    LD   C, (HL)
    LD   HL, .store_mask_hi
    ADD  HL, DE
    LD   A, (HL)
    AND  C
    JP   NZ, .yes
.no:
    POP  BC
    OR   A
    RET
.chk_spike:
    LD   A, E                   ; spikes only at General Store (0)
    OR   A
    JP   Z, .yes
    JP   .no
.chk_cloak:
    LD   HL, .store_mask_x
    ADD  HL, DE
    LD   A, (HL)
    AND  0x08
    JP   NZ, .yes
    JP   .no
.chk_amulet:
    LD   HL, .store_mask_x
    ADD  HL, DE
    LD   A, (HL)
    AND  0x01
    JP   NZ, .yes
    JP   .no
.yes:
    POP  BC
    SCF
    RET

.bit_masks:
    DB   0x01, 0x02, 0x04, 0x08, 0x10, 0x20, 0x40, 0x80
.store_mask_lo:
    DB   0x01, 0xF8, 0x04, 0x00, 0x00, 0x00, 0xFF, 0xFF
.store_mask_hi:
    DB   0x03, 0x00, 0x00, 0x0C, 0x04, 0xF0, 0xFF, 0xFF
.store_mask_x:
    DB   0x08, 0x08, 0x00, 0x00, 0x00, 0x01, 0xFF, 0xFF

; ============================================================
; Shared Store/Home Inventory <-> si_* Helpers
; ============================================================

; Internal: advance HL by TOTAL_INV_SLOTS and DE by STORE_TOTAL_SLOTS.
_si_adv_both_soa:
    LD   BC, TOTAL_INV_SLOTS
    ADD  HL, BC
    EX   DE, HL
    LD   BC, STORE_TOTAL_SLOTS
    ADD  HL, BC
    EX   DE, HL
    RET

; si_copy_from_inv — Copy inv[A] into store/home slot B with quantity D.
; Input:  A = inv slot (0..TOTAL_INV_SLOTS-1), B = abs_si_slot (0..STORE_TOTAL_SLOTS-1), D = qty
; Preserves: BC, DE (clobbers AF, HL)
si_copy_from_inv:
    CP   TOTAL_INV_SLOTS
    RET  NC
    PUSH AF
    LD   A, B
    CP   STORE_TOTAL_SLOTS
    JP   C, .ok
    POP  AF
    RET
.ok:
    POP  AF
    PUSH BC
    PUSH DE
    PUSH DE                     ; save qty (D)
    LD   C, A
    LD   E, B
    LD   B, 0
    LD   D, 0
    LD   HL, inv_item_id
    ADD  HL, BC                 ; HL = &inv_item_id[A]
    LD   A, (HL)
    EX   DE, HL
    LD   BC, si_item_id
    ADD  HL, BC                 ; HL = &si_item_id[B]
    LD   (HL), A                ; si_item_id[B] = inv_item_id[A]
    EX   DE, HL                 ; DE = &si_item_id[B], HL = &inv_item_id[A]
    CALL _si_adv_both_soa       ; DE = &si_qty[B], HL = &inv_qty[A]
    POP  BC                     ; B = qty
    LD   A, B
    LD   (DE), A                ; si_qty[B] = qty
    LD   B, 4
.cp4:
    PUSH BC
    CALL _si_adv_both_soa       ; p1, to_hit, to_dam, to_ac
    LD   A, (HL)
    LD   (DE), A
    POP  BC
    DEC  B
    JP   NZ, .cp4
    CALL _si_adv_both_soa       ; si_meta / inv_flags
    LD   A, (HL)
    AND  ITEM_META_FLAGS_MASK
    LD   (DE), A
    CALL _si_adv_both_soa       ; si_meta_hi / inv_ego
    LD   A, (HL)
    LD   (DE), A
    POP  DE
    POP  BC
    RET

; ============================================================
; 24-Bit Gold Arithmetic Helpers
; ============================================================

; player_add_gold_24 — Add 24-bit unsigned (E:HL) to PL_GOLD_0..2, saturating at 0xFFFFFF.
; Input:  HL = low 16 bits, E = high 8 bits
; Preserves: BC, DE (clobbers AF, HL)
player_add_gold_24:
    PUSH DE
    EX   DE, HL
    LD   A, (player_data + PL_GOLD_0)
    ADD  A, E
    LD   (player_data + PL_GOLD_0), A
    LD   A, (player_data + PL_GOLD_1)
    ADC  A, D
    LD   (player_data + PL_GOLD_1), A
    LD   A, (player_data + PL_GOLD_2)
    ADC  A, L
    LD   (player_data + PL_GOLD_2), A
    POP  DE
    RET  NC
    LD   A, 0xFF
    LD   (player_data + PL_GOLD_0), A
    LD   (player_data + PL_GOLD_1), A
    LD   (player_data + PL_GOLD_2), A
    RET

; player_cmp_gold_24 — Compare PL_GOLD >= (E:HL).
; Input:  HL = low 16 bits, E = high 8 bits
; Output: CF = 1 if PL_GOLD >= (E:HL); CF = 0 if insufficient
; Preserves: BC, DE, HL (clobbers AF)
player_cmp_gold_24:
    LD   A, (player_data + PL_GOLD_0)
    SUB  L
    LD   A, (player_data + PL_GOLD_1)
    SBC  A, H
    LD   A, (player_data + PL_GOLD_2)
    SBC  A, E
    CCF                         ; CF = 1 if no borrow (gold >= amt)
    RET

; player_sub_gold_24 — Subtract (E:HL) from PL_GOLD if sufficient.
; Input:  HL = low 16 bits, E = high 8 bits
; Output: CF = 1 if subtracted; CF = 0 if insufficient (PL_GOLD unchanged)
; Preserves: BC, DE, HL (clobbers AF)
player_sub_gold_24:
    CALL player_cmp_gold_24
    RET  NC
    LD   A, (player_data + PL_GOLD_0)
    SUB  L
    LD   (player_data + PL_GOLD_0), A
    LD   A, (player_data + PL_GOLD_1)
    SBC  A, H
    LD   (player_data + PL_GOLD_1), A
    LD   A, (player_data + PL_GOLD_2)
    SBC  A, E
    LD   (player_data + PL_GOLD_2), A
    SCF
    RET

    ENDIF
