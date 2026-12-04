; ovl_item_mgt_b.asm — Moria8 CP/M 8080 Ranged Fire, Throw & Enchantment Overlay.
; (OVL_ITEM_MGT_B = 26, DAT slot 31)
;
; Pure Intel 8080 assembly (zero Z80-only instructions).
; Fixed vector jump table at OVL_WINDOW_BASE (0x5600):
;   +0: JP ovl_item_mgt_b_fire         ('F') -> CF=1 turn, CF=0 cancel
;   +3: JP ovl_item_mgt_b_throw        ('T') -> CF=1 turn, CF=0 cancel
;   +6: JP ovl_item_mgt_b_roll_enchant ()    -> mutates fi_add_*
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
    JP   ovl_item_mgt_b_fire         ; +0
    JP   ovl_item_mgt_b_throw        ; +3
    JP   ovl_item_mgt_b_roll_enchant ; +6

; ============================================================================
; +0: ovl_item_mgt_b_fire — MON-018 Launcher Fire ('F')
; ============================================================================
ovl_item_mgt_b_fire:
    LD   A, (inv_item_id + EQUIP_WEAPON)
    CP   EMPTY_SLOT
    JP   Z, .no_wpn
    LD   B, A
    LD   A, (inv_ego + EQUIP_WEAPON)
    AND  ITEM_PAGE_BIT
    JP   NZ, .no_wpn
    LD   A, B
    CALL _imb_launcher_msl          ; -> CF=1, A=msl(1..3), B=idx(0..5)
    JP   C, .have_launcher
.no_wpn:
    LD   A, HSTR_RF_NO_WEAPON
    CALL msg_print_huff
    OR   A
    RET

.have_launcher:
    LD   E, B                       ; E = launcher idx 0..5
    OR   0x80                       ; match ammo bit (0x81..0x83)
    LD   C, A                       ; C = required missile byte
    LD   D, 0                       ; D = pack slot 0..MAX_INV_SLOTS-1
.ammo_lp:
    LD   L, D
    LD   H, 0
    PUSH DE
    LD   DE, inv_item_id
    ADD  HL, DE
    LD   A, (HL)
    POP  DE
    CP   EMPTY_SLOT
    JP   Z, .ammo_next
    LD   L, D
    LD   H, 0
    PUSH DE
    LD   DE, inv_ego
    ADD  HL, DE
    LD   B, (HL)                    ; B = inv_ego[D]
    POP  DE
    LD   L, A                       ; L = item_id
    LD   A, B
    AND  ITEM_PAGE_BIT
    LD   (item_cur_page), A
    LD   A, L                       ; A = item_id
    CALL icat_select_id
    JP   C, .ammo_next
    CALL icat_get_level_missile     ; B = missile_type
    LD   A, B
    CP   C
    JP   Z, .have_ammo
.ammo_next:
    INC  D
    LD   A, D
    CP   MAX_INV_SLOTS
    JP   C, .ammo_lp
    LD   A, HSTR_RF_NO_AMMO
    CALL msg_print_huff
    OR   A
    RET

.have_ammo:
    PUSH DE                         ; [D=ammo_slot, E=launcher_idx]
    CALL tramp_modal_direction_prompt
    JP   C, .have_dir
    POP  DE
    RET
.have_dir:
    POP  DE                         ; D=ammo_slot, E=launcher_idx
    ; Save ammo metadata into fi_add_* for ray / landing, then consume 1 ammo
    PUSH DE
    LD   A, D
    CALL _imb_inv_to_fi_add
    LD   A, 1
    LD   (fi_add_qty), A
    POP  DE
    PUSH DE
    LD   A, D
    CALL inv_consume_one
    POP  DE

    ; Compute range into B, trace ray (max 20/25/30/35)
    LD   L, E
    LD   H, 0
    LD   BC, _imb_l_range
    ADD  HL, BC
    LD   B, (HL)                    ; B = range
    LD   C, E                       ; C = launcher idx
    CALL _imb_trace_missile         ; CF=1 hit mon (A=mon_slot, D=dist), CF=0 stopped
    JP   C, .hit_mon

    ; Missed / stopped by wall -> 9/10 drops at (proj_x, proj_y)
    CALL _imb_drop_missile_9_10
    LD   A, HSTR_RF_FLIES
    CALL _imb_print_fired_act
    SCF
    RET

.hit_mon:
    ; A = mon_slot, D = dist, C = launcher idx
    PUSH BC
    PUSH DE
    LD   (cmb_slot), A
    CALL monster_get_ptr
    LD   DE, MX_TYPE
    ADD  HL, DE
    LD   A, (HL)
    LD   (cmb_type), A
    POP  DE                         ; D = dist
    POP  BC                         ; C = launcher idx

    ; Bow To-Hit: BOW base + race + level*bow_lev + dex_adj + wpn_hit + ammo_hit - dist
    PUSH BC
    PUSH DE
    CALL _imb_calc_bow_tohit        ; HL = 16-bit tohit (w/ dist in D)
    PUSH HL
    LD   A, (cmb_type)
    LD   L, A
    LD   H, 0
    LD   BC, cr_ac
    ADD  HL, BC
    LD   B, (HL)                    ; B = cr_ac
    POP  HL                         ; HL = 16-bit tohit
    CALL _imb_roll_d20_and_hit      ; CF=1 hit
    POP  DE
    POP  BC                         ; C = launcher idx
    JP   C, .shot_hit

    ; Miss monster -> drop 9/10 at last open tile (proj_x, proj_y)
    CALL _imb_drop_missile_9_10
    LD   A, HSTR_RF_MISSES
    CALL _imb_print_fired_vs_mon
    SCF
    RET

.shot_hit:
    ; Compute damage = max(0, dice + ammo_todam + launcher_todam) * mult
    PUSH BC
    LD   A, (fi_add_ego)
    AND  ITEM_PAGE_BIT
    LD   (item_cur_page), A
    LD   A, (fi_add_id)
    CALL icat_select_id
    CALL icat_get_dmg               ; D=dice, E=sides
    LD   B, D
    LD   C, E
    CALL roll_dice_bc               ; L = sum, A = clamped
    LD   L, A
    LD   H, 0
    LD   A, (fi_add_to_dam)
    CALL _imb_add_signed_hl
    LD   A, (inv_to_dam + EQUIP_WEAPON)
    CALL _imb_add_signed_hl
    LD   A, H
    OR   A
    JP   P, .pos_base
    LD   HL, 0
.pos_base:
    POP  BC                         ; C = launcher idx
    LD   E, C
    LD   D, 0
    PUSH HL
    LD   HL, _imb_l_mult
    ADD  HL, DE
    LD   A, (HL)                    ; A = mult
    POP  HL
    CALL mul_hl_a                   ; HL = base * mult
    LD   A, H
    OR   A
    LD   D, L
    JP   Z, .cap_base
    LD   D, 0xFF
