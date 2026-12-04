; ============================================================================
; platforms/8080/cpm/ovl_mon_ext.asm — Monster Melee & Acid Armour Overlay
;
; Overlay ID: OVL_MON_EXT = 18 (DAT slot 23), loaded at OVL_WINDOW_BASE (0x5600)
; Jump table:
;   +0 : JP ovl_mon_ext_attack
;   +3 : JP ovl_mon_ext_acid_armour
;
; Pure Intel 8080 assembly (sjasmplus v1.24.0, pure 0xNN hex syntax, DEVICE NOSLOT64K).
; Cross-overlay calls only via tramp_* (no live state kept in overlay-local RAM
; across any tramp_* call). Monster spells/breaths live in OVL_MON_CAST.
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
    JP   ovl_mon_ext_attack         ; +0
    JP   ovl_mon_ext_acid_armour    ; +3

; ============================================================================
; +0: ovl_mon_ext_attack — Monster melee round using (zp_mon_idx, zp_mon_type)
; ============================================================================
ovl_mon_ext_attack:
    CALL player_search_mode_off

    ; Early exit on ATK_NONE in slot 0 (before disturbing / recall)
    LD   A, (zp_mon_type)
    LD   HL, cr_atk0_type
    CALL hl_add_a
    LD   A, (HL)
    AND  ATK_TYPE_MASK
    OR   A
    RET  Z

    ; MON-038: monster melee disturbs resting/running/searching player
    LD   HL, zp_disturb
    INC  (HL)

    ; MON-019: Protection from Evil repels evil monsters with level <= player level
    LD   A, (zp_eff_protect)
    OR   A
    JP   Z, .do_slots
    LD   A, (zp_mon_type)
    LD   E, A
    LD   D, 0
    LD   HL, cr_mflags
    ADD  HL, DE
    LD   A, (HL)
    AND  CF_EVIL
    JP   Z, .do_slots
    LD   HL, cr_level
    ADD  HL, DE
    LD   A, (player_data + PL_LEVEL)
    CP   (HL)
    JP   C, .do_slots
    LD   B, HSTR_MAT_REPELLED
    JP   _me_print_mon_hstr

.do_slots:
    XOR  A
    LD   (me_any_hit), A
    LD   (me_hit_verb), A
.slot_lp:
    CP   4
    JP   NC, .round_done
    PUSH AF                     ; save atk slot index (0..3)

    ; Fetch raw_type, dice, raw_sides for slot A and zp_mon_type
    CALL _me_load_atk_slot      ; B = adtype, C = adesc, D = dice, E = sides
    LD   A, B
    OR   A
    JP   Z, .slot_stop
    CP   ATK_BLANK
    JP   Z, .slot_next
    CP   25
    JP   NC, .slot_next
    CP   ATK_AGGRAVATE          ; VMS: aggravate bypasses hit roll & ends round
    JP   Z, .do_aggravate

    ; Compute hit check
    PUSH BC
    PUSH DE
    CALL _me_check_hit          ; CF = 1 hit, CF = 0 miss
    POP  DE
    POP  BC
    JP   NC, .slot_next

    ; Connecting blow: track any_hit and winning round-summary verb
    LD   HL, me_any_hit
    INC  (HL)
    LD   A, C
    OR   A
    JP   Z, .verb_ok
    CP   ADESC_BITES
    JP   NC, .set_verb
    LD   A, (me_hit_verb)
    OR   A
    JP   NZ, .verb_ok
.set_verb:
    LD   A, C
    LD   (me_hit_verb), A
.verb_ok:
    ; Roll base damage (D = dice, E = sides) -> HL; explicit 0dN skip
    LD   HL, 0
    LD   A, D
    OR   A
    JP   Z, .dmg_zero
    PUSH BC
    LD   B, D
    LD   C, E
    CALL roll_dice_bc           ; HL = sum
    POP  BC                     ; B = adtype
.dmg_zero:

    ; Dispatch attack type B (1..24)
    CALL _me_dispatch_attack    ; CF = 1 if player died (stop round)
    JP   NC, .slot_next
.slot_abort:
    POP  AF
    RET

.slot_next:
    POP  AF
    INC  A
    JP   .slot_lp

.do_aggravate:
    POP  AF
    CALL monster_aggravate_all
    LD   A, HSTR_MAT_SHRIEK
    JP   msg_print_huff

.slot_stop:
    POP  AF
.round_done:
    LD   A, (zp_mon_type)
    CALL recall_mark_atk_slot

    LD   A, (me_any_hit)
    OR   A
    JP   Z, .sum_miss
    LD   A, (me_hit_verb)
    CP   ADESC_BITES
    JP   C, .sum_hits
    JP   _me_print_verb_msg
.sum_hits:
    LD   B, HSTR_MAT_HITS
    JP   _me_print_mon_hstr
.sum_miss:
    LD   B, HSTR_MAT_MISS
    JP   _me_print_mon_hstr

; ============================================================================
; +3: ovl_mon_ext_acid_armour — VMS minus_ac on worn armour (pure CF return)
; Preserves: HL
; Output:    CF = 1 if a worn armour piece took it (resisted or damaged), CF = 0 else
; ============================================================================
ovl_mon_ext_acid_armour:
    PUSH HL                     ; preserve caller HL (acid dam / rolled dmg)

    ; Collect worn armour slots among EQUIP_BODY..EQUIP_FEET, EQUIP_CLOAK
    LD   HL, _me_armour_slots
    LD   B, 6
    LD   C, 0                   ; count
