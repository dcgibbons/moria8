; ============================================================================
; ovl_modal.asm — Equipment Recalc, Run Init, Digging, Weapon Swap, Direction,
;                 Player Attack & Kill Monster (OVL_MODAL = 9, DAT slot 8)
; ============================================================================
; Fixed vector jump table at OVL_WINDOW_BASE (0x5600):
;   +0 : JP ovl_modal_recalc_equipment  () -> updates pflags/wield/stats/combat
;   +3 : JP ovl_modal_run_init          (A = dir 0..7) -> CF=1 valid, CF=0 blocked
;   +6 : JP ovl_modal_calc_dig          () -> A = digging power (0..255)
;   +9 : JP ovl_modal_exchange_weapon   () -> CF=1 swapped, CF=0 refused/empty
;   +12: JP ovl_modal_direction_prompt  () -> CF=1 A=D=dir + df_target_x/y, CF=0 cancel
;   +15: JP ovl_modal_player_attack     (B=y, C=x) -> CF=1 turn consumed, CF=0 none
;   +18: JP ovl_modal_kill_monster      (A = monster slot 0..47)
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
    INCLUDE "item_ids_z80.inc"
    DEFINE HUFF_CONSTS_ONLY 1
    INCLUDE "huff_ascii.inc"
    UNDEFINE HUFF_CONSTS_ONLY
    INCLUDE "main_exp.inc"

    ORG  OVL_WINDOW_BASE

ovl_start:
    JP   ovl_modal_recalc_equipment ; +0
    JP   ovl_modal_run_init         ; +3
    JP   ovl_modal_calc_dig         ; +6
    JP   ovl_modal_exchange_weapon  ; +9
    JP   ovl_modal_direction_prompt ; +12
    JP   ovl_modal_player_attack    ; +15
    JP   ovl_modal_kill_monster     ; +18

; ============================================================================
; Overlay-local transient scratch (cleared/reloaded on overlay swap)
; ============================================================================
ovl_modal_old_curse:    DB 0
ovl_modal_f0:           DB 0
ovl_modal_f1:           DB 0
ovl_modal_f2:           DB 0
ovl_modal_f3:           DB 0
ovl_modal_cat_p1:       DB 0
ovl_modal_run_dir_tmp:  DB 0
ovl_modal_run_cyc:      DB 0
ovl_modal_run_px:       DB 0
ovl_modal_run_py:       DB 0
_om_r_tx:               DB 0
_om_r_ty:               DB 0
_om_r_t0x:              DB 0
_om_r_t0y:              DB 0
_om_r_found:            DB 0
_om_r_bits:             DB 0
_om_mon_ptr:            DW 0
_om_tmp24:              DB 0, 0, 0
_om_melee_bonus:        DB 0

; UMoria cycle[] and chome[] translated to Moria8 directions (0..7),
; mirroring core/6502/player_run.s (home +- 2 is always within 0..11).
ovl_modal_run_cycle:
    DB   7, 3, 5, 0, 4, 2, 6, 1, 7, 3, 5, 0
ovl_modal_run_home:
    DB   3, 7, 5, 9, 4, 2, 6, 8

; Sustain lookup table matching player_pflags_cold.s / ITEM.CAT p1 encoding:
; 0 -> SUST_ALL, 1..6 -> STR, INT, WIS, CON, DEX, CHR
ovl_modal_sust_by_p1:
    DB   SUST_ALL, SUST_STR, SUST_INT, SUST_WIS, SUST_CON, SUST_DEX, SUST_CHR

; Sustain lookup table for Page 1 rings 78..83:
; RING_OF_SUSTAIN_{STRENGTH,INTELLIGENCE,WISDOM,CONSTITUTION,DEXTERITY,CHARISMA}
ovl_modal_sust_ring_tbl:
    DB   SUST_STR, SUST_INT, SUST_WIS, SUST_CON, SUST_DEX, SUST_CHR

; Direction key table: (key_byte, dir_0_to_7), terminated by 0x00
ovl_modal_dir_key_tbl:
    DB   'k', 0, 'K', 0, '8', 0, KEY_UP,    0
    DB   'j', 1, 'J', 1, '2', 1, KEY_DOWN,  1
    DB   'h', 2, 'H', 2, '4', 2, KEY_LEFT,  2
    DB   'l', 3, 'L', 3, '6', 3, KEY_RIGHT, 3
    DB   'y', 4, 'Y', 4, '7', 4
    DB   'u', 5, 'U', 5, '9', 5
    DB   'b', 6, 'B', 6, '1', 6
    DB   'n', 7, 'N', 7, '3', 7
    DB   0

; ============================================================================
; +0: ovl_modal_recalc_equipment
; Scan active equipment slots EQUIP_WEAPON..EQUIP_LAST (22..32), recompute:
;   player_pflags, player_pflags2, player_curse_flags, player_sust_mask,
;   wield_weight_lo/hi, wield_dmg_packed, wield_missile_type, wield_flags_0..3,
;   pcc_eq_tohit/todam/ac, player_eq_stat_mod[6], player_stat_res[6].
; Calls: player_sync_eq_stat_mod, player_step_equip_stat_c, player_calc_hp,
;        player_calc_combat, inv_calc_weight, player_sync_to_abi.
; Triggers INC zp_disturb on ITR3_BLIND | ITR3_TIMID 0->1 onset (TRN-014).
; ============================================================================
ovl_modal_recalc_equipment:
    LD   A, (player_curse_flags)
    LD   (ovl_modal_old_curse), A

    ; Zero player_pflags .. wield_flags_3 (12 contiguous bytes)
    LD   HL, player_pflags
    LD   BC, 12
    CALL memzero_hl_bc

    ; Compute wield_* cached weapon stats from EQUIP_WEAPON (22)
    LD   A, (inv_item_id + EQUIP_WEAPON)
    CP   FI_EMPTY
    JP   Z, .scan_slots
    LD   B, A
    LD   A, (inv_ego + EQUIP_WEAPON)
    LD   C, A                   ; C = full ego byte
    AND  ITEM_PAGE_BIT
    LD   (item_cur_page), A
    LD   A, B
    CALL icat_select_id
    JP   C, .scan_slots

    CALL icat_get_weight        ; HL = unit weight (0.1 lb)
    JP   C, .wield_dmg
    LD   A, C
    AND  EGO_ID_MASK
    CP   EGO_GREAT_MASS
    JP   NZ, .wield_wt_ok
    ADD  HL, HL
.wield_wt_ok:
    LD   (wield_weight_lo), HL

.wield_dmg:
    CALL icat_get_dmg           ; D = dice, E = sides
    JP   C, .wield_msl
    LD   A, D
    AND  0x0F
    RLCA
    RLCA
    RLCA
    RLCA
    LD   D, A
    LD   A, E
    AND  0x0F
    OR   D
    LD   (wield_dmg_packed), A

.wield_msl:
    LD   A, B
    CALL item_get_category_a
    CP   ICAT_WEAPON
    JP   NZ, .wield_not_wep
    CALL icat_get_level_missile ; B = missile_type
    LD   A, B
    LD   (wield_missile_type), A
.wield_not_wep:
    CALL icat_get_effects
    JP   C, .scan_slots
    LD   HL, icat_flags_0
    LD   DE, wield_flags_0
    LD   BC, 4
    CALL memcpy_hl_de_bc

    LD   A, (inv_item_id + EQUIP_WEAPON)
    LD   B, A
    LD   A, (inv_ego + EQUIP_WEAPON)
    AND  ITEM_PAGE_BIT
    LD   (item_cur_page), A
    LD   A, B
    CALL item_get_category_a
    CP   ICAT_DIGGING
    JP   Z, .scan_slots
    LD   A, (inv_ego + EQUIP_WEAPON)
    AND  EGO_ID_MASK
    JP   Z, .scan_slots
    CALL icat_get_ego
    JP   C, .scan_slots
    LD   HL, icat_flags_0
    LD   DE, wield_flags_0
    LD   B, 4
.wield_ego_or:
    LD   A, (DE)
    OR   (HL)
    LD   (DE), A
    INC  HL
    INC  DE
    DEC  B
    JP   NZ, .wield_ego_or

.scan_slots:
    LD   C, EQUIP_WEAPON        ; 22..32 (EQUIP_LAST; EQUIP_SECONDARY 33 is stowed)