.cap_base:
    ; Ammo ego multiplier vs creature flags/cdefense
    CALL _imb_apply_ammo_ego        ; updates D
    ; Critical blow by ammo weight
    PUSH DE                         ; save D = dmg
    LD   A, (fi_add_ego)
    AND  ITEM_PAGE_BIT
    LD   (item_cur_page), A
    LD   A, (fi_add_id)
    CALL icat_select_id
    CALL icat_get_weight            ; HL = weight
    LD   A, H
    OR   A
    LD   A, L
    JP   Z, .w_ok
    LD   A, 0xFF
.w_ok:
    POP  DE                         ; D = dmg
    CALL _imb_crit_weight           ; D = final dmg

    ; Apply damage to monster (cmb_slot)
    CALL _imb_damage_monster        ; CF=1 killed
    JP   NC, .shot_alive
    CALL _imb_kill_cmb_mon
    SCF
    RET
.shot_alive:
    LD   A, (cmb_slot)
    CALL monster_wake
    LD   A, HSTR_RF_HITS
    CALL _imb_print_fired_vs_mon
    SCF
    RET

; ============================================================================
; +3: ovl_item_mgt_b_throw — Throw carried item ('T'), potion shatter + monster effect
; ============================================================================
ovl_item_mgt_b_throw:
    LD   A, PIW_FILTER_ALL
    LD   B, HSTR_TW_PROMPT
    LD   HL, 0
    CALL tramp_item_mgt_select_inv
    RET  NC

    LD   (piw_slot), A
    CALL _imb_inv_to_fi_add
    LD   A, 1
    LD   (fi_add_qty), A
    CALL tramp_modal_direction_prompt
    RET  NC

    ; Consume 1 item from pack
    LD   A, (piw_slot)
    CALL inv_consume_one

    ; Throw range = min(10, max(1, (STR_CUR + 20) * 10 / wt))
    LD   A, (fi_add_ego)
    AND  ITEM_PAGE_BIT
    LD   (item_cur_page), A
    LD   A, (fi_add_id)
    CALL icat_select_id
    CALL icat_get_weight            ; HL = weight
    LD   A, H
    OR   A
    LD   C, L
    JP   Z, .wt_u8
    LD   C, 0xFF
.wt_u8:
    LD   A, C
    OR   A
    JP   NZ, .div_rng
    LD   B, 10
    JP   .do_trace
.div_rng:
    LD   A, (player_data + PL_STR_CUR)
    LD   L, A
    LD   H, 0
    LD   DE, 20
    ADD  HL, DE
    LD   A, 10
    CALL mul_hl_a                   ; HL = (STR + 20) * 10
    CALL div_hl_c
    LD   A, H
    OR   A
    JP   NZ, .rng10
    LD   A, L
    OR   A
    JP   NZ, .chk10
    LD   A, 1
.chk10:
    CP   11
    JP   C, .rng_ok
.rng10:
    LD   A, 10
.rng_ok:
    LD   B, A

.do_trace:
    CALL _imb_trace_missile         ; CF=1 hit mon (A=slot, D=dist), CF=0 missed
    JP   C, .th_mon

    ; Miss / wall / range -> potion prints shatters!, else flies away + 9/10 drop
    CALL _imb_is_fi_potion
    LD   A, HSTR_TW_SHATTERS
    JP   C, .miss_dark_msg
    LD   A, HSTR_RF_FLIES
    CALL _imb_print_ammo_act
    CALL _imb_drop_missile_9_10
    SCF
    RET
.miss_dark_msg:
    CALL _imb_print_ammo_act
    SCF
    RET

.th_mon:
    PUSH DE                         ; D = dist
    LD   (cmb_slot), A
    CALL monster_get_ptr
    LD   DE, MX_TYPE
    ADD  HL, DE
    LD   A, (HL)
    LD   (cmb_type), A
    POP  DE                         ; D = dist

    ; Throw tohit = floor(combat_calc_tohit_common(BOW) * 3 / 4) - dist
    PUSH DE
    LD   A, (fi_add_to_hit)
    CALL _imb_calc_bow_tohit_base   ; HL = 16-bit combat_calc_tohit_common(BOW)
    LD   D, H
    LD   E, L
    ADD  HL, HL                     ; *2
    ADD  HL, DE                     ; *3
    CALL _imb_srl_hl                ; /2
    CALL _imb_srl_hl                ; /4 -> floor(HL * 3 / 4)
    POP  DE                         ; D = dist
    LD   E, D
    LD   D, 0
    CALL sub_hl_de
    JP   NC, .th_u16
    LD   HL, 0
.th_u16:
    PUSH HL
    LD   A, (cmb_type)
    LD   C, A
    LD   B, 0
    LD   HL, cr_ac
    ADD  HL, BC
    LD   B, (HL)
    POP  HL
    CALL _imb_roll_d20_and_hit
    JP   C, .th_hit

    ; Miss monster -> print "The <item> misses the <name>.", 9/10 drop if not potion
    LD   A, HSTR_RF_MISSES
    CALL _imb_print_ammo_vs_mon
    CALL _imb_is_fi_potion
    CALL NC, _imb_drop_missile_9_10
    SCF
    RET

.th_hit:
    ; Damage = max(0, (dice==0 ? 1 : roll(dice)) + str_dmg_adj) + item_todam (min 0)
    LD   A, (fi_add_ego)
    AND  ITEM_PAGE_BIT
    LD   (item_cur_page), A
    LD   A, (fi_add_id)
    CALL icat_select_id
    CALL icat_get_dmg               ; D=dice, E=sides
    LD   A, D
    OR   A
    JP   NZ, .roll_th_d
    LD   L, 1
    LD   H, 0
    JP   .add_str_td
.roll_th_d:
    LD   B, D
    LD   C, E
    CALL roll_dice_bc
.add_str_td:
    PUSH HL
    LD   A, (player_data + PL_STR_CUR)
    CALL player_str_damage_adj      ; A = signed str dmg adj
    POP  HL
    CALL _imb_add_signed_hl
    LD   A, H
    OR   A
    JP   P, .th_s_pos
    LD   HL, 0
.th_s_pos:
    LD   A, (fi_add_to_dam)
    CALL _imb_add_signed_hl
    LD   A, H
    OR   A
    JP   P, .th_d_pos
    LD   HL, 0
.th_d_pos:
    LD   A, H
    OR   A
    LD   D, L
    JP   Z, .th_crit
    LD   D, 0xFF