.arm_scan:
    LD   A, (HL)
    INC  HL
    PUSH HL
    PUSH BC
    LD   HL, inv_item_id
    CALL hl_add_a
    LD   A, (HL)
    POP  BC
    POP  HL
    CP   FI_EMPTY
    JP   Z, .arm_next
    DEC  HL
    LD   A, (HL)
    INC  HL
    PUSH HL
    LD   L, C
    LD   H, 0
    LD   DE, line_buf
    ADD  HL, DE
    LD   (HL), A
    POP  HL
    INC  C
.arm_next:
    DEC  B
    JP   NZ, .arm_scan

    LD   A, C
    OR   A
    JP   Z, .acid_none          ; nothing worn -> CF=0

    CALL rng_range
    LD   HL, line_buf
    CALL hl_add_a
    LD   C, (HL)                ; C = chosen equipped slot
    LD   B, 0

    ; VMS minus_ac: EGO_RESIST, EGO_RESIST_ACID, or EGO_MAGI takes acid unharmed
    LD   HL, inv_ego
    ADD  HL, BC
    LD   A, (HL)
    AND  EGO_ID_MASK
    CP   EGO_RESIST
    JP   Z, .arm_resist
    CP   EGO_RESIST_ACID
    JP   Z, .arm_resist
    CP   EGO_MAGI
    JP   NZ, .dmg_piece
.arm_resist:
    LD   A, C
    CALL _me_fmt_your_item
    LD   A, HSTR_MAT_RESISTS
    CALL _me_huff_append
    LD   HL, line_buf
    CALL msg_print_str
    SCF
    JP   .acid_ret

.dmg_piece:
    ; Check worn-out guard FIRST: base_ac + signed inv_to_ac[C] > 0?
    PUSH BC
    CALL _me_get_base_ac        ; A = base_ac
    POP  BC
    LD   HL, inv_to_ac
    ADD  HL, BC
    LD   E, (HL)                ; signed int8 to_ac
    LD   D, A                   ; unsigned base_ac
    LD   A, E
    RLCA
    SBC  A, A
    LD   L, E
    LD   H, A
    LD   E, D
    LD   D, 0
    ADD  HL, DE
    LD   A, H
    OR   A
    JP   M, .acid_none
    OR   L
    JP   Z, .acid_none          ; already worn out (<= 0): no dmg, CF=0

    ; Damage worn piece, print "Your <item> is damaged!", recalc, return CF=1
    PUSH BC
    LD   A, C
    CALL _me_fmt_your_item
    LD   A, HSTR_MAT_DAMAGED
    CALL _me_huff_append
    LD   HL, line_buf
    CALL msg_print_str
    POP  BC

    LD   HL, inv_to_ac
    ADD  HL, BC
    DEC  (HL)
    CALL tramp_modal_recalc_equipment
    SCF
    JP   .acid_ret

.acid_none:
    OR   A
.acid_ret:
    POP  HL                     ; pops do not affect flags (CF preserved)
    RET

; ============================================================================
; Private Helpers — Attack Decoding, Hit/Dmg Math, Special Effects
; ============================================================================

; _me_load_atk_slot — Read slot A (0..3) of zp_mon_type.
; Output: B = adtype (0..24/99), C = adesc (0..19), D = dice, E = sides (0..15)
_me_load_atk_slot:
    LD   E, A
    ADD  A, E
    ADD  A, E
    ADD  A, E
    ADD  A, E
    ADD  A, E                   ; * 6
    LD   HL, _me_atk_tbls
    CALL hl_add_a
    CALL ld_de_ind_hl
    INC  HL
    INC  HL
    PUSH HL                     ; ptr to dice_tbl ptr
    EX   DE, HL                 ; HL = type_tbl
    CALL _me_idx_mon
    LD   B, A                   ; B = raw_type
    POP  HL
    CALL ld_de_ind_hl
    INC  HL
    INC  HL
    PUSH HL                     ; ptr to sides_tbl ptr
    EX   DE, HL                 ; HL = dice_tbl
    CALL _me_idx_mon
    LD   D, A                   ; D = dice
    POP  HL
    CALL ld_hl_ind_hl
    CALL _me_idx_mon
    LD   E, A                   ; E = raw_sides

    ; Unpack adtype = B & 0x7F, adesc = ((B>>7)&1) | ((E>>3)&0x1E), sides = E & 0x0F
    LD   A, E
    RRCA
    RRCA
    RRCA
    AND  0x1E
    LD   C, A
    LD   A, B
    OR   A
    LD   A, C
    JP   P, .adesc_ok
    OR   0x01
.adesc_ok:
    LD   C, A                   ; C = adesc (0..19)
    LD   A, B
    AND  ATK_TYPE_MASK
    LD   B, A                   ; B = adtype
    LD   A, E
    AND  ATK_SIDES_MASK
    LD   E, A                   ; E = sides
    RET

_me_idx_mon:
    PUSH BC
    PUSH DE
    LD   A, (zp_mon_type)
    CALL hl_add_a
    LD   A, (HL)
    POP  DE
    POP  BC
    RET