.slot_loop:
    LD   B, 0
    LD   HL, inv_item_id
    ADD  HL, BC
    LD   A, (HL)
    CP   FI_EMPTY
    JP   Z, .slot_next

    LD   D, A                   ; D = slot_lo
    LD   HL, inv_ego
    ADD  HL, BC
    LD   A, (HL)
    LD   E, A                   ; E = raw ego byte
    AND  ITEM_PAGE_BIT
    LD   (item_cur_page), A
    LD   A, D
    CALL icat_select_id
    JP   C, .slot_next

    PUSH DE                     ; preserve D=slot_lo, E=raw_ego
    CALL icat_get_effects
    POP  DE
    JP   C, .slot_next

    ; Save base item flags 0..3 and catalog p1_lo
    LD   A, (icat_p1_lo)
    LD   (ovl_modal_cat_p1), A
    PUSH BC
    PUSH DE
    LD   HL, icat_flags_0
    LD   DE, ovl_modal_f0
    LD   BC, 4
    CALL memcpy_hl_de_bc
    POP  DE
    POP  BC

    ; Merge ego flags if non-zero (skip ICAT_DIGGING prefix IDs 1..4; strip ITR1_SPEED on EGO_SLOWNESS)
    LD   A, E
    AND  EGO_ID_MASK
    JP   Z, .fold_flags
    LD   A, D
    CALL item_get_category_a
    CP   ICAT_DIGGING
    JP   Z, .fold_flags
    LD   A, E
    AND  EGO_ID_MASK
    PUSH DE
    CALL icat_get_ego
    POP  DE
    JP   C, .fold_flags
    LD   A, E
    AND  EGO_ID_MASK
    CP   EGO_SLOWNESS
    JP   NZ, .ego_flags_ok
    LD   A, (icat_flags_1)
    AND  (0xFF ^ ITR1_SPEED)    ; Strip ITR1_SPEED from cursed Boots of Slowness
    LD   (icat_flags_1), A
.ego_flags_ok:
    LD   HL, icat_flags_0
    LD   A, (ovl_modal_f0)
    OR   (HL)
    LD   (ovl_modal_f0), A
    INC  HL
    LD   A, (ovl_modal_f1)
    OR   (HL)
    LD   (ovl_modal_f1), A
    INC  HL
    LD   A, (ovl_modal_f2)
    OR   (HL)
    LD   (ovl_modal_f2), A
    INC  HL
    LD   A, (ovl_modal_f3)
    OR   (HL)
    LD   (ovl_modal_f3), A

.fold_flags:
    ; Byte 0 -> player_pflags2 (SEARCH, SLOW_DIGEST)
    LD   A, (ovl_modal_f0)
    LD   H, A
    LD   A, (player_pflags2)
    LD   L, A                   ; L = building player_pflags2
    LD   A, H
    AND  ITR0_SEARCH
    JP   Z, .no_srh
    LD   A, L
    OR   PFLAG2_SEARCH
    LD   L, A
.no_srh:
    LD   A, H
    AND  ITR0_SLOW_DIGEST
    JP   Z, .no_sd
    LD   A, L
    OR   PFLAG2_SLOW_DIGEST
    LD   L, A
.no_sd:
    ; Byte 1 -> player_pflags2 (STEALTH, AGGRAVATE, TELEPORT, REGEN) + PFLAG_SPEED
    LD   A, (ovl_modal_f1)
    LD   H, A
    AND  ITR1_STEALTH
    JP   Z, .no_stl
    LD   A, L
    OR   PFLAG2_STEALTH
    LD   L, A
.no_stl:
    LD   A, H
    AND  ITR1_AGGRAVATE
    JP   Z, .no_agg
    LD   A, L
    OR   PFLAG2_AGGRAVATE
    LD   L, A
.no_agg:
    LD   A, H
    AND  ITR1_TELEPORT
    JP   Z, .no_tel
    LD   A, L
    OR   PFLAG2_TELEPORT
    LD   L, A
.no_tel:
    LD   A, H
    AND  ITR1_REGEN
    JP   Z, .no_reg
    LD   A, L
    OR   PFLAG2_REGEN
    LD   L, A
.no_reg:
    LD   A, L
    LD   (player_pflags2), A
    LD   A, H
    AND  ITR1_SPEED
    JP   Z, .no_spd
    LD   A, (player_pflags)
    OR   PFLAG_SPEED
    LD   (player_pflags), A
.no_spd:

    ; Byte 2 -> player_pflags + player_sust_mask
    LD   A, (ovl_modal_f2)
    LD   H, A
    LD   A, (player_pflags)
    LD   L, A
    LD   A, H
    AND  ITR2_RES_FIRE
    JP   Z, .no_rf
    LD   A, L
    OR   PFLAG_RESIST_FIRE
    LD   L, A
.no_rf:
    LD   A, H
    AND  ITR2_RES_ACID
    JP   Z, .no_ra
    LD   A, L
    OR   PFLAG_RESIST_ACID
    LD   L, A
.no_ra:
    LD   A, H
    AND  ITR2_RES_COLD
    JP   Z, .no_rc
    LD   A, L
    OR   PFLAG_RESIST_COLD
    LD   L, A
.no_rc:
    LD   A, H
    AND  ITR2_FREE_ACT
    JP   Z, .no_fa
    LD   A, L
    OR   PFLAG_FREE_ACT
    LD   L, A
.no_fa:
    LD   A, L
    LD   (player_pflags), A
    LD   A, H
    AND  ITR2_SUST_STAT
    CALL NZ, .add_sustain

    ; Byte 3 -> player_pflags, player_pflags2, player_curse_flags
    LD   A, (ovl_modal_f3)
    LD   H, A
    LD   A, (player_pflags)
    LD   L, A
    LD   A, H
    AND  ITR3_SEE_INVIS
    JP   Z, .no_si
    LD   A, L
    OR   PFLAG_SEE_INVIS
    LD   L, A
.no_si:
    LD   A, H
    AND  ITR3_RES_LIGHT
    JP   Z, .no_rl
    LD   A, L
    OR   PFLAG_RESIST_LIGHT
    LD   L, A
.no_rl:
    LD   A, H
    AND  ITR3_FFALL
    JP   Z, .no_ff
    LD   A, L
    OR   PFLAG_FFALL
    LD   L, A
.no_ff:
    LD   A, L
    LD   (player_pflags), A

    LD   A, H
    AND  ITR3_INFRA
    JP   Z, .no_inf
    LD   A, (player_pflags2)
    OR   PFLAG2_INFRA
    LD   (player_pflags2), A
.no_inf:
    LD   A, H
    AND  (ITR3_BLIND | ITR3_TIMID)
    JP   Z, .slot_next
    LD   HL, player_curse_flags
    OR   (HL)
    LD   (HL), A

.slot_next:
    INC  C
    LD   A, C
    CP   EQUIP_END
    JP   C, .slot_loop

    ; Sync passive equipment bits into PL_FLAGS (preserving timed zp_eff_see_inv)
    LD   HL, player_data + PL_FLAGS
    LD   A, (HL)
    AND  (0xFF ^ (PLF_SEE_INV | PLF_SLOW_DIG))
    LD   (HL), A
    LD   A, (player_pflags)
    AND  PFLAG_SEE_INVIS
    JP   NZ, .set_see_inv
    LD   A, (zp_eff_see_inv)
    OR   A
    JP   Z, .chk_slowdig_plf
.set_see_inv:
    LD   A, (HL)
    OR   PLF_SEE_INV
    LD   (HL), A
.chk_slowdig_plf:
    LD   A, (player_pflags2)
    AND  PFLAG2_SLOW_DIGEST
    JP   Z, .chk_curse_disturb
    LD   A, (HL)
    OR   PLF_SLOW_DIG
    LD   (HL), A

.chk_curse_disturb:
    ; TRN-014: disturb on 0->1 onset of cursed blindness or timidity
    LD   A, (ovl_modal_old_curse)
    CPL
    LD   B, A
    LD   A, (player_curse_flags)
    AND  B
    AND  (ITR3_BLIND | ITR3_TIMID)
    JP   Z, .run_calcs
    LD   HL, zp_disturb
    INC  (HL)

.run_calcs:
    ; Preserve drained stats across equipment changes via differential player_eq_stat_mod
    LD   A, (player_data + PL_CON_CUR)
    PUSH AF
    LD   HL, player_eq_stat_mod
    LD   DE, bss_scratch
    LD   BC, STAT_COUNT
    CALL memcpy_hl_de_bc
    CALL player_sync_eq_stat_mod
    LD   BC, 0
.eqd_lp:
    LD   HL, bss_scratch
    ADD  HL, BC
    LD   D, (HL)                ; D = old eq_stat_mod[C]
    LD   HL, player_eq_stat_mod
    ADD  HL, BC
    LD   E, (HL)                ; E = new eq_stat_mod[C]
    LD   A, E
    SUB  D                      ; A = signed delta (new - old)
    JP   Z, .eqd_nx
    LD   L, A                   ; L = diff
    ; Signed overflow iff ((new ^ old) & (new ^ diff)) & 0x80 != 0 (8080 P is parity!)
    LD   A, E
    XOR  D
    LD   H, A                   ; H = new ^ old
    LD   A, E
    XOR  L
    AND  H
    JP   P, .eqd_step_l
    ; Signed delta overflowed (-128..+127): undo old_mod cleanly then apply new_mod
    LD   A, D
    CP   0x80
    JP   NZ, .eqd_neg_ok
    LD   A, 64
    CALL player_step_equip_stat_c
    LD   A, 64
    CALL player_step_equip_stat_c
    JP   .eqd_apply_new