.th_crit:
    PUSH DE
    LD   A, (fi_add_id)
    CALL icat_get_weight
    LD   A, H
    OR   A
    LD   A, L
    JP   Z, .wt2
    LD   A, 0xFF
.wt2:
    POP  DE
    CALL _imb_crit_weight           ; D = dmg
    CALL _imb_damage_monster        ; CF=1 killed
    JP   C, .th_killed
    LD   A, (cmb_slot)
    CALL monster_wake
    LD   A, HSTR_RF_HITS
    CALL _imb_print_ammo_vs_mon
    SCF
    RET
.th_killed:
    CALL _imb_kill_cmb_mon
    SCF
    RET

; ============================================================================
; +6: ovl_item_mgt_b_roll_enchant — Depth-scaled enchanting + all 55 ego types + chests
; Input: fi_add_id, item_cur_page set; Mutates fi_add_* metadata
; ============================================================================
ovl_item_mgt_b_roll_enchant:
    LD   A, (item_cur_page)
    AND  ITEM_PAGE_BIT
    LD   (fi_add_ego), A
    LD   (item_cur_page), A
    LD   A, 1
    LD   (fi_add_qty), A
    XOR  A
    LD   HL, fi_add_qty_hi
    LD   B, 6                       ; qty_hi, p1, to_hit, to_dam, to_ac, flags
.zlp:
    LD   (HL), A
    INC  HL
    DEC  B
    JP   NZ, .zlp

    LD   A, (fi_add_id)
    CALL icat_select_id
    RET  C
    CALL icat_get_effects           ; icat_flags_0..3, icat_p1_lo, icat_toac
    LD   A, (icat_flags_3)
    AND  ITR3_CURSED
    JP   Z, .no_base_c
    LD   A, IF_CURSED
    LD   (fi_add_flags), A
.no_base_c:
    LD   A, (icat_p1_lo)
    LD   (fi_add_p1), A

    LD   A, (fi_add_id)
    CALL item_get_category_a        ; A = ICAT_*
    LD   B, A                       ; B = category

    ; 1. Digging tools (ICAT_DIGGING = 0): keep icat_p1_lo, roll Orcish(1)/Dwarven(2) ego
    OR   A
    JP   NZ, .not_dig
    LD   A, (abi_player_dlvl)
    CP   10
    RET  C
    LD   A, 100
    CALL rng_range
    CP   10
    JP   NC, .dig25
    LD   A, (abi_player_dlvl)
    CP   20
    LD   A, 1
    JP   C, .dig_set
    INC  A
    JP   .dig_set
.dig25:
    CP   35
    RET  NC
    LD   A, 1
.dig_set:
    JP   _imb_set_ego_a

.not_dig:
    ; 2. Lights (ICAT_LIGHT = 8)
    CP   ICAT_LIGHT
    JP   NZ, .not_light
    LD   A, (fi_add_ego)
    AND  ITEM_PAGE_BIT
    RET  NZ
    LD   A, (fi_add_id)
    CP   ITEM_SLOT_WOODEN_TORCH
    JP   NZ, .chk_lantern
    LD   A, 67
    CALL rng_range
    ADD  A, 67
    LD   (fi_add_p1), A
    RET
.chk_lantern:
    CP   ITEM_SLOT_BRASS_LANTERN
    JP   Z, .roll_lantern
    CP   ITEM_SLOT_FLASK_OF_OIL
    RET  NZ
    LD   A, LANTERN_MAX_CHARGES
    LD   (fi_add_p1), A
    RET
.roll_lantern:
    LD   A, 125
    CALL rng_range
    ADD  A, 125
    LD   (fi_add_p1), A
    RET

.not_light:

.chk_wand:
    LD   A, B
    CP   ICAT_WAND
    JP   NZ, .chk_staff
    LD   A, (fi_add_id)
    CP   ITEM_SLOT_WAND_OF_LIGHT
    JP   NZ, .wand_std
    LD   A, 6
    CALL rng_range
    ADD  A, 10
    LD   (fi_add_p1), A
    RET
.wand_std:
    LD   A, 4
    CALL rng_range
    ADD  A, 5
    LD   (fi_add_p1), A
    RET

.chk_staff:
    CP   ICAT_STAFF
    JP   NZ, .chk_chest
    LD   A, (fi_add_id)
    CP   ITEM_SLOT_STAFF_OF_LIGHT
    JP   NZ, .st_tele
    LD   A, 6
    CALL rng_range
    ADD  A, 10
    LD   (fi_add_p1), A
    RET
.st_tele:
    CP   ITEM_SLOT_STAFF_OF_TELEPORTATION
    JP   NZ, .st_std
    LD   A, 3
    CALL rng_range
    ADD  A, 3
    LD   (fi_add_p1), A
    RET
.st_std:
    LD   A, 6
    CALL rng_range
    ADD  A, 3
    LD   (fi_add_p1), A
    RET

.chk_chest:
    CP   ICAT_CHEST
    JP   NZ, .chk_magic_equip
    LD   A, (fi_add_id)
    SUB  ITEM_SLOT_SMALL_WOODEN_CHEST
    CP   7
    RET  NC
    LD   E, A
    LD   D, 0
    LD   HL, _imb_chest_lvl
    ADD  HL, DE
    LD   A, (HL)
    LD   (fi_add_to_hit), A         ; source level for locked chest loot
.chest_trap:
    LD   A, (abi_player_dlvl)
    OR   A
    JP   NZ, .ct_nz
    INC  A
.ct_nz:
    CALL rng_range
    CP   14
    JP   C, .cband
    LD   A, 13
.cband:
    LD   E, A
    LD   D, 0
    LD   HL, _imb_chest_traps
    ADD  HL, DE
    LD   A, (HL)
    OR   CHEST_P1_LOCKED
    LD   (fi_add_p1), A
    RET

.chk_magic_equip:
    ; Only Rings, Amulets, Weapons, Armor/Shield/Helm/Gloves/Boots/Cloak keep/roll magic
    LD   A, B
    CP   ICAT_WEAPON
    JP   Z, .do_equip
    CP   ICAT_RING
    JP   Z, .do_equip
    CP   ICAT_AMULET
    JP   Z, .do_equip
    CP   ICAT_CLOAK
    JP   Z, .do_equip
    CP   ICAT_ARMOR
    JP   C, .non_equip
    CP   ICAT_BOOTS + 1
    JP   C, .do_equip
.non_equip:
    XOR  A
    LD   (fi_add_p1), A
    RET

.do_equip:
    ; Roll magic_chance = min(15 + dlvl, 70)
    LD   A, (abi_player_dlvl)
    ADD  A, 15
    CP   71
    JP   C, .mc_ok
    LD   A, 70