; _me_eff_ac — Return unsigned effective player AC (PL_AC + bless 2, sat 255).
_me_eff_ac:
    LD   A, (player_data + PL_AC)
    LD   C, A
    LD   A, (zp_eff_bless)
    OR   A
    LD   A, C
    RET  Z
    ADD  A, 2
    RET  NC
    LD   A, 255
    RET

; _me_check_hit — VMS monster hit check: 16-bit max(0, atk_bth[B] + 3*cr_level).
; Input:  B = adtype
; Output: CF = 1 hit, CF = 0 miss
_me_check_hit:
    LD   A, B
    CP   ATK_STEAL_GOLD
    JP   Z, .steal_def
    CP   ATK_STEAL_ITEM
    JP   Z, .steal_def
    CALL _me_eff_ac
    JP   .def_ok
.steal_def:
    LD   A, (player_data + PL_LEVEL)
.def_ok:
    PUSH AF                     ; save defense byte across BTH math
    LD   HL, _me_atk_bth
    LD   A, B
    CALL hl_add_a
    LD   A, (HL)
    LD   L, A
    RLCA
    SBC  A, A
    LD   H, A                   ; HL = signed int16 bth

    LD   A, (zp_mon_type)
    LD   E, A
    LD   D, 0
    PUSH HL
    LD   HL, cr_level
    ADD  HL, DE
    LD   L, (HL)
    LD   H, 0
    LD   B, H
    LD   C, L
    ADD  HL, HL
    ADD  HL, BC                 ; 3 * cr_level
    POP  DE
    ADD  HL, DE
    LD   A, H
    OR   A
    JP   P, .pos
    LD   HL, 0
.pos:
    POP  DE                     ; D = defense byte
    LD   A, 20
    CALL rng_range
    OR   A
    JP   Z, .miss               ; natural 1 always misses
    CP   19
    JP   Z, .hit                ; natural 20 always hits
    LD   A, H
    OR   A
    JP   NZ, .roll16
    LD   A, L
    CP   2
    JP   C, .miss               ; tohit < 2 always misses
.roll16:
    CALL _me_rng16_hl           ; HL in [0..bth-1], preserves D
    LD   A, H
    OR   A
    JP   NZ, .hit               ; >= 256 > u8 D
    LD   A, L
    CP   D                      ; r >= def <=> (r+1) > def (unsigned)
    JP   NC, .hit
.miss:
    OR   A
    RET
.hit:
    SCF
    RET

; _me_print_verb_msg — Print attack verb msg for ADESC A (0..19)
_me_print_verb_msg:
    CP   ADESC_INSULTS + 1
    JP   C, .v_range_ok
    LD   A, ADESC_BITES
.v_range_ok:
    CP   ADESC_BITES
    JP   NC, .lookup
    LD   B, HSTR_MAT_HITS
    JP   _me_print_mon_hstr
.lookup:
    SUB  ADESC_BITES
    PUSH AF
    LD   A, (zp_mon_type)
    CALL monster_get_name_ptr
    LD   DE, line_buf
    CALL _me_fmt_the_name
    POP  AF
    PUSH DE
    ADD  A, A
    LD   HL, _me_verb_ptrs
    CALL hl_add_a
    CALL ld_hl_ind_hl
    POP  DE
    LD   A, ' '
    LD   (DE), A
    INC  DE
    CALL _me_append_str
    XOR  A
    LD   (DE), A
    LD   HL, line_buf
    JP   msg_print_str

; _me_dispatch_attack — Execute attack type B (1..24) with damage HL.
; Output: CF = 1 if player died
_me_dispatch_attack:
    LD   A, B
    CP   ATK_NORMAL
    JP   Z, .do_norm
    CP   ATK_LOSE_STR
    JP   Z, .lose_str
    CP   ATK_CONFUSE
    JP   Z, .atk_confuse
    CP   ATK_FEAR
    JP   Z, .atk_fear
    CP   ATK_FIRE
    JP   Z, .atk_fire
    CP   ATK_ACID
    JP   Z, .atk_acid
    CP   ATK_COLD
    JP   Z, .atk_cold
    CP   ATK_LIGHT
    JP   Z, .atk_light
    CP   ATK_CORRODE
    JP   Z, .atk_corrode
    CP   ATK_BLIND
    JP   Z, .atk_blind
    CP   ATK_PARALYZE
    JP   Z, .atk_paralyze
    CP   ATK_STEAL_GOLD
    JP   Z, .steal_gold
    CP   ATK_STEAL_ITEM
    JP   Z, .steal_item
    CP   ATK_POISON
    JP   Z, .atk_poison
    CP   ATK_LOSE_DEX
    JP   Z, .lose_dex
    CP   ATK_LOSE_CON
    JP   Z, .lose_con
    CP   ATK_LOSE_INT
    JP   Z, .lose_int
    CP   ATK_LOSE_WIS
    JP   Z, .lose_wis
    CP   ATK_LOSE_EXP
    JP   Z, .lose_exp
    CP   ATK_AGGRAVATE
    JP   Z, .aggravate
    CP   ATK_DISENCHANT
    JP   Z, .disenchant
    CP   ATK_EAT_FOOD
    JP   Z, .eat_food
    CP   ATK_EAT_LIGHT
    JP   Z, .eat_light
    CP   ATK_EAT_CHARGES
    JP   Z, .eat_charges
    OR   A
    RET

.do_norm:
    CALL _me_reduce_by_ac
    JP   _me_apply_damage