.eqd_neg_ok:
    CPL
    INC  A
    CALL player_step_equip_stat_c
.eqd_apply_new:
    LD   HL, player_eq_stat_mod
    ADD  HL, BC
    LD   A, (HL)
    JP   .eqd_step
.eqd_step_l:
    LD   A, L
.eqd_step:
    CALL player_step_equip_stat_c
.eqd_nx:
    INC  C
    LD   A, C
    CP   STAT_COUNT
    JP   C, .eqd_lp
    POP  AF
    LD   HL, player_data + PL_CON_CUR
    CP   (HL)
    CALL NZ, player_calc_hp
    CALL player_calc_combat
    CALL inv_calc_weight
    CALL player_sync_to_abi
    LD   A, (inv_item_id + EQUIP_LIGHT)
    CP   FI_EMPTY
    JP   Z, .zero_light
    LD   A, (inv_p1 + EQUIP_LIGHT)
    OR   A
    RET  NZ
.zero_light:
    XOR  A
    LD   (player_data + PL_LIGHT_RAD), A
    LD   (zp_light_radius), A
    LD   (abi_light_rad), A
    RET

; .add_sustain — Resolve ITR2_SUST_STAT bitmask for slot C (D=slot_lo, E=raw_ego)
; Preserves BC
.add_sustain:
    LD   A, E
    AND  ITEM_PAGE_BIT
    JP   Z, .sust_not_ring
    LD   A, D
    SUB  ITEM_SLOT_RING_OF_SUSTAIN_STRENGTH
    CP   6
    JP   NC, .sust_not_ring
    LD   E, A
    LD   D, 0
    LD   HL, ovl_modal_sust_ring_tbl
    ADD  HL, DE
    LD   A, (HL)
    JP   .sust_apply
.sust_not_ring:
    LD   A, E
    AND  EGO_ID_MASK
    CP   EGO_HOLY_AVENGER
    LD   A, SUST_STR
    JP   Z, .sust_apply
    LD   A, (ovl_modal_cat_p1)
    CP   7
    JP   NC, .sust_all
    LD   E, A
    LD   D, 0
    LD   HL, ovl_modal_sust_by_p1
    ADD  HL, DE
    LD   A, (HL)
    JP   .sust_apply
.sust_all:
    LD   A, SUST_ALL
.sust_apply:
    LD   HL, player_sust_mask
    OR   (HL)
    LD   (HL), A
    RET

; ============================================================================
; +3: ovl_modal_run_init — UMoria CJS running initialization (player_run.s)
; Input:  A = dir (0..7)
; Output: CF = 1 if initial running step is valid (populates zp_run_dir,
;         run_flags, run_prev_dir, run_count = 0)
;         CF = 0 if dir invalid or immediately blocked (zp_run_dir = 0xFF)
; ============================================================================
ovl_modal_run_init:
    CP   8
    JP   NC, .blocked
    LD   (ovl_modal_run_dir_tmp), A

    ; Compute first step (tx, ty) matching 6502 run_init (step 1 runs through _gl_try_move)
    CALL ovl_modal_dir_delta    ; B = py + dy, C = px + dx
    LD   L, C
    LD   H, B
    LD   (_om_r_t0x), HL

    XOR  A
    LD   (run_count), A
    LD   (run_flags), A
    LD   (_om_r_bits), A

    LD   A, (ovl_modal_run_dir_tmp)
    LD   (zp_run_dir), A
    LD   (run_prev_dir), A
    LD   E, A
    LD   D, 0
    LD   HL, ovl_modal_run_home
    ADD  HL, DE
    LD   A, (HL)
    LD   (ovl_modal_run_cyc), A ; home index in ovl_modal_run_cycle

    ; Deterministic blind initialization keeps only RUNF_OPEN
    LD   A, (zp_eff_blind)
    OR   A
    JP   Z, .init_sides
    LD   A, RUNF_OPEN
    LD   (run_flags), A
.ok:
    SCF
    RET

.init_sides:
    ; Left flank: home + 1, short bit 1, RUNF_BREAK_LEFT
    LD   A, (ovl_modal_run_cyc)
    INC  A
    CALL _om_run_cyc_lookup
    LD   B, 1
    LD   C, RUNF_BREAK_LEFT
    CALL _om_run_init_side

    ; Right flank: home - 1, short bit 4, RUNF_BREAK_RIGHT
    LD   A, (ovl_modal_run_cyc)
    DEC  A
    CALL _om_run_cyc_lookup
    LD   B, 4
    LD   C, RUNF_BREAK_RIGHT
    CALL _om_run_init_side

    LD   A, (run_flags)
    AND  (RUNF_BREAK_LEFT | RUNF_BREAK_RIGHT)
    CP   (RUNF_BREAK_LEFT | RUNF_BREAK_RIGHT)
    JP   Z, .enclosed
    LD   A, (run_flags)
    OR   RUNF_OPEN
    LD   (run_flags), A
    JP   .ok

.enclosed:
    LD   A, (ovl_modal_run_dir_tmp)
    CP   4
    JP   C, .straight
    LD   A, (_om_r_bits)
    AND  10                     ; deep bits (2=left, 8=right)
    CP   2
    JP   Z, .prev_right
    CP   8
    JP   Z, .prev_left
    JP   .ok

.straight:
    CALL _om_run_base_target
    LD   A, (ovl_modal_run_dir_tmp)
    CALL _om_run_wall           ; wall two squares ahead?
    JP   NC, .ok
    LD   A, (_om_r_bits)
    AND  5                      ; short bits (1=left, 4=right)
    CP   1
    JP   Z, .prev_far_right
    CP   4
    JP   Z, .prev_far_left
    JP   .ok

.prev_far_right:
    LD   A, (ovl_modal_run_cyc)
    SUB  2
    JP   .store_prev
.prev_far_left:
    LD   A, (ovl_modal_run_cyc)
    ADD  A, 2
    JP   .store_prev
.prev_right:
    LD   A, (ovl_modal_run_cyc)
    DEC  A
    JP   .store_prev
.prev_left:
    LD   A, (ovl_modal_run_cyc)
    INC  A
.store_prev:
    CALL _om_run_cyc_lookup
    LD   (run_prev_dir), A
    JP   .ok

.blocked:
    LD   A, 0xFF
    LD   (zp_run_dir), A
    OR   A
    RET

; _om_run_init_side — A = side dir, B = short bit, C = RUNF_BREAK_* mask
_om_run_init_side:
    PUSH BC
    PUSH AF
    CALL _om_run_base_player
    POP  AF
    PUSH AF
    CALL _om_run_wall
    POP  DE                     ; D = side dir
    POP  BC
    JP   C, .found
    PUSH BC
    PUSH DE
    CALL _om_run_base_target
    POP  DE
    LD   A, D
    CALL _om_run_wall
    POP  BC
    RET  NC
    LD   A, B
    ADD  A, A                   ; deep wall records next higher bit
    LD   B, A
.found:
    LD   HL, _om_r_bits
    LD   A, (HL)
    OR   B
    LD   (HL), A
    LD   HL, run_flags
    LD   A, (HL)
    OR   C
    LD   (HL), A
    RET

_om_run_cyc_lookup:
    LD   E, A
    LD   D, 0
    LD   HL, ovl_modal_run_cycle
    ADD  HL, DE
    LD   A, (HL)
    RET

_om_run_base_player:
    LD   HL, (abi_player_x)
    LD   (_om_r_tx), HL
    RET

_om_run_base_target:
    LD   HL, (_om_r_t0x)
    LD   (_om_r_tx), HL
    RET

; _om_run_get_tile — Input: A = dir 0..7 from (_om_r_tx, _om_r_ty).
; Updates ovl_modal_run_px/py and _om_r_found. Output: A = tile byte.
_om_run_get_tile:
    LD   E, A
    LD   D, 0
    LD   HL, dir_dx
    ADD  HL, DE
    LD   A, (_om_r_tx)
    ADD  A, (HL)
    LD   (ovl_modal_run_px), A
    LD   C, A
    CP   MAP_COLS
    JP   NC, .oob
    LD   HL, dir_dy
    ADD  HL, DE
    LD   A, (_om_r_ty)
    ADD  A, (HL)
    LD   (ovl_modal_run_py), A
    LD   B, A
    CP   MAP_ROWS
    JP   NC, .oob
    CALL map_get_tile
    JP   C, .oob
    LD   (_om_r_found), A
    RET