.mc_ok:
    LD   C, A                       ; C = magic_chance (15..70)
    LD   A, 100
    CALL rng_range
    CP   C
    JP   NC, .unenchanted

    ; Enchanted! Roll 4 independent bonuses into temp_str_buf[0..3] (hit, dam, ac, p1)
    LD   HL, temp_str_buf
    LD   E, 4
.r4_lp:
    LD   A, (abi_player_dlvl)
    OR   A
    RRA
    OR   A
    RRA
    INC  A
    CALL rng_range
    INC  A
    LD   (HL), A
    INC  HL
    DEC  E
    JP   NZ, .r4_lp

    ; Curse if ITR3_CURSED (already in fi_add_flags) OR 1-in-13 roll
    LD   A, (fi_add_flags)
    AND  IF_CURSED
    JP   NZ, .apply_curse
    LD   A, 13
    CALL rng_range
    OR   A
    JP   NZ, .not_c13
.apply_curse:
    LD   HL, fi_add_flags
    LD   A, (HL)
    OR   IF_CURSED
    LD   (HL), A
    LD   HL, temp_str_buf
    LD   E, 4
.neg4_lp:
    LD   A, (HL)
    CALL neg_a
    LD   (HL), A
    INC  HL
    DEC  E
    JP   NZ, .neg4_lp

.not_c13:
    ; Reset fi_add_p1 so non-bonus items don't inherit catalog p1
    XOR  A
    LD   (fi_add_p1), A
    ; Branch by category B (temp_str_buf+0=hit, +1=dam, +2=ac, +3=p1)
    LD   A, B
    CP   ICAT_WEAPON
    JP   Z, _imb_re_weapon
    CP   ICAT_RING
    JP   Z, _imb_re_ring
    CP   ICAT_AMULET
    JP   Z, _imb_re_amulet
    JP   _imb_re_armour             ; Armor/Shield/Helm/Gloves/Boots/Cloak

.unenchanted:
    LD   A, (fi_add_flags)
    AND  IF_CURSED
    JP   NZ, .unench_c
    XOR  A
    LD   (fi_add_p1), A             ; unenchanted uncursed gets p1 = 0
    JP   .unench_ego
.unench_c:
    ; Intrinsically cursed keeps icat_p1_lo; Ring of Woe also gets -3 AC
    LD   A, (fi_add_ego)
    AND  ITEM_PAGE_BIT
    JP   Z, .unench_ego
    LD   A, (fi_add_id)
    CP   ITEM_SLOT_RING_OF_WOE
    JP   NZ, .unench_ego
    LD   A, -3 & 0xFF
    LD   (fi_add_to_ac), A
.unench_ego:
    LD   A, B
    CP   ICAT_WEAPON
    RET  NZ
    JP   _imb_roll_weapon_ego

_imb_re_weapon:
    LD   A, (temp_str_buf + 0)
    LD   (fi_add_to_hit), A
    LD   A, (temp_str_buf + 1)
    LD   (fi_add_to_dam), A
_imb_roll_weapon_ego:
    ; Ego check: launchers never get ego; cursed ammo skips ego; melee & uncursed ammo roll min(2*dlvl, 40)%
    CALL icat_get_level_missile     ; B = missile byte
    LD   A, B
    OR   A
    JP   Z, .roll_w_ego             ; 0 = melee
    OR   A
    RET  P                          ; 1..3 = launcher -> EGO_NONE
    LD   A, (fi_add_flags)
    AND  IF_CURSED
    RET  NZ                         ; cursed ammo -> EGO_NONE
.roll_w_ego:
    ; Ego weapon chance = min(2*dlvl, 40)%
    LD   A, (abi_player_dlvl)
    ADD  A, A
    CP   41
    JP   C, .we_ok
    LD   A, 40
.we_ok:
    LD   C, A
    LD   A, 100
    CALL rng_range
    CP   C
    RET  NC
    LD   A, B
    OR   A
    JP   P, .melee_ego
    ; Ammo ego: FIRE (43), SLAY_EVIL (44), DRAGON_SLAYING (45), SLAY_ANIMAL (55)
    LD   A, 4
    CALL rng_range
    LD   HL, _imb_ammo_egos
    JP   _imb_pick_table_a
.melee_ego:
    ; Ego 1..8 (SLAY_ANIMAL..SLAY_DRAGON); Holy Avenger gets 1..4 STR p1
    LD   A, 8
    CALL rng_range
    INC  A                          ; 1..8
    PUSH AF
    CALL _imb_set_ego_a
    POP  AF
    CP   EGO_HOLY_AVENGER
    RET  NZ
    LD   A, 4
    CALL rng_range
    INC  A
    LD   (fi_add_p1), A
    RET

_imb_re_armour:
    ; B = category, C = magic_chance, temp_str_buf+2 = bonus_ac
    LD   A, (temp_str_buf + 2)
    LD   (fi_add_to_ac), A
    OR   A
    RET  Z
    ; Ego chance = trunc(magic_chance / 6)%
    LD   L, C
    LD   H, 0
    LD   C, 6
    PUSH BC
    CALL div_hl_c
    POP  BC
    LD   C, L
    LD   A, 100
    CALL rng_range
    CP   C
    RET  NC
    LD   A, (fi_add_to_ac)
    OR   A
    JP   M, _imb_re_cursed_armour
    ; Good armour ego by category B
    LD   A, B
    CP   ICAT_CLOAK
    JP   NZ, .not_cloak
    LD   A, 2
    CALL rng_range
    OR   A
    JP   NZ, .clk_stealth
    LD   A, 3
    CALL rng_range
    INC  A
    LD   HL, fi_add_to_ac
    ADD  A, (HL)
    LD   (HL), A
    LD   A, EGO_PROTECTION
    JP   _imb_set_ego_a
.clk_stealth:
    LD   A, 3
    CALL rng_range
    INC  A
    LD   (fi_add_p1), A
    LD   A, EGO_STEALTH
    JP   _imb_set_ego_a
.not_cloak:
    CP   ICAT_GLOVES
    JP   NZ, .not_gloves
    LD   A, 2
    CALL rng_range
    OR   A
    LD   A, EGO_FREE_ACTION
    JP   Z, _imb_set_ego_a
    LD   A, 3
    CALL rng_range
    INC  A
    LD   (fi_add_to_hit), A
    LD   A, 3
    CALL rng_range
    INC  A
    LD   (fi_add_to_dam), A
    LD   A, EGO_SLAYING
    JP   _imb_set_ego_a
.not_gloves:
    CP   ICAT_BOOTS
    JP   NZ, .not_boots
    LD   A, 3
    CALL rng_range
    ADD  A, EGO_SLOW_DESCENT
    PUSH AF
    CP   EGO_SPEED
    JP   NZ, .b_chk_st
    LD   A, 1
    LD   (fi_add_p1), A
    JP   .b_set