.atk_confuse:
    CALL _me_apply_damage
    RET  C
    LD   A, 2
    CALL rng_range
    OR   A
    RET  NZ                     ; 50% chance (CF=0 from OR A)
    LD   A, (zp_eff_confuse)
    OR   A
    JP   NZ, .conf_stack
    CALL _me_rng_cr_lvl
    ADD  A, 4
    LD   (zp_eff_confuse), A
    LD   B, HSTR_MAT_CONFUSE
    CALL _me_print_mon_hstr
    OR   A
    RET
.conf_stack:
    LD   A, 3
    LD   HL, zp_eff_confuse
    CALL _me_add_sat_u8
    OR   A
    RET

.atk_fear:
    CALL _me_apply_damage
    RET  C
    LD   A, (zp_eff_hero)
    OR   A
    RET  NZ
    LD   A, (player_data + PL_WIS_CUR)
    CALL player_wis_save_adj
    CALL player_saving_throw    ; CF=0 saved, CF=1 fail
    JP   C, .fear_fail
    OR   A
    RET
.fear_fail:
    LD   A, (eff_fear_timer)
    OR   A
    JP   NZ, .fear_stack
    CALL _me_rng_cr_lvl
    ADD  A, 4
    LD   (eff_fear_timer), A
    LD   B, HSTR_MAT_FEAR
    CALL _me_print_mon_hstr
    OR   A
    RET
.fear_stack:
    LD   A, 3
    LD   HL, eff_fear_timer
    CALL _me_add_sat_u8
    OR   A
    RET

.atk_fire:
    PUSH HL
    LD   B, HSTR_MAT_FIRE
    CALL _me_print_mon_hstr
    POP  HL
    LD   B, MS_BREATH_FIRE
    JP   .elem_dmg
.atk_cold:
    PUSH HL
    LD   B, HSTR_MAT_COLD
    CALL _me_print_mon_hstr
    POP  HL
    LD   B, MS_BREATH_FROST
    JP   .elem_dmg
.atk_light:
    PUSH HL
    LD   B, HSTR_MAT_LIGHT
    CALL _me_print_mon_hstr
    POP  HL
    LD   B, MS_BREATH_LIGHTNING
.elem_dmg:
    LD   A, 1
    CALL element_resist_divisor
    LD   B, A
    CALL _me_div_hl_b
    JP   _me_apply_damage

.atk_acid:
    PUSH HL
    LD   B, HSTR_MAT_ACID
    CALL _me_print_mon_hstr
    POP  HL
    CALL ovl_mon_ext_acid_armour
    LD   B, 1
    JP   NC, .acid_res
    INC  B
.acid_res:
    LD   A, (player_pflags)
    AND  PFLAG_RESIST_ACID
    JP   Z, .acid_div
    INC  B
    INC  B
.acid_div:
    CALL _me_div_hl_b
    JP   _me_apply_damage

.atk_corrode:
    PUSH HL
    LD   A, HSTR_DF_POISON_GAS
    CALL msg_print_huff
    POP  HL
    CALL ovl_mon_ext_acid_armour
    JP   C, .corr_dmg
    LD   A, 8
    CALL rng_range
    INC  A
    CALL hl_add_a
.corr_dmg:
    JP   _me_apply_damage

.atk_blind:
    CALL _me_reduce_by_ac
    CALL _me_apply_damage
    RET  C
    LD   A, (zp_eff_blind)
    OR   A
    JP   NZ, .bl_stack
    CALL _me_rng_cr_lvl
    ADD  A, 11
    LD   (zp_eff_blind), A
    LD   B, HSTR_MM_BLIND
    CALL _me_print_mon_hstr
    LD   HL, zp_dirty_count
    INC  (HL)
    LD   A, 1
    LD   (hal_layout_visibility_force_redraw), A
    OR   A
    RET
.bl_stack:
    LD   A, 5
    LD   HL, zp_eff_blind
    CALL _me_add_sat_u8
    OR   A
    RET

.atk_paralyze:
    CALL _me_apply_damage
    RET  C
    LD   A, (zp_eff_paralyze)
    OR   A
    RET  NZ                     ; non-stacking (CF=0 from OR A)
    LD   A, (player_data + PL_CON_CUR)
    CALL player_con_hp_adj
    CALL player_saving_throw    ; CF=0 saved, CF=1 fail
    JP   C, .para_fail
    OR   A
    RET
.para_fail:
    LD   A, (player_pflags)
    AND  PFLAG_FREE_ACT
    JP   Z, .para_hit
    LD   A, HSTR_CHEST_UNAFFECTED
    CALL msg_print_huff
    OR   A
    RET
.para_hit:
    CALL _me_rng_cr_lvl
    ADD  A, 4
    LD   (zp_eff_paralyze), A
    LD   B, HSTR_MAT_PARALYZE
    CALL _me_print_mon_hstr
    OR   A
    RET

.atk_poison:
    CALL _me_apply_damage
    RET  C
    LD   A, (zp_eff_poison)
    PUSH AF                     ; save previous poisoned state
    CALL _me_rng_cr_lvl
    ADD  A, 6
    LD   HL, zp_eff_poison
    CALL _me_add_sat_u8
    POP  AF
    OR   A
    RET  NZ                     ; already poisoned -> silent extension
    LD   B, HSTR_MAT_POISON
    CALL _me_print_mon_hstr
    OR   A
    RET