.oob:
    LD   A, TILE_WALL_H | FLAG_VISITED
    LD   (_om_r_found), A
    RET

; _om_run_tile_displayed — CF=1 iff (_om_r_found at run_px/py) is currently displayed
_om_run_tile_displayed:
    LD   A, (zp_eff_blind)
    OR   A
    JP   NZ, .no
    LD   A, (abi_player_dlvl)
    OR   A
    JP   Z, .yes
    LD   A, (_om_r_found)
    AND  FLAG_VISITED
    JP   NZ, .yes
    ; Not visited yet: check light radius + LOS from player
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
    LD   A, (ovl_modal_run_px)
    SUB  L
    JP   NC, .dx_p
    CPL
    INC  A
.dx_p:
    LD   C, A
    LD   A, (ovl_modal_run_py)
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
    LD   HL, (ovl_modal_run_px) ; L=tx, H=ty
    LD   C, L
    LD   B, H
    JP   los_check
.yes:
    SCF
    RET
.no:
    OR   A
    RET

; _om_run_terrain_class — CF=1 & A=0 (wall), CF=0 & A=1 (open), CF=0 & A=0xFF (object)
_om_run_terrain_class:
    LD   A, (_om_r_found)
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

; _om_run_wall — CF=1 if square in dir A from (_om_r_tx/y) is displayed as wall
_om_run_wall:
    CALL _om_run_get_tile
    CALL _om_run_tile_displayed
    RET  NC
    JP   _om_run_terrain_class

; ovl_modal_dir_delta — Compute B = abi_player_y + dir_dy[A], C = abi_player_x + dir_dx[A]
ovl_modal_dir_delta:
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

; ============================================================================
; +6: ovl_modal_calc_dig
; Compute digging power in A (0..255) matching 6502 core/calc_dig_cold.s:
;   Bare hands (FI_EMPTY) -> STR >> 2
;   ICAT_DIGGING tool     -> min(255, (STR>>2) + dig_base_table[0..5] + ego*12)
;   Other weapon          -> min(255, (STR>>2) + max(0, PL_TODMG >> 1))
; ============================================================================
ovl_modal_calc_dig:
    LD   A, (player_data + PL_STR_CUR)
    OR   A
    RRA
    OR   A
    RRA
    LD   C, A                   ; C = STR >> 2

    LD   A, (inv_item_id + EQUIP_WEAPON)
    CP   FI_EMPTY
    JP   NZ, .has_weapon
    LD   A, C
    RET

.has_weapon:
    LD   B, A                   ; B = weapon slot_lo
    LD   A, (inv_ego + EQUIP_WEAPON)
    AND  ITEM_PAGE_BIT
    LD   (item_cur_page), A
    LD   A, B
    CALL item_get_category_a
    CP   ICAT_DIGGING
    JP   Z, .is_digger

    ; Regular weapon: (STR >> 2) + max(0, PL_TODMG >> 1)
    LD   A, (player_data + PL_TODMG)
    OR   A
    JP   P, .pos_todmg
    LD   A, C
    RET
.pos_todmg:
    OR   A
    RRA
    ADD  A, C
    RET  NC
    LD   A, 255
    RET

.is_digger:
    LD   A, (item_cur_page)
    OR   A
    JP   Z, .page0_dig
    LD   A, C
    RET
.page0_dig:
    LD   A, B                   ; weapon slot_lo
    SUB  ITEM_SLOT_PICK
    JP   C, .ret_c
    CP   6
    JP   NC, .ret_c
    LD   B, A                   ; B = 0..5 index
    LD   E, A
    LD   D, 0
    LD   HL, .dig_base_tbl
    ADD  HL, DE
    LD   A, C
    ADD  A, (HL)
    JP   C, .sat_255
    LD   C, A
    LD   A, B
    CP   2                      ; Only base Pick (0) and Shovel (1) add ego*12
    JP   NC, .ret_c
    LD   A, (inv_ego + EQUIP_WEAPON)
    AND  EGO_ID_MASK
    JP   Z, .ret_c
    ADD  A, A                   ; *2
    ADD  A, A                   ; *4
    LD   D, A
    ADD  A, A                   ; *8
    ADD  A, D                   ; *12
    JP   C, .sat_255
    ADD  A, C
    RET  NC
.sat_255:
    LD   A, 255
    RET
.ret_c:
    LD   A, C
    RET

.dig_base_tbl:
    DB   20, 6, 32, 44, 18, 30

; ============================================================================
; +9: ovl_modal_exchange_weapon
; Swap EQUIP_WEAPON (22) <-> EQUIP_SECONDARY (33).
; Checks IF_CURSED on EQUIP_WEAPON if occupied. Calls ovl_modal_recalc_equipment.
; Output: CF = 1 swapped, CF = 0 refused or both empty.
; ============================================================================
ovl_modal_exchange_weapon:
    ; Corrupt-save guard: EQUIP_SECONDARY must map to EQUIP_WEAPON or be empty (6502 item_exchange.s)
    LD   A, (inv_item_id + EQUIP_SECONDARY)
    CP   FI_EMPTY
    JP   Z, .sec_ok
    LD   B, A
    LD   A, (inv_ego + EQUIP_SECONDARY)
    AND  ITEM_PAGE_BIT
    LD   (item_cur_page), A
    LD   A, B
    CALL item_get_category_a
    LD   E, A
    LD   D, 0
    LD   HL, equip_slot_for_cat
    ADD  HL, DE
    LD   A, (HL)
    CP   EQUIP_WEAPON
    JP   NZ, .no_wep
.sec_ok:
    LD   A, (inv_item_id + EQUIP_WEAPON)
    CP   FI_EMPTY
    JP   NZ, .chk_cursed
    LD   A, (inv_item_id + EQUIP_SECONDARY)
    CP   FI_EMPTY
    JP   NZ, .do_swap
.no_wep:
    LD   HL, _om_str_no_wep
    CALL msg_print_str
    OR   A                      ; Both empty / invalid secondary -> CF = 0
    RET

.chk_cursed:
    LD   A, (inv_flags + EQUIP_WEAPON)
    AND  IF_CURSED
    JP   Z, .do_swap
    LD   A, HSTR_PIW_CURSED
    CALL msg_print_huff
    OR   A                      ; Cursed weapon cannot be sheathed -> CF = 0
    RET

.do_swap:
    ; Swap 8 contiguous arrays (inv_item_id..inv_ego), each TOTAL_INV_SLOTS wide
    LD   HL, inv_item_id + EQUIP_WEAPON
    LD   DE, inv_item_id + EQUIP_SECONDARY
    LD   B, 8
.swap_lp:
    LD   C, (HL)
    LD   A, (DE)
    LD   (HL), A
    LD   A, C
    LD   (DE), A
    PUSH BC
    LD   BC, TOTAL_INV_SLOTS
    ADD  HL, BC
    EX   DE, HL
    ADD  HL, BC
    EX   DE, HL
    POP  BC
    DEC  B
    JP   NZ, .swap_lp

    CALL ovl_modal_recalc_equipment
    LD   A, EQUIP_WEAPON
    LD   HL, _om_str_primary
    CALL .report_slot
    LD   A, EQUIP_SECONDARY
    LD   HL, _om_str_secondary
    CALL .report_slot
    SCF
    RET

.report_slot:
    PUSH AF
    LD   E, A
    LD   D, 0
    PUSH HL
    LD   HL, inv_item_id
    ADD  HL, DE
    LD   A, (HL)
    POP  HL
    CP   FI_EMPTY
    JP   NZ, .do_rep
    POP  AF
    RET
.do_rep:
    LD   DE, line_buf
    CALL _om_append_str
    POP  AF
    LD   C, A                   ; C = slot index
    LD   B, 0
    LD   HL, inv_flags
    ADD  HL, BC
    LD   B, C                   ; B = slot index
    LD   C, (HL)                ; C = saved inv_flags
    PUSH HL
    PUSH BC
    LD   A, C
    AND  (0xFF ^ IF_SENSED)     ; mask IF_SENSED (6502 item_append_desc never prints " (magik)")
    LD   (HL), A
    LD   A, B
    CALL item_format_inv_slot
    POP  BC
    POP  HL
    LD   (HL), C
    LD   HL, line_buf
    JP   msg_print_str

; ============================================================================
; +12: ovl_modal_direction_prompt
; Displays "Direction?" on MSG_ROW0, waits for direction key:
;   hjkl/yubn, HJKL/YUBN, KEY_UP..KEY_RIGHT, 12346789.
; Output: CF = 1 -> A = D = dir (0..7), stores df_dir_idx, df_target_x/y
;         CF = 0 -> cancelled / invalid key
; ============================================================================
ovl_modal_direction_prompt:
    LD   A, (repeat_cmd)
    OR   A
    JP   Z, .prompt_user
    LD   A, (repeat_dir_idx)
    CP   0xFF
    JP   Z, .prompt_user
    LD   (df_dir_idx), A
    CALL ovl_modal_dir_delta    ; B = target_y, C = target_x
    LD   A, C
    LD   (df_target_x), A
    LD   A, B
    LD   (df_target_y), A
    LD   A, (df_dir_idx)
    LD   D, A
    SCF
    RET