.b_chk_st:
    CP   EGO_STEALTH
    JP   NZ, .b_set
    LD   A, 3
    CALL rng_range
    INC  A
    LD   (fi_add_p1), A
.b_set:
    POP  AF
    JP   _imb_set_ego_a
.not_boots:
    CP   ICAT_HELM
    JP   NZ, .body_or_shield
    ; Crowns (SILVER_CROWN..JEWEL_ENCRUSTED_CROWN on Page 0)
    LD   A, (fi_add_ego)
    AND  ITEM_PAGE_BIT
    JP   NZ, .plain_helm
    LD   A, (fi_add_id)
    CP   ITEM_SLOT_SILVER_CROWN
    JP   C, .plain_helm
    CP   ITEM_SLOT_JEWEL_ENCRUSTED_CROWN + 1
    JP   NC, .plain_helm
    LD   A, 6
    CALL rng_range
    LD   HL, _imb_crown_egos
    CALL _imb_pick_table_a
    CP   EGO_REGENERATION
    RET  Z
    LD   A, 3
    CALL rng_range
    INC  A
    LD   (fi_add_p1), A
    RET
.plain_helm:
    LD   A, 3
    CALL rng_range
    PUSH AF                         ; 0=INT, 1=WIS, 2=INFRA_VISION
    ADD  A, EGO_INTELLIGENCE
    CALL _imb_set_ego_a
    POP  AF
    CP   2
    LD   A, 2
    JP   C, .h_p1
    LD   A, 4
.h_p1:
    CALL rng_range
    INC  A
    LD   (fi_add_p1), A
    RET

.body_or_shield:
    LD   A, 9
    CALL rng_range
    LD   HL, _imb_armour_egos
    CALL _imb_pick_table_a
    CP   EGO_RESIST
    RET  NZ
    LD   HL, fi_add_to_ac
    LD   A, (HL)
    ADD  A, 5
    LD   (HL), A
    RET

_imb_re_cursed_armour:
    LD   A, B
    CP   ICAT_HELM
    JP   Z, .rc_helm
    CP   ICAT_GLOVES
    JP   Z, .rc_gloves
    CP   ICAT_BOOTS
    JP   Z, .rc_boots
    CP   ICAT_CLOAK
    RET  NZ                         ; armor/shield cursed = EGO_NONE
    LD   A, 3
    CALL rng_range
    ADD  A, EGO_IRRITATION
    CP   EGO_VULNERABILITY
    JP   NZ, .rc_chk_env
    LD   HL, fi_add_to_ac
    LD   A, (HL)
    SUB  10
    LD   (HL), A
    LD   A, EGO_VULNERABILITY
    JP   .rc_mark
.rc_chk_env:
    CP   EGO_ENVELOPING
    JP   NZ, .rc_mark
    LD   HL, fi_add_to_hit
    LD   A, (HL)
    SUB  3
    LD   (HL), A
    LD   HL, fi_add_to_dam
    LD   A, (HL)
    SUB  3
    LD   (HL), A
    LD   A, EGO_ENVELOPING
    JP   .rc_mark
.rc_boots:
    LD   A, 3
    CALL rng_range
    ADD  A, EGO_SLOWNESS
    CP   EGO_SLOWNESS
    JP   NZ, .rc_mark
    LD   A, 0xFF
    LD   (fi_add_p1), A
    LD   A, EGO_SLOWNESS
    JP   .rc_mark
.rc_helm:
    LD   A, 6
    CALL rng_range
    ADD  A, EGO_STUPIDITY
    CP   EGO_BLINDNESS
    JP   C, .rc_neg_p1
    CP   EGO_UGLINESS
    JP   NZ, .rc_mark
    JP   .rc_neg_p1
.rc_gloves:
    LD   A, 2
    CALL rng_range
    ADD  A, EGO_CLUMSINESS
.rc_neg_p1:
    PUSH AF
    LD   A, 4
    CALL rng_range
    CPL                             ; -(rng(4)+1)
    LD   (fi_add_p1), A
    POP  AF
.rc_mark:
    LD   C, A
    LD   HL, fi_add_flags
    LD   A, (HL)
    OR   IF_CURSED
    LD   (HL), A
    LD   A, C
    JP   _imb_set_ego_a

_imb_pick_table_a:
    LD   E, A
    LD   D, 0
    ADD  HL, DE
    LD   A, (HL)
_imb_set_ego_a:
    LD   C, A
    LD   A, (fi_add_ego)
    AND  ITEM_PAGE_BIT
    OR   C
    LD   (fi_add_ego), A
    LD   A, C
    RET

_imb_re_ring:
    LD   A, (fi_add_ego)
    AND  ITEM_PAGE_BIT
    RET  Z
    LD   A, (fi_add_id)
    CP   ITEM_SLOT_RING_OF_PROTECTION
    JP   Z, .r_ac
    CP   ITEM_SLOT_RING_OF_LORDLY_PROTECTION_FIRE
    JP   C, .not_lordly
    CP   ITEM_SLOT_RING_OF_LORDLY_PROTECTION_COLD + 1
    JP   NC, .not_lordly
.r_ac:
    LD   A, (temp_str_buf + 2)
    LD   (fi_add_to_ac), A
    RET
.not_lordly:
    CP   ITEM_SLOT_RING_OF_SLAYING
    JP   NZ, .not_r_slay
    LD   A, (temp_str_buf + 0)
    LD   (fi_add_to_hit), A
    LD   A, (temp_str_buf + 1)
    LD   (fi_add_to_dam), A
    RET
.not_r_slay:
    CP   ITEM_SLOT_RING_OF_SPEED
    JP   NZ, .not_r_spd
    LD   A, (fi_add_flags)
    AND  IF_CURSED
    LD   A, 1
    JP   Z, .rsp_ok
    LD   A, 0xFF
.rsp_ok:
    LD   (fi_add_p1), A
    RET
.not_r_spd:
    CP   ITEM_SLOT_RING_OF_INCREASE_DAMAGE
    JP   NZ, .not_r_dam
    LD   A, (temp_str_buf + 1)
    LD   (fi_add_to_dam), A
    RET
.not_r_dam:
    CP   ITEM_SLOT_RING_OF_INCREASE_TO_HIT
    JP   NZ, .not_r_hit
    LD   A, (temp_str_buf + 0)
    LD   (fi_add_to_hit), A
    RET
.not_r_hit:
    CP   ITEM_SLOT_RING_OF_WOE
    JP   NZ, .not_r_woe
    LD   A, (temp_str_buf + 2)
    LD   (fi_add_to_ac), A
    LD   A, (temp_str_buf + 3)
    LD   (fi_add_p1), A
    RET