.lose_str:
    LD   C, 0                   ; stat 0 = STR
    JP   .lose_stat
.lose_int:
    LD   C, 1                   ; stat 1 = INT
    JP   .lose_stat
.lose_wis:
    LD   C, 2                   ; stat 2 = WIS
    JP   .lose_stat
.lose_dex:
    LD   C, 3                   ; stat 3 = DEX
    JP   .lose_stat
.lose_con:
    LD   C, 4                   ; stat 4 = CON
.lose_stat:
    PUSH BC
    CALL _me_reduce_by_ac
    CALL _me_apply_damage
    POP  BC
    RET  C
    ; Check sustain mask FIRST (C = 0:STR, 1:INT, 2:WIS, 3:DEX, 4:CON)
    LD   A, C
    INC  A
    LD   B, A
    LD   A, 0x80
.s_lp:
    RLCA
    DEC  B
    JP   NZ, .s_lp
    LD   HL, player_sust_mask
    AND  (HL)
    JP   Z, .unsust
    LD   A, HSTR_CHEST_UNAFFECTED
    CALL msg_print_huff
    OR   A
    RET
.unsust:
    ; VMS ATK_LOSE_STR has a 50% drain chance when unsustained
    LD   A, C
    OR   A
    JP   NZ, .do_drain_stat
    LD   A, 2
    CALL rng_range
    OR   A
    JP   Z, .do_drain_stat
    RET                         ; CF=0 (OR A already cleared CF)
.do_drain_stat:
    PUSH BC
    LD   A, C
    CALL player_drain_stat_a
    POP  BC
.stat_msg:
    LD   A, C
    ADD  A, A
    LD   HL, _me_drain_msgs
    CALL hl_add_a
    CALL ld_hl_ind_hl
    CALL msg_print_str
    OR   A
    RET

.lose_exp:
    ; VMS formula: 2 * (PL_XP / 100) + rolled_dmg (0 HP damage)
    PUSH HL                     ; save rolled dmg
    LD   HL, (player_data + PL_XP_0)
    LD   A, (player_data + PL_XP_2)
    LD   E, A
    LD   B, 100
    CALL _me_div_24_b           ; E:HL = PL_XP / 100
    ADD  HL, HL
    LD   A, E
    RLA
    LD   E, A                   ; E:HL = 2 * (PL_XP / 100)
    POP  BC                     ; BC = rolled dmg
    ADD  HL, BC
    JP   NC, .le_no_c
    INC  E
.le_no_c:
    LD   A, (player_data + PL_XP_0)
    SUB  L
    LD   (player_data + PL_XP_0), A
    LD   A, (player_data + PL_XP_1)
    SBC  A, H
    LD   (player_data + PL_XP_1), A
    LD   A, (player_data + PL_XP_2)
    SBC  A, E
    JP   NC, .xp_d_ok
    XOR  A
    LD   (player_data + PL_XP_0), A
    LD   (player_data + PL_XP_1), A
    LD   (player_data + PL_XP_FRAC_LO), A
    LD   (player_data + PL_XP_FRAC_HI), A
.xp_d_ok:
    LD   (player_data + PL_XP_2), A
    LD   HL, _me_str_drain_exp
    CALL msg_print_str
    LD   HL, 0
    CALL tramp_modal_award_xp
    OR   A
    RET

.aggravate:
    CALL monster_aggravate_all
    OR   A
    RET

.steal_gold:
    CALL _me_thief_dodged
    JP   NC, .st_g_hit
    LD   HL, _me_str_protect_gold
    CALL msg_print_str
    JP   .st_blink
.st_g_hit:
    LD   HL, (player_data + PL_GOLD_0)
    LD   A, (player_data + PL_GOLD_2)
    LD   E, A
    OR   H
    OR   L
    JP   NZ, .steal_gold_nz
    LD   A, 25
    CALL rng_range
    CALL status_mark_dirty
    JP   .st_g_msg
.steal_gold_nz:
    ; amt = min(gold, gold / 10 + randint(25))
    LD   B, 10
    CALL _me_div_24_b           ; E:HL = gold / 10
    LD   A, 25
    CALL rng_range
    INC  A
    LD   C, A
    LD   B, 0
    ADD  HL, BC
    JP   NC, .g_c_ok
    INC  E
.g_c_ok:
    CALL player_cmp_gold_24
    JP   C, .g_sub_go           ; CF=1 => PL_GOLD >= E:HL
    LD   HL, (player_data + PL_GOLD_0)
    LD   A, (player_data + PL_GOLD_2)
    LD   E, A
.g_sub_go:
    CALL player_sub_gold_24
    CALL status_mark_dirty
    CALL status_draw
.st_g_msg:
    LD   HL, _me_str_purse_light
    CALL msg_print_str
.st_blink:
    LD   A, 2
    CALL rng_range
    DEC  A                      ; 50%: randint(2) == 1 -> rng_range == 1
    JP   Z, .do_thief_blink
    OR   A
    RET
.do_thief_blink:
    LD   HL, _me_str_puff_smoke
    CALL msg_print_str
    LD   D, MONS_MAX_SIGHT
    CALL _me_blink_dist_d
    OR   A
    RET

.steal_item:
    CALL _me_thief_dodged
    JP   NC, .st_i_hit
    LD   HL, _me_str_grab_pack
    CALL msg_print_str
    JP   .st_blink