.prompt_user:
    CALL msg_clear
    LD   A, HSTR_DF_DIRECTION
    CALL msg_print_huff
    CALL screen_flush
    CALL input_get_key
    LD   C, A                   ; C = pressed key
    CALL msg_clear

    LD   HL, ovl_modal_dir_key_tbl
.key_lp:
    LD   A, (HL)
    OR   A
    JP   Z, .cancelled
    INC  HL
    LD   D, (HL)                ; D = dir
    INC  HL
    CP   C
    JP   NZ, .key_lp

    LD   A, D
    LD   (df_dir_idx), A
    CALL ovl_modal_dir_delta    ; B = target_y, C = target_x
    LD   A, C
    LD   (df_target_x), A
    LD   A, B
    LD   (df_target_y), A
    LD   A, (repeat_cmd)
    OR   A
    JP   Z, .done_ok
    LD   A, (df_dir_idx)
    LD   (repeat_dir_idx), A
    CALL map_get_tile
    JP   NC, .tile_ok
    LD   A, 0xFF
.tile_ok:
    LD   (repeat_target_tile), A
.done_ok:
    LD   A, (df_dir_idx)
    LD   D, A
    SCF
    RET

.cancelled:
    OR   A
    RET

; ============================================================================
; +15: ovl_modal_player_attack — Player melee round against (B=y, C=x)
; Output: CF = 1 if turn consumed (monster at target), CF = 0 if none
; ============================================================================
ovl_modal_player_attack:
    CALL player_search_mode_off
    CALL monster_find_at        ; B=y, C=x -> CF=1, A=slot, HL=ptr
    JP   C, .has_mon
    OR   A                      ; CF = 0
    RET

.has_mon:
    LD   (cmb_slot), A
    LD   (_om_mon_ptr), HL
    INC  HL
    INC  HL                     ; MX_TYPE (2)
    LD   A, (HL)
    LD   (cmb_type), A

    ; Visibility & wake/provoke on melee target
    INC  HL                     ; MX_HP_LO (3)
    INC  HL                     ; MX_HP_HI (4)
    INC  HL                     ; MX_FLAGS (5)
    LD   A, (HL)
    LD   C, A
    AND  MF_VISIBLE
    LD   B, 0
    JP   Z, .not_lit
    INC  B
.not_lit:
    LD   A, B
    LD   (cmb_target_lit), A
    LD   A, C
    OR   (MF_AWAKE | MF_PROVOKED)
    LD   (HL), A
    INC  HL                     ; MX_SPEED_CNT (6)
    INC  HL                     ; MX_SLEEP_CUR (7)
    LD   (HL), 0

    ; --- Compute melee_tohit_bonus = PL_TOHIT (+ penalties for unarmed/too-heavy, skip launchers) ---
    LD   A, (player_data + PL_TOHIT)
    LD   B, A                   ; B = signed bonus
    LD   A, (inv_item_id + EQUIP_WEAPON)
    CP   FI_EMPTY
    JP   Z, .pen_unarmed
    LD   A, (wield_missile_type)
    OR   A
    JP   NZ, .bonus_done        ; launchers/ammo in melee skip weight check
    LD   HL, (wield_weight_lo)
    LD   A, H
    OR   L
    JP   Z, .pen_unarmed
    CALL _om_str15_minus_wt     ; DE = STR*15 - wt (CF=1 if negative)
    JP   NC, .bonus_done
    LD   A, D
    CP   0xFF
    JP   NZ, .cap_heavy
    LD   A, E
    OR   A
    JP   M, .add_heavy
.cap_heavy:
    LD   A, 0x80                ; clamp -128
.add_heavy:
    ADD  A, B
    LD   B, A
    JP   .bonus_done
.pen_unarmed:
    LD   A, B
    SUB  3
    LD   B, A
.bonus_done:
    LD   A, B
    LD   (_om_melee_bonus), A

    ; --- Compute total BTH (16-bit, matching 6502 combat_calc_tohit_common) ---
    LD   A, (player_data + PL_CLASS)
    LD   E, A
    LD   D, 0
    LD   A, CLASS_PROP_SIZE
    CALL mul_de_a
    LD   DE, class_properties + 3
    ADD  HL, DE
    LD   C, (HL)                ; C = class BTH (u8)

    LD   A, (player_data + PL_RACE)
    LD   E, A
    LD   D, 0
    LD   A, RACE_PROP_SIZE
    CALL mul_de_a
    LD   DE, race_properties + 7
    ADD  HL, DE
    LD   A, (HL)                ; A = signed race BTH
    LD   L, C
    LD   H, 0
    CALL hl_add_signed_a
    CALL _om_clamp_hl_u8
    LD   C, A

    ; +5 bless, +12 heroism (class+race+buffs <= 107 < 255)
    LD   A, (zp_eff_bless)
    OR   A
    JP   Z, .no_bless
    LD   A, C
    ADD  A, 5
    LD   C, A
.no_bless:
    LD   A, (zp_eff_hero)
    OR   A
    JP   Z, .no_hero
    LD   A, C
    ADD  A, 12
    LD   C, A
.no_hero:

    ; Unlit halves BTH and uses mult=1 instead of 3 (6502 combat.s:384-395)
    LD   A, (cmb_target_lit)
    OR   A
    LD   B, 3
    JP   NZ, .lit_mult_ok
    LD   A, C
    OR   A
    RRA
    LD   C, A
    LD   B, 1
.lit_mult_ok:
    ; + signed(_om_melee_bonus) * mult in 16 bits, floor at 0
    LD   A, (_om_melee_bonus)
    OR   A
    JP   P, .pos_b
    CPL
    INC  A
    LD   E, A
    LD   D, 0
    LD   A, B
    CALL mul_de_a
    EX   DE, HL                 ; DE = |bonus| * mult
    LD   L, C
    LD   H, 0
    CALL sub_hl_de
    JP   NC, .b_done
    LD   HL, 0
    JP   .b_done
.pos_b:
    LD   E, A
    LD   D, 0
    LD   A, B
    CALL mul_de_a
    LD   E, C
    LD   D, 0
    ADD  HL, DE
.b_done:

    ; + (PL_LEVEL * class_level_adj[class*5 + 0]) >> (!lit ? 1 : 0)
    PUSH HL
    CALL _om_calc_lvl_bth_hl    ; HL = level * class_bth (16-bit)
    LD   A, (cmb_target_lit)
    OR   A
    JP   NZ, .lvl_lit_ok
    LD   A, H
    OR   A
    RRA
    LD   H, A
    LD   A, L
    RRA
    LD   L, A
.lvl_lit_ok:
    POP  DE
    ADD  HL, DE
    LD   (cmb_total_tohit), HL

    ; --- Compute blow count (1..4; unarmed=2, launcher=1) ---
    CALL _om_calc_blows
    LD   (cmb_blow_count), A

    XOR  A
    LD   (cmb_any_hit), A
    LD   (cmb_hit_count), A
    LD   (cmb_dead), A
    LD   A, (cmb_blow_count)
    LD   B, A

.blow_lp:
    PUSH BC
    ; Roll d20 (0..19 -> 1..20): 1=miss, 20=hit, else (tohit>=2 && rng16(tohit)>=cr_ac)
    LD   A, 20
    CALL rng_range
    OR   A
    JP   Z, .next_blow          ; natural 1: always miss
    CP   19
    JP   Z, .hit                ; natural 20: always hit
    LD   HL, (cmb_total_tohit)
    LD   A, H
    OR   A
    JP   NZ, .roll16
    LD   A, L
    CP   2
    JP   C, .next_blow          ; tohit < 2: miss
.roll16:
    CALL _mc_rng_range_16       ; HL in [0, tohit-1]
    LD   A, H
    OR   A
    JP   NZ, .hit               ; roll >= 256 > any 8-bit AC
    LD   E, L
    LD   A, (cmb_type)
    LD   C, A
    LD   B, 0
    LD   HL, cr_ac
    ADD  HL, BC
    LD   A, E
    CP   (HL)                   ; roll >= cr_ac -> hit
    JP   C, .next_blow