.not_r_woe:
    LD   A, (icat_flags_2)
    AND  ITR2_SUST_STAT
    RET  NZ                         ; Sustain rings keep p1 = 0
_imb_re_amulet:
    LD   A, (icat_flags_0)
    AND  ITR0_STR | ITR0_DEX | ITR0_CON | ITR0_INT | ITR0_WIS | ITR0_CHR | ITR0_SEARCH
    RET  Z
    LD   A, (temp_str_buf + 3)
    LD   (fi_add_p1), A
    RET

; ============================================================================
; Internal Helpers
; ============================================================================

_imb_srl_hl:
    LD   A, H
    OR   A
    RRA
    LD   H, A
    LD   A, L
    RRA
    LD   L, A
    RET

_imb_cpystr:
    LD   A, (HL)
    LD   (DE), A
    OR   A
    RET  Z
    INC  HL
    INC  DE
    JP   _imb_cpystr

; Copy inv[A] -> fi_add_* + item_cur_page
_imb_inv_to_fi_add:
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

_imb_format_no_unid_light:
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
    JP   _imb_cpystr

_imb_stage_itemdesc:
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

; Launcher helper: Page 0 slot A -> CF=1, A=req_msl(1..3), B=idx(0..5); preserves DE
_imb_launcher_msl:
    SUB  ITEM_SLOT_SHORT_BOW
    CP   6
    RET  NC
    LD   B, A
    PUSH DE
    LD   E, A
    LD   D, 0
    LD   HL, _imb_l_msl
    ADD  HL, DE
    LD   A, (HL)
    POP  DE
    SCF
    RET

; Trace ray from player along (df_dir_idx) for up to B steps.
; Output: CF=1 hit mon (A=mon_slot, D=dist), CF=0 hit wall/range (last open proj_x/y)
_imb_trace_missile:
    LD   A, (abi_player_x)
    LD   (proj_x), A
    LD   A, (abi_player_y)
    LD   (proj_y), A
    LD   A, (df_dir_idx)
    LD   E, A
    LD   D, 0
    LD   HL, dir_dx
    ADD  HL, DE
    LD   L, (HL)
    LD   H, 0
    PUSH HL
    LD   HL, dir_dy
    ADD  HL, DE
    LD   H, (HL)                    ; H = dy
    POP  DE
    LD   L, E                       ; L = dx
    ; H = dy, L = dx, B = max_range, D = dist
    LD   D, 0
.tr_lp:
    INC  D
    PUSH BC
    PUSH DE
    LD   A, (proj_x)
    ADD  A, L
    LD   C, A                       ; C = nx
    LD   A, (proj_y)
    ADD  A, H
    LD   B, A                       ; B = ny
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
    JP   Z, .tr_next
    PUSH HL
    CALL monster_find_at
    POP  HL
    JP   NC, .tr_next
    POP  DE                         ; D = dist
    POP  BC                         ; C = preserved launcher idx
    SCF
    RET
.wall_pop:
    POP  AF
.wall:
    POP  DE
    POP  BC
    OR   A
    RET
.tr_next:
    POP  DE
    POP  BC
    DEC  B
    JP   NZ, .tr_lp
    OR   A
    RET

_imb_drop_missile_9_10:
    LD   A, 10
    CALL rng_range
    OR   A
    RET  Z                          ; 1/10 breaks
    LD   A, (proj_x)
    LD   (fi_add_x), A
    LD   A, (proj_y)
    LD   (fi_add_y), A
    LD   A, 1
    LD   (fi_add_qty), A
    CALL floor_item_add
    RET  NC
    LD   HL, zp_dirty_count
    INC  (HL)
    SCF
    RET

_imb_is_fi_potion:
    LD   A, (fi_add_ego)
    AND  ITEM_PAGE_BIT
    JP   NZ, .no
    LD   A, (fi_add_id)
    CALL item_get_category_a
    CP   ICAT_POTION
    JP   Z, .yes
.no:
    OR   A
    RET
.yes:
    SCF
    RET

_imb_print_fired_act:
    PUSH AF
    XOR  A
    JP   _imb_ammo_act_go
_imb_print_ammo_act:
    PUSH AF
    LD   A, (fi_add_flags)
    AND  IF_IDENTIFIED
_imb_ammo_act_go:
    PUSH AF
    LD   HL, _imb_s_The
    LD   DE, temp_str_buf
    CALL _imb_cpystr
    XOR  A
    CALL _imb_stage_itemdesc
    POP  AF
    CALL _imb_format_no_unid_light
    POP  AF
    CALL huff_decode_string
    LD   HL, temp_str_buf
    JP   msg_print_str

_imb_print_fired_vs_mon:
    PUSH AF
    XOR  A
    JP   _imb_ammo_vs_go
_imb_print_ammo_vs_mon:
    PUSH AF
    LD   A, (fi_add_flags)
    AND  IF_IDENTIFIED
_imb_ammo_vs_go:
    PUSH AF
    LD   HL, _imb_s_The
    LD   DE, temp_str_buf
    CALL _imb_cpystr
    XOR  A
    CALL _imb_stage_itemdesc
    POP  AF
    CALL _imb_format_no_unid_light
    POP  AF
    CALL huff_decode_string         ; e.g. " misses" / " hits" (B = len)
    LD   L, B
    LD   H, 0
    ADD  HL, DE
    EX   DE, HL                     ; DE -> NUL after verb
    LD   HL, .s_the
    CALL _imb_cpystr
    LD   A, (cmb_type)
    CALL monster_get_name_ptr
    CALL _imb_cpystr
    LD   A, '.'
    LD   (DE), A
    INC  DE
    XOR  A
    LD   (DE), A
    LD   HL, temp_str_buf
    JP   msg_print_str
.s_the: DB " the ", 0

_imb_add_signed_hl:
    LD   E, A
    ADD  A, A
    SBC  A, A
    LD   D, A
    ADD  HL, DE
    RET

_imb_calc_bow_tohit:
    PUSH DE
    LD   A, (fi_add_to_hit)
    LD   HL, inv_to_hit + EQUIP_WEAPON
    ADD  A, (HL)
    CALL _imb_calc_bow_tohit_base
    POP  DE
    LD   E, D
    LD   D, 0
    CALL sub_hl_de                  ; - dist
    RET  NC
    LD   HL, 0
    RET