.st_i_hit:
    ; Collect non-empty pack slots 0..MAX_INV_SLOTS-1 into line_buf
    LD   HL, inv_item_id
    LD   B, MAX_INV_SLOTS
    LD   C, 0                   ; slot index
    LD   D, 0                   ; count
.si_lp:
    LD   A, (HL)
    INC  HL
    CP   FI_EMPTY
    JP   Z, .si_nx
    PUSH HL
    LD   E, D
    LD   D, 0
    LD   HL, line_buf
    ADD  HL, DE
    LD   (HL), C
    LD   D, E
    INC  D
    POP  HL
.si_nx:
    INC  C
    DEC  B
    JP   NZ, .si_lp
    LD   A, D
    OR   A
    JP   Z, .st_blink           ; empty pack omits steal + message

    CALL rng_range
    LD   HL, line_buf
    CALL hl_add_a
    LD   C, (HL)                ; C = stolen pack slot
    CALL _me_is_bundle_slot_c   ; CF = 1 for ICAT_SPIKE or Arrow..Iron Shot
    LD   A, C
    JP   NC, .si_one
    CALL inv_remove_item
    JP   .si_msg
.si_one:
    CALL inv_consume_one
.si_msg:
    LD   HL, _me_str_pack_light
    CALL msg_print_str
    JP   .st_blink

.disenchant:
    LD   A, 7
    CALL rng_range              ; 0..6
    CP   6
    JP   C, .dis_slot
    LD   A, EQUIP_CLOAK - EQUIP_WEAPON
.dis_slot:
    ADD  A, EQUIP_WEAPON
    LD   C, A
    LD   B, 0
    LD   HL, inv_item_id
    ADD  HL, BC
    LD   A, (HL)
    CP   FI_EMPTY
    JP   Z, .dis_done
    XOR  A
    LD   (_me_dis_chg), A
    LD   HL, inv_to_hit
    CALL .dis_dec_field
    LD   HL, inv_to_dam
    CALL .dis_dec_field
    LD   HL, inv_to_ac
    CALL .dis_dec_field
    LD   A, (_me_dis_chg)
    OR   A
    JP   Z, .dis_done
    LD   A, HSTR_PIQ_AIR_CRACKLE
    CALL msg_print_huff
    CALL tramp_modal_recalc_equipment
.dis_done:
    OR   A
    RET

.dis_dec_field:
    ADD  HL, BC
    LD   A, (HL)
    OR   A
    RET  Z
    RET  M
    LD   D, A
    LD   A, 2
    PUSH HL
    CALL rng_range
    POP  HL
    INC  A                      ; 1..2
    LD   E, A
    LD   A, D
    SUB  E
    JP   NC, .ddf_st
    XOR  A
.ddf_st:
    LD   (HL), A
    LD   A, 1
    LD   (_me_dis_chg), A
    RET

.eat_food:
    LD   D, 1
    CALL _me_pick_pack_slot     ; CF=1, C=random ICAT_FOOD slot
    JP   NC, .ef_done
    LD   A, C
    CALL inv_consume_one
.ef_done:
    OR   A
    RET

.eat_light:
    LD   A, (inv_item_id + EQUIP_LIGHT)
    CP   FI_EMPTY
    JP   Z, .el_done
    LD   A, (inv_p1 + EQUIP_LIGHT)
    OR   A
    JP   Z, .el_done
    LD   B, A
    LD   A, 9
    CALL rng_range
    ADD  A, 8                   ; 8..16 charges
    LD   C, A
    LD   A, B
    SUB  C
    JP   C, .el_flr
    JP   NZ, .el_st
.el_flr:
    LD   A, 1
.el_st:
    LD   (inv_p1 + EQUIP_LIGHT), A
    LD   A, HSTR_TTL_DIM
    CALL msg_print_huff
.el_done:
    OR   A
    RET

.eat_charges:
    LD   D, 2
    CALL _me_pick_pack_slot     ; CF=1, C=random charged wand/staff slot
    JP   NC, .ec_done
    LD   B, 0
    LD   HL, inv_p1
    ADD  HL, BC
    LD   E, (HL)                ; E = drained charges
    LD   (HL), 0
    LD   D, 0
    LD   A, (zp_mon_type)
    LD   HL, cr_level
    CALL _me_idx_mon            ; A = cr_level
    CALL mul_de_a               ; HL = cr_level * charges
    PUSH HL
    LD   A, (zp_mon_idx)
    CALL monster_get_ptr
    POP  DE
    JP   C, .ec_msg
    LD   BC, MX_HP_LO
    ADD  HL, BC
    LD   C, (HL)
    INC  HL
    LD   B, (HL)
    EX   DE, HL
    ADD  HL, BC
    LD   A, H
    OR   A
    JP   P, .ec_hp_ok
    LD   HL, 0x7FFF
.ec_hp_ok:
    EX   DE, HL                 ; DE = new HP, HL = &MX_HP_HI
    LD   (HL), D
    DEC  HL
    LD   (HL), E
.ec_msg:
    LD   A, HSTR_PIQ_VIBRATION
    CALL msg_print_huff
.ec_done:
    OR   A
    RET

; _me_pick_pack_slot — Uniform random pack slot (D=1: ICAT_FOOD; D=2: charged wand/staff).
; Output: CF=1, C=slot on match; CF=0 if none.
_me_pick_pack_slot:
    LD   E, 0                   ; count
    LD   C, 0                   ; slot