.hit:
    LD   A, 1
    LD   (cmb_any_hit), A
    LD   HL, cmb_hit_count
    INC  (HL)

    ; Confuse-on-hit from Monster Confusion scroll (6502 combat.s:132-157: silent, on hit only)
    LD   A, (zp_confuse_melee)
    OR   A
    JP   Z, .no_conf_hit
    XOR  A
    LD   (zp_confuse_melee), A
    LD   A, (cmb_type)
    LD   E, A
    LD   D, 0
    LD   HL, cr_cdefense
    ADD  HL, DE
    LD   A, (HL)
    AND  CD_NO_SLEEP
    JP   NZ, .no_conf_hit
    LD   HL, (_om_mon_ptr)
    LD   DE, MX_CONFUSE
    ADD  HL, DE
    LD   A, (HL)
    OR   A
    JP   NZ, .conf_stack
    PUSH HL
    LD   A, 16
    CALL rng_range
    POP  HL
    ADD  A, 2                   ; 2..17
    JP   .conf_store
.conf_stack:
    ADD  A, 3
    JP   NC, .conf_store
    LD   A, 255
.conf_store:
    LD   (HL), A
.no_conf_hit:

    ; Roll weapon dice (unarmed or launcher in melee -> 1d2 per 6502 combat.s:636-642)
    LD   A, (inv_item_id + EQUIP_WEAPON)
    CP   FI_EMPTY
    JP   Z, .unarmed_1d2
    LD   A, (wield_missile_type)
    OR   A
    JP   Z, .armed_dmg
    CP   4
    JP   C, .unarmed_1d2
.armed_dmg:
    LD   A, (wield_dmg_packed)
    LD   D, A
    RRCA
    RRCA
    RRCA
    RRCA
    AND  0x0F
    LD   B, A                   ; dice
    LD   A, D
    AND  0x0F
    LD   C, A                   ; sides
    OR   A
    JP   Z, .unarmed_1d2
    LD   A, B
    OR   A
    JP   Z, .unarmed_1d2
    CALL roll_dice_bc           ; A = min(sum, 255)
    LD   L, A
    LD   H, 0
    JP   .after_base_dmg
.unarmed_1d2:
    LD   B, 1
    LD   C, 2
    CALL roll_dice_bc
    LD   L, A
    LD   H, 0

.after_base_dmg:
    ; Apply ego weapon slays (armed melee weapon only; launchers skipped)
    LD   A, (inv_item_id + EQUIP_WEAPON)
    CP   FI_EMPTY
    JP   Z, .after_ego
    LD   A, (wield_missile_type)
    OR   A
    JP   Z, .do_ego
    CP   4
    JP   C, .after_ego
.do_ego:
    CALL _om_apply_ego_slays

.after_ego:
    ; Critical hit check
    CALL _om_apply_critical

    ; + signed PL_TODMG, clamp to [0, 255]
    LD   A, (player_data + PL_TODMG)
    CALL hl_add_signed_a
    CALL _om_clamp_hl_u8
    LD   L, A
    LD   H, 0
.dmg_ok:
    ; Subtract HL from monster HP (_om_mon_ptr + MX_HP_LO/HI)
    EX   DE, HL                 ; DE = dmg
    LD   HL, (_om_mon_ptr)
    INC  HL
    INC  HL
    INC  HL                     ; HL -> MX_HP_LO
    PUSH HL                     ; save &MX_HP_LO
    CALL ld_hl_ind_hl           ; HL = hp
    CALL sub_hl_de              ; HL = hp - dmg; CF=borrow, Z=(HL==0)
    JP   C, .mon_died
    JP   Z, .mon_died
    EX   DE, HL                 ; DE = new hp
    POP  HL                     ; HL -> MX_HP_LO
    LD   (HL), E
    INC  HL
    LD   (HL), D
    JP   .next_blow

.mon_died:
    POP  HL                     ; HL -> MX_HP_LO
    LD   (HL), 0
    INC  HL
    LD   (HL), 0
    LD   A, 1
    LD   (cmb_dead), A
    POP  BC
    JP   .blows_done

.next_blow:
    POP  BC
    DEC  B
    JP   NZ, .blow_lp

.blows_done:
    LD   A, (cmb_type)
    CALL monster_get_name_ptr
    LD   DE, line_buf
    LD   A, (cmb_dead)
    OR   A
    JP   NZ, .msg_slain
    LD   A, (cmb_any_hit)
    OR   A
    JP   NZ, .msg_hit
    LD   BC, _om_str_miss_pre
    CALL _om_fmt_prefix
    JP   .msg_dot
.msg_hit:
    LD   BC, _om_str_hit_pre
    CALL _om_fmt_prefix
    LD   A, (cmb_blow_count)
    CP   2
    JP   C, .msg_dot
    LD   A, ' '
    LD   (DE), A
    INC  DE
    LD   A, '('
    LD   (DE), A
    INC  DE
    LD   A, (cmb_hit_count)
    CALL fmt_u8_dec
    LD   A, '/'
    LD   (DE), A
    INC  DE
    LD   A, (cmb_blow_count)
    CALL fmt_u8_dec
    LD   A, ')'
    LD   (DE), A
    INC  DE
    JP   .msg_dot
.msg_slain:
    LD   BC, _om_str_slay_pre
    CALL _om_fmt_prefix
.msg_dot:
    LD   A, '.'
    LD   (DE), A
    INC  DE
    XOR  A
    LD   (DE), A
    LD   HL, line_buf
    CALL msg_print_str

    LD   A, (cmb_dead)
    OR   A
    JP   Z, .atk_done
    LD   A, (cmb_slot)
    CALL ovl_modal_kill_monster

.atk_done:
    SCF
    RET

; ============================================================================
; +18: ovl_modal_kill_monster — Remove dead monster slot A, stage drops, award XP
; Input:  A = monster slot (0..47)
; ============================================================================
ovl_modal_kill_monster:
    LD   (cmb_slot), A
    CALL monster_get_ptr
    RET  C
    LD   BC, MX_TYPE
    ADD  HL, BC
    LD   A, (HL)
    LD   (cmb_type), A

    CALL recall_inc_kills_slot
    LD   A, (cmb_slot)
    CALL monster_remove
    LD   HL, zp_dirty_count
    INC  (HL)
    LD   A, (cmb_type)
    CALL monster_death_stage

    ; VMS XP: (cr_xp * cr_level) / pl_lvl + fractional carry in PL_XP_FRAC
    LD   A, (cmb_type)
    LD   E, A
    LD   D, 0
    LD   HL, cr_level
    ADD  HL, DE
    LD   A, (HL)                ; A = cr_level
    OR   A
    JP   Z, .chk_balrog

    PUSH AF                     ; save cr_level
    LD   HL, cr_xp_lo
    ADD  HL, DE
    LD   C, (HL)
    LD   HL, cr_xp_hi
    ADD  HL, DE
    LD   B, (HL)                ; BC = cr_xp (16-bit)
    POP  AF
    ; 16x8 unsigned BC * A -> E:HL (24-bit)
    CALL _om_mul_bc_a           ; E:HL = cr_xp * cr_level

    ; Divide 24-bit E:HL by pl_lvl -> quotient E:HL, remainder C
    LD   A, (player_data + PL_LEVEL)
    OR   A
    JP   NZ, .pl_ok
    INC  A
.pl_ok:
    LD   B, A                   ; B = pl_lvl (1..40)
    CALL _om_div_24_b           ; E:HL = xp_int, C = rem (< B)

    ; Fractional XP: add (rem * 65536) / pl_lvl to 16-bit PL_XP_FRAC_LO/HI
    PUSH DE
    PUSH HL
    LD   A, C
    OR   A
    JP   Z, .no_frac
    CALL _om_frac16_c_div_b     ; HL = (C * 65536) / B
    EX   DE, HL
    LD   HL, (player_data + PL_XP_FRAC_LO)
    ADD  HL, DE
    LD   (player_data + PL_XP_FRAC_LO), HL
    JP   NC, .no_frac
    POP  HL
    POP  DE
    LD   BC, 1
    ADD  HL, BC
    JP   NC, .add_xp
    INC  E
    JP   .add_xp
.no_frac:
    POP  HL
    POP  DE
.add_xp:
    LD   A, E
    OR   H
    OR   L
    CALL NZ, _om_add_xp_24

.chk_balrog:
    LD   A, (cmb_type)
    CALL monster_is_balrog_slot
    RET  NZ
    LD   A, (zp_game_flags)
    LD   B, A
    AND  GAME_FLAG_WINNER
    RET  NZ
    LD   A, B
    OR   GAME_FLAG_WINNER
    LD   (zp_game_flags), A
    LD   (abi_game_flags), A
    LD   HL, _om_str_victory
    CALL msg_print_str
    JP   sound_bell

; ============================================================================
; Private Helpers for M4 Combat & XP
; ============================================================================