; _imb_calc_bow_tohit_base — combat_calc_tohit_common(BTH_BOW=4, adj=1)
; Input: A = signed extra to-hit (ammo/item [+ launcher]); adds PL_TOHIT internally
; Output: HL = unsigned 16-bit to-hit
_imb_calc_bow_tohit_base:
    LD   HL, player_data + PL_TOHIT
    ADD  A, (HL)
    PUSH AF                         ; save signed total_tohit
    LD   A, (player_data + PL_CLASS)
    LD   E, A
    LD   D, 0
    LD   A, CLASS_PROP_SIZE
    CALL mul_de_a
    LD   DE, class_properties + 4   ; BTH_BOW
    ADD  HL, DE
    LD   C, (HL)                    ; C = class bow (preserved by mul_de_a)
    LD   A, (player_data + PL_RACE)
    LD   E, A
    LD   D, 0
    LD   A, RACE_PROP_SIZE
    CALL mul_de_a
    LD   DE, race_properties + 8    ; race BOW (signed)
    ADD  HL, DE
    LD   A, (HL)
    LD   B, A                       ; B = race BOW (signed)
    ADD  A, C
    PUSH AF                         ; preserve sum & CF across sign check
    LD   A, B
    OR   A
    JP   M, .race_neg
    POP  AF
    JP   NC, .race_ok
    LD   A, 255
    JP   .race_ok
.race_neg:
    POP  AF
    JP   C, .race_ok
    XOR  A
.race_ok:
    LD   C, A
    LD   A, (zp_eff_bless)
    OR   A
    JP   Z, .no_bl
    LD   A, C
    ADD  A, 5
    LD   C, A
.no_bl:
    LD   A, (zp_eff_hero)
    OR   A
    JP   Z, .no_hr
    LD   A, C
    ADD  A, 12
    LD   C, A
.no_hr:
    POP  AF                         ; signed total_tohit
    OR   A
    JP   M, .neg_th
    LD   E, A
    LD   D, 0
    LD   A, 3
    CALL mul_de_a                   ; HL = 3 * total_tohit (preserves C)
    LD   E, C
    LD   D, 0
    ADD  HL, DE
    JP   .th_ok
.neg_th:
    CALL neg_a
    LD   E, A
    LD   D, 0
    LD   A, 3
    CALL mul_de_a
    EX   DE, HL
    LD   L, C
    LD   H, 0
    CALL sub_hl_de
    JP   NC, .th_ok
    LD   HL, 0
.th_ok:
    PUSH HL
    LD   A, (player_data + PL_CLASS)
    LD   E, A
    ADD  A, A
    ADD  A, A
    ADD  A, E
    LD   E, A
    LD   D, 0
    LD   HL, class_level_adj + 1
    ADD  HL, DE
    LD   E, (HL)                    ; D is still 0
    LD   A, (player_data + PL_LEVEL)
    CALL mul_de_a                   ; HL = level * bow_adj (16-bit)
    POP  DE
    ADD  HL, DE
    RET

; _imb_roll_d20_and_hit — d20 + 16-bit range roll against B = cr_ac
; Input: HL = 16-bit tohit, B = cr_ac
; Output: CF=1 hit, CF=0 miss
_imb_roll_d20_and_hit:
    LD   A, 20
    CALL rng_range                  ; preserves BC, DE, HL
    OR   A
    JP   Z, .miss                   ; 0 (+1 = nat 1)
    CP   19
    JP   Z, .hit                    ; 19 (+1 = nat 20)
    LD   A, H
    OR   A
    JP   NZ, .roll16
    LD   A, L
    CP   2
    JP   C, .miss
.roll16:
    CALL _mc_rng_range_16           ; HL in [0..tohit-1], preserves BC
    LD   A, H
    OR   A
    JP   NZ, .hit                   ; >= 256 > u8 B
    LD   A, L
    CP   B
    CCF
    RET
.miss:
    OR   A
    RET
.hit:
    SCF
    RET

_imb_apply_ammo_ego:
    LD   A, (fi_add_ego)
    AND  EGO_ID_MASK
    OR   A
    RET  Z
    LD   C, A
    LD   A, (cmb_type)
    LD   E, A
    LD   A, C
    CP   EGO_AMMO_FIRE
    JP   NZ, .chk_evil
    PUSH DE
    LD   D, 0
    LD   HL, cr_cdefense
    ADD  HL, DE
    LD   A, (HL)
    AND  CD_FIRE
    POP  DE
    JP   Z, .fire_2d4
    ; 1.5x dmg vs CD_FIRE
    LD   A, D
    OR   A
    RRA
    ADD  A, D
    JP   NC, .setd
    LD   A, 0xFF
.setd:
    LD   D, A
.fire_2d4:
    PUSH DE
    LD   BC, 0x0204
    CALL roll_dice_bc               ; L = 2d4
    POP  DE
    LD   A, D
    ADD  A, L
    JP   NC, .f2d4_ok
    LD   A, 0xFF
.f2d4_ok:
    LD   D, A
    RET
.chk_evil:
    PUSH DE
    LD   D, 0
    LD   HL, cr_mflags
    ADD  HL, DE
    LD   B, (HL)
    POP  DE
    CP   EGO_AMMO_SLAY_EVIL
    JP   NZ, .chk_drag
    LD   A, B
    AND  CF_EVIL
    RET  Z
    LD   A, 3
    JP   .muld
.chk_drag:
    CP   EGO_DRAGON_SLAYING
    JP   NZ, .chk_anim
    LD   A, B
    AND  CF_DRAGON
    RET  Z
    LD   A, 5
    JP   .muld
.chk_anim:
    CP   EGO_AMMO_SLAY_ANIMAL
    RET  NZ
    LD   A, B
    AND  CF_ANIMAL
    RET  Z
    LD   A, 2
.muld:
    LD   E, D
    LD   D, 0
    CALL mul_de_a
    LD   A, H
    OR   A
    LD   D, L
    RET  Z
    LD   D, 0xFF
    RET