.pps_lp:
    LD   B, 0
    LD   HL, inv_item_id
    ADD  HL, BC
    LD   A, (HL)
    CP   FI_EMPTY
    JP   Z, .pps_nx
    PUSH DE
    PUSH BC
    CALL _me_set_page_slot_c
    CALL item_get_category_a
    POP  BC
    POP  DE
    PUSH AF
    LD   A, D
    AND  0x02
    JP   NZ, .pps_m2
    POP  AF
    CP   ICAT_FOOD
    JP   NZ, .pps_nx
    JP   .pps_add
.pps_m2:
    POP  AF
    CP   ICAT_WAND
    JP   Z, .pps_chg
    CP   ICAT_STAFF
    JP   NZ, .pps_nx
.pps_chg:
    LD   B, 0
    LD   HL, inv_p1
    ADD  HL, BC
    LD   A, (HL)
    OR   A
    JP   Z, .pps_nx
.pps_add:
    LD   HL, line_buf
    LD   A, E
    CALL hl_add_a
    LD   (HL), C
    INC  E
.pps_nx:
    INC  C
    LD   A, C
    CP   MAX_INV_SLOTS
    JP   C, .pps_lp
    LD   A, E
    OR   A
    RET  Z                      ; CF=0
    CALL rng_range
    LD   HL, line_buf
    CALL hl_add_a
    LD   C, (HL)
    SCF
    RET

; ============================================================================
; Common Shared Utilities
; ============================================================================

_me_rng16_hl:
    ; Return uniform HL in [0 .. input_HL - 1] (input >= 1). Preserves D.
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
    LD   C, L                   ; BC = mask
.samp:
    CALL rng_next_u16           ; preserves BC, DE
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

_me_move_caster_to_bc:
    PUSH BC
    ; Clear FLAG_OCCUPIED at old tile
    LD   A, (zp_mon_y)
    LD   B, A
    LD   A, (zp_mon_x)
    LD   C, A
    CALL map_get_tile
    JP   C, .set_new
    AND  ~FLAG_OCCUPIED
    CALL map_set_tile
.set_new:
    POP  BC                     ; B=ny, C=nx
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
    AND  MF_VISIBLE             ; disturb if caster was visible before blink/tele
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
    LD   (HL), C                ; MX_X
    INC  HL
    LD   (HL), B                ; MX_Y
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

; _me_blink_dist_d — Blink monster within +-D (widening +5 per 10 failed tries)
_me_blink_dist_d:
    LD   E, 0                   ; ctr = 0
.lp:
    PUSH DE
    LD   A, D
    ADD  A, A
    INC  A                      ; 2*dis + 1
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
    JP   _me_move_caster_to_bc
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
    RET  Z                      ; never blink onto player square
.fb_go:
    JP   _me_move_caster_to_bc

_me_thief_dodged:
    LD   A, (zp_eff_paralyze)
    OR   A
    JP   NZ, .fail
    LD   A, 124
    CALL rng_range              ; 0..123
    INC  A                      ; randint(124) in 1..124
    LD   HL, player_data + PL_DEX_CUR
    CP   (HL)                   ; CF=1 iff randint(124) < PL_DEX_CUR
    RET
.fail:
    OR   A
    RET

_me_reduce_by_ac:
    CALL _me_eff_ac
    OR   A
    RET  Z
    CP   200
    JP   C, .ok
    LD   HL, 0
    RET
.ok:
    PUSH HL                     ; save dam
    LD   B, H
    LD   C, L
    CALL _me_mul_bc_a           ; E:HL = dam * eff_ac
    LD   B, 200
    CALL _me_div_24_b           ; E:HL = red
    EX   DE, HL                 ; DE = red
    POP  HL
    CALL sub_hl_de
    RET  NC
    LD   HL, 0
    RET

; _me_apply_damage — Apply HL HP damage to player, record fatal monster cause & recall death.
; Output: CF = 1 if player died
_me_apply_damage:
    LD   A, (eff_invuln_timer)
    OR   A
    RET  NZ                     ; CF=0 (cleared by OR A)
    LD   A, H
    OR   L
    RET  Z                      ; 0 dmg -> CF=0
    LD   A, (zp_mon_type)
    INC  A                      ; 1..40 (< DEATH_CUSTOM_FIRST)
    CALL turn_apply_one_damage
    RET  NC

    ; Fatal blow: record monster name into death_cause_buf & increment recall deaths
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

_me_print_mon_hstr:
    PUSH BC
    LD   A, (zp_mon_type)
    CALL monster_get_name_ptr
    LD   DE, line_buf
    CALL _me_fmt_the_name
    POP  AF                     ; B -> A
    CALL _me_huff_append
    LD   HL, line_buf
    JP   msg_print_str

_me_huff_append:
    CALL huff_decode_string     ; preserves DE, B = length
    LD   A, B
    ADD  A, E
    LD   E, A
    RET  NC
    INC  D
    RET

_me_fmt_the_name:
    PUSH HL
    LD   HL, _me_str_the
    CALL _me_append_str
    POP  HL
_me_append_str:
    LD   A, (HL)
    OR   A
    RET  Z
    LD   (DE), A
    INC  HL
    INC  DE
    JP   _me_append_str

_me_rng_cr_lvl:
    LD   A, (zp_mon_type)
    LD   HL, cr_level
    CALL hl_add_a
    LD   A, (HL)
    OR   A
    RET  Z
    JP   rng_range