; _om_str15_minus_wt — Compute DE = (PL_STR_CUR * 15) - wield_weight.
; Output: CF = 1 if heavy (DE < 0), CF = 0 if >= 0. Clobbers AF, DE.
_om_str15_minus_wt:
    PUSH HL
    LD   A, (player_data + PL_STR_CUR)
    LD   L, A
    LD   H, 0
    ADD  HL, HL
    ADD  HL, HL
    ADD  HL, HL
    ADD  HL, HL                 ; * 16
    LD   E, A
    LD   D, 0
    CALL sub_hl_de              ; * 15
    EX   DE, HL
    LD   HL, (wield_weight_lo)
    EX   DE, HL
    CALL sub_hl_de              ; CF=1 if heavy
    EX   DE, HL
    POP  HL
    RET

; _om_calc_blows — Compute melee blows (1..4; 6502 combat.s + 7x6 tables.s).
_om_calc_blows:
    ; DEX bracket (0..5): <10, <19, <68, <108, <118, >=118
    LD   A, (player_data + PL_DEX_CUR)
    LD   C, 0
    CP   10
    JP   C, .col_ok
    INC  C
    CP   19
    JP   C, .col_ok
    INC  C
    CP   68
    JP   C, .col_ok
    INC  C
    CP   108
    JP   C, .col_ok
    INC  C
    CP   118
    JP   C, .col_ok
    INC  C
.col_ok:
    LD   A, (inv_item_id + EQUIP_WEAPON)
    CP   FI_EMPTY
    JP   Z, .unarmed
    LD   A, (wield_missile_type)
    OR   A
    JP   NZ, .one
    LD   HL, (wield_weight_lo)
    LD   A, H
    OR   L
    JP   Z, .unarmed
    CALL _om_str15_minus_wt
    JP   C, .one

    ; ratio = (PL_STR_CUR * 10) / wield_weight_lo (weight >= 512 -> 0)
    LD   A, (wield_weight_hi)
    CP   2
    JP   NC, .row_zero
    LD   HL, (wield_weight_lo)
    EX   DE, HL
    LD   A, (player_data + PL_STR_CUR)
    LD   L, A
    LD   H, 0
    LD   A, 10
    PUSH BC
    PUSH DE
    CALL mul_hl_a
    POP  DE
    POP  BC
    LD   B, 0
.div_wt:
    CALL sub_hl_de
    JP   C, .ratio_ok
    INC  B
    LD   A, B
    CP   9
    JP   C, .div_wt
.ratio_ok:
    LD   A, B
    ; Bracket 0..6: <2, <3, <4, <5, <7, <9, >=9
    LD   B, 0
    CP   2
    JP   C, .row_ok
    INC  B
    CP   3
    JP   C, .row_ok
    INC  B
    CP   4
    JP   C, .row_ok
    INC  B
    CP   5
    JP   C, .row_ok
    INC  B
    CP   7
    JP   C, .row_ok
    INC  B
    CP   9
    JP   C, .row_ok
    INC  B                      ; row 0..6
    JP   .row_ok
.row_zero:
    LD   B, 0
.row_ok:
    ; idx = B * 6 + C
    LD   A, B
    ADD  A, A
    ADD  A, B
    ADD  A, A
    ADD  A, C
    LD   E, A
    LD   D, 0
    LD   HL, _om_blows_tbl
    ADD  HL, DE
    LD   A, (HL)
    RET
.unarmed:
    LD   A, 2
    RET
.one:
    LD   A, 1
    RET

; _om_apply_ego_slays — Multiply/enhance damage HL using weapon ego & wield_flags.
_om_apply_ego_slays:
    LD   A, (cmb_type)
    LD   E, A
    LD   D, 0
    PUSH HL
    LD   HL, cr_mflags
    ADD  HL, DE
    LD   B, (HL)                ; B = cr_mflags
    LD   HL, cr_cdefense
    ADD  HL, DE
    LD   C, (HL)                ; C = cr_cdefense
    POP  HL

    LD   A, (inv_ego + EQUIP_WEAPON)
    AND  EGO_ID_MASK
    CP   EGO_SLAY_DRAGON
    JP   Z, .slay_drg
    CP   EGO_SLAY_UNDEAD
    JP   Z, .slay_und
    CP   EGO_SLAY_EVIL
    JP   Z, .slay_evl
    CP   EGO_SLAY_ANIMAL
    JP   Z, .slay_anm
    CP   EGO_HOLY_AVENGER
    JP   Z, .slay_ha
    CP   EGO_FLAME_TONGUE
    JP   Z, .ego_flame
    CP   EGO_FROST_BRAND
    JP   Z, .ego_frost
    CP   EGO_AMMO_FIRE
    JP   Z, .ego_flame
    CP   EGO_AMMO_SLAY_EVIL
    JP   Z, .slay_ammo_evl
    CP   EGO_DRAGON_SLAYING
    JP   Z, .slay_ammo_drg
    CP   EGO_AMMO_SLAY_ANIMAL
    JP   Z, .slay_anm

    ; Non-ego flag checks (unique/wield_flags fallback)
    LD   A, (wield_flags_1)
    AND  ITR1_SLAY_DRAGON
    JP   NZ, .slay_drg
    LD   A, (wield_flags_2)
    AND  ITR2_SLAY_UNDEAD
    JP   NZ, .slay_und
    LD   A, (wield_flags_1)
    AND  ITR1_SLAY_EVIL
    JP   NZ, .slay_evl
    LD   A, (wield_flags_1)
    AND  ITR1_SLAY_ANIMAL
    JP   NZ, .slay_anm
    LD   A, (wield_flags_2)
    AND  ITR2_FLAME_TONGUE
    JP   NZ, .ego_flame
    LD   A, (wield_flags_2)
    AND  ITR2_FROST_BRAND
    JP   NZ, .ego_frost
    RET

.slay_drg:
    LD   A, B
    AND  CF_DRAGON
    RET  Z
    ADD  HL, HL
    ADD  HL, HL
    JP   _om_clamp_dmg_255
.slay_ammo_drg:
    LD   A, B
    AND  CF_DRAGON              ; -> x5
    RET  Z
    LD   D, H
    LD   E, L
    ADD  HL, HL
    ADD  HL, HL
    ADD  HL, DE
    JP   _om_clamp_dmg_255
.slay_ammo_evl:
    LD   A, B
    AND  CF_EVIL                ; -> x3
    RET  Z
    JP   .mul3
.slay_und:
    LD   A, B
    AND  CF_UNDEAD
    RET  Z
.mul3:
    LD   D, H
    LD   E, L
    ADD  HL, HL
    ADD  HL, DE
    JP   _om_clamp_dmg_255
.slay_evl:
    LD   A, B
    AND  CF_EVIL
    RET  Z
    ADD  HL, HL
    JP   _om_clamp_dmg_255
.slay_anm:
    LD   A, B
    AND  CF_ANIMAL
    RET  Z
    ADD  HL, HL
    JP   _om_clamp_dmg_255
.slay_ha:
    LD   A, B
    AND  CF_UNDEAD              ; -> x3
    JP   NZ, .mul3
    LD   A, B
    AND  CF_EVIL                ; -> x2 (6502 ego_items.s:415-425)
    RET  Z
    ADD  HL, HL
    JP   _om_clamp_dmg_255
.ego_flame:
    LD   A, C
    AND  CD_FIRE                ; vulnerable to fire
    JP   Z, .elem_2d4
    JP   .elem_15x_2d4
.ego_frost:
    LD   A, C
    AND  CD_FROST               ; vulnerable to frost
    JP   Z, .elem_2d4
.elem_15x_2d4:
    LD   A, H
    OR   A
    RRA
    LD   D, A
    LD   A, L
    RRA
    LD   E, A
    ADD  HL, DE                 ; 1.5x when vulnerable
    CALL _om_clamp_dmg_255
.elem_2d4:
    PUSH HL
    LD   B, 2
    LD   C, 4
    CALL roll_dice_bc           ; A = +2d4 unconditional
    LD   L, A
    LD   H, 0
    POP  DE
    ADD  HL, DE
_om_clamp_dmg_255:
    LD   A, H
    OR   A
    RET  Z
    LD   HL, 255
    RET

; _om_apply_critical — Roll VMS melee critical on HL damage (6502 combat.s:689-780).
_om_apply_critical:
    LD   A, (inv_item_id + EQUIP_WEAPON)
    CP   FI_EMPTY
    RET  Z
    LD   A, (wield_missile_type)
    OR   A
    JP   Z, .cr_arm
    CP   4
    RET  C                      ; launcher: no melee crits
.cr_arm:
    PUSH HL                     ; save dmg
    ; chance = wield_weight + class_bth_per_lvl*PL_LEVEL + 5*signed(_om_melee_bonus)
    CALL _om_calc_lvl_bth_hl
    EX   DE, HL
    LD   HL, (wield_weight_lo)
    ADD  HL, DE
    PUSH HL
    LD   A, (_om_melee_bonus)
    OR   A
    JP   M, .cr_neg
    LD   E, A
    LD   D, 0
    LD   A, 5
    CALL mul_de_a
    POP  DE
    ADD  HL, DE
    JP   .no_w_wt