; Critical blow: A = item weight, D = dmg -> D = final dmg
_imb_crit_weight:
    PUSH DE                         ; [D = dmg]
    LD   E, A
    LD   D, 0
    PUSH DE                         ; [DE = weight]
    ; Add PL_LEVEL * class_level_adj[class*5 + 0] (BTH/lvl)
    LD   A, (player_data + PL_CLASS)
    LD   E, A
    ADD  A, A
    ADD  A, A
    ADD  A, E
    LD   E, A
    LD   D, 0
    LD   HL, class_level_adj
    ADD  HL, DE
    LD   E, (HL)
    LD   D, 0
    LD   A, (player_data + PL_LEVEL)
    CALL mul_de_a
    POP  DE                         ; DE = weight
    PUSH DE                         ; keep [weight] below [weight + lvl*bth]
    ADD  HL, DE                     ; HL = weight + lvl * BTH/lvl
    PUSH HL
    ; Compute signed melee total_tohit bonus (PL_TOHIT +/- unarmed/heavy penalty)
    LD   A, (player_data + PL_TOHIT)
    LD   B, A
    LD   A, (inv_item_id + EQUIP_WEAPON)
    CP   EMPTY_SLOT
    JP   Z, .mth_unarm
    LD   A, (wield_missile_type)
    OR   A
    JP   NZ, .mth_ok
    LD   HL, (wield_weight_lo)
    LD   A, H
    OR   L
    JP   Z, .mth_unarm
    PUSH HL                         ; weight
    LD   A, (player_data + PL_STR_CUR)
    LD   E, A
    LD   D, 0
    LD   A, 15
    PUSH BC
    CALL mul_de_a                   ; HL = STR * 15
    POP  BC
    POP  DE                         ; weight
    CALL sub_hl_de
    JP   NC, .mth_ok
    ; negative penalty = HL (>= -128)
    LD   A, H
    CP   0xFF
    JP   NZ, .mth_cap
    LD   A, L
    OR   A
    JP   M, .mth_add
.mth_cap:
    LD   A, 0x80
.mth_add:
    ADD  A, B
    JP   .mth_set
.mth_unarm:
    LD   A, B
    SUB  3
.mth_set:
    LD   B, A
.mth_ok:
    ; Add signed 5 * B to HL on stack
    LD   A, B
    OR   A
    JP   M, .neg_th
    LD   E, A
    LD   D, 0
    LD   A, 5
    CALL mul_de_a
    POP  DE
    ADD  HL, DE
    JP   .got_ch
.neg_th:
    CALL neg_a
    LD   E, A
    LD   D, 0
    LD   A, 5
    CALL mul_de_a
    EX   DE, HL
    POP  HL
    CALL sub_hl_de
    JP   NC, .got_ch
    LD   HL, 0
.got_ch:
    ; Roll [0..4999]
    PUSH HL
    LD   BC, 5000
    LD   DE, 0x1FFF
    CALL _imb_rng16
    EX   DE, HL                     ; DE = rand(5000)
    POP  HL                         ; HL = chance
    CALL cmp_hl_de
    JP   Z, .no_crit
    JP   C, .no_crit
    ; tier_weight = weight + rng(650)
    LD   BC, 650
    LD   DE, 0x03FF
    CALL _imb_rng16                 ; HL = rand(650)
    POP  DE                         ; weight
    ADD  HL, DE
    EX   DE, HL                     ; DE = tier_weight
    POP  BC                         ; B = orig dmg
    ; >=900: 5x+20, >=700: 4x+15, >=400: 3x+10, else 2x+5
    LD   C, 20
    LD   HL, 899
    CALL cmp_hl_de
    LD   A, 5
    JP   C, .cmul
    LD   C, 15
    LD   HL, 699
    CALL cmp_hl_de
    LD   A, 4
    JP   C, .cmul
    LD   C, 10
    LD   HL, 399
    CALL cmp_hl_de
    LD   A, 3
    JP   C, .cmul
    LD   C, 5
    LD   A, 2
.cmul:
    LD   E, B
    LD   D, 0
    CALL mul_de_a
    LD   B, 0
    ADD  HL, BC
    LD   A, H
    OR   A
    LD   D, L
    RET  Z
    LD   D, 0xFF
    RET
.no_crit:
    POP  DE                         ; discard weight
    POP  DE                         ; D = orig dmg
    RET

_imb_rng16:
    CALL rng_next_u16
    LD   A, H
    AND  D
    LD   H, A
    LD   A, L
    AND  E
    LD   L, A
    OR   A
    PUSH HL
    CALL sbc_hl_bc
    POP  HL
    JP   NC, _imb_rng16
    RET

_imb_damage_monster:
    LD   A, (cmb_slot)
    CALL monster_get_ptr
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
    OR   A
    RET
.dead:
    SCF
    RET

_imb_kill_cmb_mon:
    LD   HL, _imb_s_slay_pre
    LD   DE, temp_str_buf
    CALL _imb_cpystr
    LD   A, (cmb_type)
    CALL monster_get_name_ptr
    CALL _imb_cpystr
    LD   A, '.'
    LD   (DE), A
    INC  DE
    XOR  A
    LD   (DE), A
    LD   HL, temp_str_buf
    CALL msg_print_str
    LD   A, (cmb_slot)
    JP   tramp_modal_kill_monster

_imb_l_msl:        DB 1, 1, 1, 2, 2, 3
_imb_l_range:      DB 25, 30, 35, 25, 35, 20
_imb_l_mult:       DB 2, 3, 4, 3, 4, 2

_imb_chest_lvl:    DB 7, 15, 25, 35, 45, 50, 0
_imb_chest_traps:
    DB CHEST_P1_TRAP_POISON, CHEST_P1_TRAP_POISON
    DB CHEST_P1_TRAP_PARA, CHEST_P1_TRAP_PARA, CHEST_P1_TRAP_PARA
    DB CHEST_P1_TRAP_EXPL, CHEST_P1_TRAP_EXPL
    DB CHEST_P1_TRAP_SUMMON, CHEST_P1_TRAP_SUMMON, CHEST_P1_TRAP_SUMMON
    DB (CHEST_P1_TRAP_STR | CHEST_P1_TRAP_POISON | CHEST_P1_TRAP_PARA)
    DB (CHEST_P1_TRAP_STR | CHEST_P1_TRAP_POISON | CHEST_P1_TRAP_PARA)
    DB (CHEST_P1_TRAP_STR | CHEST_P1_TRAP_POISON | CHEST_P1_TRAP_PARA)
    DB (CHEST_P1_TRAP_SUMMON | CHEST_P1_TRAP_EXPL)

_imb_ammo_egos:
    DB EGO_AMMO_FIRE, EGO_AMMO_SLAY_EVIL, EGO_DRAGON_SLAYING, EGO_AMMO_SLAY_ANIMAL
_imb_crown_egos:
    DB EGO_MIGHT, EGO_LORDLINESS, EGO_MAGI, EGO_BEAUTY, EGO_SEEING, EGO_REGENERATION
_imb_armour_egos:
    DB EGO_RESIST, EGO_RESIST_ACID, EGO_RESIST_FIRE, EGO_RESIST_FIRE
    DB EGO_RESIST_COLD, EGO_RESIST_COLD, EGO_RESIST_LIGHT, EGO_RESIST_LIGHT, EGO_RESIST_LIGHT

_imb_s_The:        DB "The ", 0
_imb_s_slay_pre:   DB "You have slain the ", 0

ovl_end:
    ASSERT_OVL_FIT ovl_start, ovl_end
    SAVEBIN "ovl_item_mgt_b.ovl", ovl_start, ovl_end - ovl_start