_me_add_sat_u8:
    ADD  A, (HL)
    JP   NC, .ok
    LD   A, 0xFF
.ok:
    LD   (HL), A
    RET

_me_div_hl_b:
    ; HL = HL / B (B >= 1)
    LD   A, B
    CP   2
    RET  C
    LD   E, 0
    JP   _me_div_24_b

_me_mul_bc_a:
    ; E:HL = BC * A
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

_me_div_24_b:
    ; E:HL = E:HL / B, A = remainder (preserves BC)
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

_me_set_page_slot_c:
    LD   B, 0
    LD   HL, inv_ego
    ADD  HL, BC
    LD   A, (HL)
    AND  ITEM_PAGE_BIT
    LD   (item_cur_page), A
    LD   HL, inv_item_id
    ADD  HL, BC
    LD   A, (HL)
    RET

_me_is_bundle_slot_c:
    PUSH BC
    CALL _me_set_page_slot_c
    CALL item_get_category_a
    POP  BC
    CP   ICAT_SPIKE
    JP   Z, .yes
    LD   A, (item_cur_page)
    AND  ITEM_PAGE_BIT
    JP   NZ, .no
    LD   B, 0
    LD   HL, inv_item_id
    ADD  HL, BC
    LD   A, (HL)
    CP   ITEM_SLOT_ARROW
    JP   C, .no
    CP   ITEM_SLOT_IRON_SHOT + 1
    JP   C, .yes
.no:
    OR   A
    RET
.yes:
    SCF
    RET

_me_get_base_ac:
    CALL _me_set_page_slot_c
    JP   item_get_base_ac_a

_me_fmt_your_item:
    PUSH AF
    LD   DE, line_buf
    LD   A, HSTR_MAT_YOUR
    CALL huff_decode_string
.find_tilde:
    LD   A, (DE)
    OR   A
    JP   Z, .at_pos
    CP   '~'
    JP   Z, .at_pos
    INC  DE
    JP   .find_tilde
.at_pos:
    POP  AF
    JP   item_format_inv_slot

; ============================================================================
; Local Data & Tables
; ============================================================================
_me_armour_slots:
    DB   EQUIP_BODY, EQUIP_SHIELD, EQUIP_HEAD, EQUIP_HANDS, EQUIP_FEET, EQUIP_CLOAK

_me_atk_tbls:
    DW   cr_atk0_type, cr_atk0_dice, cr_atk0_sides
    DW   cr_atk1_type, cr_atk1_dice, cr_atk1_sides
    DW   cr_atk2_type, cr_atk2_dice, cr_atk2_sides
    DW   cr_atk3_type, cr_atk3_dice, cr_atk3_sides

_me_atk_bth:
    DB   0
    DB   60, 0xFD, 10, 10, 10, 0, 10, 10, 0, 2
    DB   2, 5, 2, 5, 0, 0, 2, 0, 5, 0
    DB   20, 5, 5, 15

_me_verb_ptrs:
    DW   _me_v2, _me_v3, _me_v4, _me_v5, _me_v6, _me_v7, _me_v8, _me_v9
    DW   _me_v10, _me_v11, _me_v12, _me_v13, _me_v14, _me_v15, _me_v16, _me_v17, _me_v18, _me_v19

_me_v2:  DB "bites you.", 0
_me_v3:  DB "claws you.", 0
_me_v4:  DB "stings you.", 0
_me_v5:  DB "touches you.", 0
_me_v6:  DB "kicks you.", 0
_me_v7:  DB "gazes at you.", 0
_me_v8:  DB "breathes on you.", 0
_me_v9:  DB "spits on you.", 0
_me_v10: DB "makes a horrible wail.", 0
_me_v11: DB "embraces you.", 0
_me_v12: DB "crawls on you.", 0
_me_v13: DB "releases a cloud of spores.", 0
_me_v14: DB "begs you for money.", 0
_me_v15: DB "slimes you.", 0
_me_v16: DB "crushes you.", 0
_me_v17: DB "tramples you.", 0
_me_v18: DB "drools on you.", 0
_me_v19: DB "insults you.", 0

_me_drain_msgs:
    DW   _me_str_drain_str, _me_str_drain_int, _me_str_drain_wis, _me_str_drain_dex, _me_str_drain_con

_me_str_the:          DB "The ", 0
_me_str_drain_str:    DB "You feel weaker.", 0
_me_str_drain_dex:    DB "You feel more clumsy.", 0
_me_str_drain_con:    DB "Your health is damaged!", 0
_me_str_drain_int:    DB "You feel your memories fading...", 0
_me_str_drain_wis:    DB "Your wisdom is drained.", 0
_me_str_drain_exp:    DB "You feel your life draining away!", 0
_me_str_protect_gold: DB "You quickly protect your money pouch!", 0
_me_str_purse_light:  DB "Your purse feels lighter.", 0
_me_str_grab_pack:    DB "You grab hold of your backpack!", 0
_me_str_pack_light:   DB "Your backpack feels lighter.", 0
_me_str_puff_smoke:   DB "There is a puff of smoke!", 0

_me_dis_chg:          DB 0

ovl_end:
    ASSERT_OVL_FIT ovl_start, ovl_end

    SAVEBIN "ovl_mon_ext.ovl", ovl_start, ovl_end - ovl_start