.cr_neg:
    CPL
    INC  A
    LD   E, A
    LD   D, 0
    LD   A, 5
    CALL mul_de_a
    EX   DE, HL
    POP  HL
    CALL sub_hl_de
    JP   NC, .no_w_wt
    POP  HL                     ; chance <= 0 -> no crit
    RET
.no_w_wt:
    PUSH HL                     ; chance
    CALL _om_rng_u16_5000       ; HL = 0..4999
    POP  DE                     ; DE = chance
    CALL cmp_hl_de
    POP  HL                     ; HL = dmg
    RET  NC                     ; no crit if roll >= chance

    PUSH HL
    CALL _om_rng_u16_650        ; HL = 0..649
    LD   A, (inv_item_id + EQUIP_WEAPON)
    CP   FI_EMPTY
    JP   Z, .no_cw
    EX   DE, HL
    LD   HL, (wield_weight_lo)
    ADD  HL, DE
.no_cw:
    EX   DE, HL                 ; DE = crit severity k
    POP  HL                     ; HL = dmg
    LD   A, D
    CP   (400 >> 8)
    JP   C, .c2
    JP   NZ, .chk700
    LD   A, E
    CP   (400 & 0xFF)
    JP   C, .c2
.chk700:
    LD   A, D
    CP   (700 >> 8)
    JP   C, .c3
    JP   NZ, .chk900
    LD   A, E
    CP   (700 & 0xFF)
    JP   C, .c3
.chk900:
    LD   A, D
    CP   (900 >> 8)
    JP   C, .c4
    JP   NZ, .c5
    LD   A, E
    CP   (900 & 0xFF)
    JP   C, .c4
.c5:
    LD   D, H
    LD   E, L
    ADD  HL, HL
    ADD  HL, HL
    ADD  HL, DE
    LD   DE, 20
    ADD  HL, DE
    JP   _om_clamp_dmg_255
.c4:
    ADD  HL, HL
    ADD  HL, HL
    LD   DE, 15
    ADD  HL, DE
    JP   _om_clamp_dmg_255
.c3:
    LD   D, H
    LD   E, L
    ADD  HL, HL
    ADD  HL, DE
    LD   DE, 10
    ADD  HL, DE
    JP   _om_clamp_dmg_255
.c2:
    ADD  HL, HL
    LD   DE, 5
    ADD  HL, DE
    JP   _om_clamp_dmg_255

_om_rng_u16_5000:
    LD   BC, 30000
    LD   DE, 5000
    JP   _om_rng_u16_mod

_om_rng_u16_650:
    LD   BC, 32500
    LD   DE, 650

_om_rng_u16_mod:
.rej:
    CALL rng_next_u16
    LD   A, H
    AND  0x7F                   ; 0..32767
    LD   H, A
    LD   A, L
    SUB  C
    LD   A, H
    SBC  A, B                   ; >= multiple*N -> reject for uniform distribution
    JP   NC, .rej
.lp:
    CALL sub_hl_de
    JP   NC, .lp
    ADD  HL, DE
    RET

; _om_fmt_prefix — Copy prefix string BC then monster name HL into DE.
_om_fmt_prefix:
    PUSH HL
    LD   H, B
    LD   L, C
    CALL _om_append_str
    POP  HL
_om_append_str:
    LD   A, (HL)
    OR   A
    RET  Z
    LD   (DE), A
    INC  HL
    INC  DE
    JP   _om_append_str

; _om_mul_bc_a — 16x8 unsigned BC * A -> 24-bit E:HL
_om_mul_bc_a:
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

; _om_div_24_b — Divide 24-bit E:HL by B (1..255) -> quotient E:HL, rem C
_om_div_24_b:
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

; _om_frac16_c_div_b — Compute HL = (C * 65536) / B where C < B
_om_frac16_c_div_b:
    LD   HL, 0
    LD   A, C
    LD   D, 16
.lp:
    ADD  HL, HL
    ADD  A, A
    JP   C, .sub
    CP   B
    JP   C, .nx
.sub:
    SUB  B
    INC  L
.nx:
    DEC  D
    JP   NZ, .lp
    RET

; _om_add_xp_24 — Add 24-bit E:HL to PL_XP_0..2, update PL_MAX_XP, check levelups.
_om_add_xp_24:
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
    JP   NC, _om_sync_exit
    CALL _om_cmp_xp_thresh      ; CF=1 if PL_XP < _om_tmp24
    JP   C, _om_sync_exit

.do_lvlup:
    ; Save threshold(old_level) before incrementing level, heal to FULL HP, halve excess XP (6502 combat.s)
    LD   HL, player_data + PL_LEVEL
    INC  (HL)
    CALL player_calc_hp
    LD   HL, (player_data + PL_MHP_LO)
    LD   (player_data + PL_HP_LO), HL
    CALL player_calc_combat
    LD   A, 1
    LD   (levelup_magic_pending), A

    ; Halve excess XP above _om_tmp24: excess = (PL_XP - _om_tmp24) >> 1 (with 16-bit frac), PL_XP = thresh + excess
    LD   HL, (_om_tmp24)
    EX   DE, HL
    LD   A, (player_data + PL_XP_2)
    LD   B, A
    LD   HL, (player_data + PL_XP_0)
    CALL sub_hl_de
    LD   A, (_om_tmp24 + 2)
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

_om_sync_exit:
    ; Sync PL_MAX_XP = max(PL_MAX_XP, PL_XP) after any excess halving (combat.s:1128)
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

; _om_cmp_xp_thresh — Return CF=1 if 24-bit PL_XP < thresh(PL_LEVEL).
_om_cmp_xp_thresh:
    CALL _om_calc_xp_thresh
    LD   A, (player_data + PL_XP_2)
    LD   HL, _om_tmp24 + 2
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

; _om_calc_xp_thresh — 24-bit threshold for current PL_LEVEL -> _om_tmp24
_om_calc_xp_thresh:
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
    LD   HL, _om_xp_early
    ADD  HL, DE
    LD   C, (HL)
    INC  HL
    LD   B, (HL)
    POP  AF
    CALL _om_mul_bc_a           ; E:HL = base16 * expfact
    LD   B, 100
    CALL _om_div_24_b           ; E:HL = / 100
    JP   .store
.late:
    SUB  29
    ADD  A, A
    LD   E, A
    LD   D, 0
    LD   HL, _om_xp_late
    ADD  HL, DE
    LD   C, (HL)
    INC  HL
    LD   B, (HL)
    POP  AF
    CALL _om_mul_bc_a
.store:
    LD   (_om_tmp24), HL
    LD   A, E
    LD   (_om_tmp24 + 2), A
    RET

_om_clamp_hl_u8:
    LD   A, H
    OR   A
    JP   P, .pos
    XOR  A
    RET
.pos:
    OR   A
    LD   A, L
    RET  Z
    LD   A, 255
    RET

_om_calc_lvl_bth_hl:
    LD   A, (player_data + PL_CLASS)
    LD   E, A
    ADD  A, A
    ADD  A, A
    ADD  A, E
    LD   E, A
    LD   D, 0
    LD   HL, class_level_adj + 0
    ADD  HL, DE
    LD   E, (HL)
    LD   A, (player_data + PL_LEVEL)
    JP   mul_de_a

; ============================================================================
; Read-Only Tables & Strings
; ============================================================================
_om_blows_tbl:
    DB 1, 1, 1, 1, 1, 1
    DB 1, 1, 1, 1, 2, 2
    DB 1, 1, 1, 2, 2, 3
    DB 1, 1, 2, 2, 3, 3
    DB 1, 2, 2, 3, 3, 4
    DB 1, 2, 2, 3, 4, 4
    DB 2, 2, 3, 3, 4, 4

_om_xp_early:
    DW 10, 25, 45, 70, 100, 140, 200, 280, 380, 500
    DW 650, 850, 1100, 1400, 1800, 2300, 2900, 3600, 4400, 5400
    DW 6800, 8400, 10200, 12500, 17500, 25000, 35000, 50000
_om_xp_late:
    DW 750, 1000, 1500, 2000, 3000, 4000, 5000, 7500, 15000, 25000, 50000

_om_str_no_wep:       DB "No weapons to exchange.", 0
_om_str_primary:      DB "Primary: ", 0
_om_str_secondary:    DB "Secondary: ", 0
_om_str_hit_pre:      DB "You hit the ", 0
_om_str_miss_pre:     DB "You miss the ", 0
_om_str_slay_pre:     DB "You have slain the ", 0
_om_str_victory:      DB "You have won! Shift+Q to claim victory.", 0

ovl_end:
    ASSERT_OVL_FIT ovl_start, ovl_end
    SAVEBIN "ovl_modal.ovl", ovl_start, ovl_end - ovl_start
