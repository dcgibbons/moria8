; turn.asm — Resident Intel 8080 Turn Engine, Regeneration, Poison/Effects, Hunger & Light (M3)
;
; Implements docs/TURN_RENDER_CONTRACT.md (TRN-009, TRN-010, TRN-011, TRN-014, TRN-015).
; Pure Intel 8080 assembly (sjasmplus v1.24.0, 0xNN hex syntax).

    IFNDEF CORE_8080_TURN_ASM
    DEFINE CORE_8080_TURN_ASM 1

    EXPORT turn_post_action
    EXPORT eff_heal
    EXPORT turn_apply_one_damage
    EXPORT player_update_hunger_state

poison_damage_tbl:
    DB   4, 3, 3, 2, 1, 0x82, 0x82, 0x82, 0x83

_turn_hng_thresh:
    DW   150, 50, 10

eff_heal:
    PUSH DE
    EX   DE, HL
    LD   HL, (player_data + PL_HP_LO)
    ADD  HL, DE
    JP   NC, .nw
    LD   HL, 0xFFFF
.nw:
    EX   DE, HL
    LD   HL, (player_data + PL_MHP_LO)
    EX   DE, HL                 ; HL = healed HP, DE = MHP
    CALL cmp_hl_de              ; CF=1 if HL < DE
    JP   C, .st
    EX   DE, HL
    XOR  A
    LD   (regen_frac_lo), A
    LD   (zp_regen_frac), A
.st:
    POP  DE
_turn_store_hp:
    LD   (player_data + PL_HP_LO), HL
    LD   (abi_player_hp), HL
    JP   status_mark_dirty

turn_apply_one_damage:
    OR   A
    JP   Z, .ks
    LD   (zp_death_source), A
    LD   (abi_death_source), A
    LD   (df_death_source), A
.ks:
    CALL _turn_inc_disturb
    EX   DE, HL
    LD   HL, (player_data + PL_HP_LO)
    CALL sub_hl_de
    JP   C, .dead
    JP   Z, .dead
    CALL _turn_store_hp
    OR   A
    RET
.dead:
    LD   HL, zp_game_flags
    LD   A, (HL)
    OR   GAME_FLAG_OVER
    LD   (HL), A
    LD   HL, abi_game_flags
    LD   A, (HL)
    OR   GAME_FLAG_OVER
    LD   (HL), A
    LD   HL, 0
    CALL _turn_store_hp
    SCF
    RET

turn_post_action:
    XOR  A
    LD   (turn_scene_dirty), A

    LD   A, (abi_game_flags)
    RRA
    JP   C, .step_f

    CALL _turn_tick_regen
    CALL _turn_tick_effects
    LD   A, (abi_game_flags)
    RRA
    JP   C, .step_f
    CALL _turn_tick_mana

    ; Pseudo-ID cadence: every 16 turns if not confused, 1 / (10 + 750/(5+lvl))
    LD   A, (abi_turn)
    AND  0x0F
    CP   0x0F
    JP   NZ, .no_pid
    LD   A, (zp_eff_confuse)
    OR   A
    JP   NZ, .no_pid
    LD   A, (player_data + PL_LEVEL)
    ADD  A, 5
    LD   C, A
    LD   HL, 750
    CALL div_hl_c
    LD   A, L
    ADD  A, 10
    CALL rng_range
    OR   A
    CALL Z, tramp_items_pseudo_id
.no_pid:

    ; MON-039: 1-in-160 chance to spawn an ambient wanderer beyond sight
    LD   A, CAT_MALLOC_CHANCE
    CALL rng_range
    OR   A
    CALL Z, tramp_modal_place_wanderer

    ; Monster AI tick when monsters are present
    LD   A, (abi_mon_count)
    OR   A
    CALL NZ, monster_ai_tick

.step_f:
    LD   HL, (abi_turn)
    INC  HL
    LD   (abi_turn), HL
    LD   (zp_turn_lo), HL

    LD   A, (abi_game_flags)
    RRA
    JP   C, .fold_dirty

    LD   A, (player_pflags2)
    AND  PFLAG2_TELEPORT
    JP   Z, .fold_dirty
    LD   A, 100
    CALL rng_range
    OR   A
    JP   NZ, .fold_dirty
    XOR  A
    CALL tramp_items_eff_teleport
    LD   A, 1
    LD   (turn_scene_dirty), A

.fold_dirty:
    LD   A, (zp_dirty_count)
    LD   HL, turn_scene_dirty
    OR   (HL)
    LD   (HL), A
    XOR  A
    LD   (zp_dirty_count), A

    CALL status_mark_dirty
    CALL player_sync_to_abi

    LD   A, (abi_game_flags)
    RRA
    RET

_turn_tick_regen:
    ; B flags: bit0=resting, bit1=PFLAG2_REGEN
    LD   B, 0
    LD   A, (auto_rest_active)
    OR   A
    JP   Z, .nr
    INC  B
.nr:
    LD   A, (player_pflags2)
    AND  PFLAG2_REGEN
    JP   Z, .chk_hp
    LD   A, B
    OR   2
    LD   B, A

.chk_hp:
    PUSH BC                     ; save B flags cleanly across DE/HL checks
    LD   HL, (player_data + PL_HP_LO)
    EX   DE, HL
    LD   HL, (player_data + PL_MHP_LO)
    EX   DE, HL                 ; HL = HP, DE = MHP
    CALL cmp_hl_de              ; CF=1 if HP < MHP, preserves DE
    JP   C, .try_hp
    XOR  A
    LD   (regen_frac_lo), A
    LD   (zp_regen_frac), A
    JP   .pop_hp_ret
.try_hp:
    LD   A, (zp_eff_poison)
    OR   A
    JP   NZ, .pop_hp_ret

    ; When starving (food == 0), rate = 0 and only REGEN_HPBASE accumulates.
    LD   HL, (player_data + PL_FOOD_LO)
    LD   A, H
    OR   L
    JP   NZ, .calc_rate
    LD   E, 0                   ; E:HL = 0:0000
    JP   .add_base
.calc_rate:
    POP  BC                     ; B = flags, DE STILL holds MHP!
    PUSH BC
    LD   A, (player_data + PL_HUNGER)
    LD   L, REGEN_NORMAL
    CP   HUNGER_WEAK
    JP   C, .rk
    LD   L, REGEN_WEAK
    JP   Z, .rk
    LD   L, REGEN_FAINT
.rk:
    LD   H, 0
    LD   A, B
    RRA
    JP   NC, .nrd
    ADD  HL, HL
.nrd:
    ; 24-bit E:HL = DE (MHP) * HL (rate) using i8080_tmp_0 (lo=acc_hi, hi=loop count)
    LD   B, H
    LD   C, L
    LD   HL, 0x1000
    LD   (i8080_tmp_0), HL
    LD   HL, 0
.m24:
    ADD  HL, HL
    LD   A, (i8080_tmp_0)
    RLA
    LD   (i8080_tmp_0), A
    LD   A, C
    ADD  A, A
    LD   C, A
    LD   A, B
    RLA
    LD   B, A
    JP   NC, .ms
    ADD  HL, DE
    JP   NC, .ms
    LD   A, (i8080_tmp_0)
    INC  A
    LD   (i8080_tmp_0), A
.ms:
    LD   A, (i8080_tmp_0 + 1)
    DEC  A
    LD   (i8080_tmp_0 + 1), A
    JP   NZ, .m24
    LD   A, (i8080_tmp_0)
    LD   E, A

    ; Scale 24-bit product x1.5 (E:HL += E:HL >> 1) when PFLAG2_REGEN is worn
    POP  BC
    PUSH BC
    LD   A, B
    AND  2
    JP   Z, .add_base
    LD   A, E
    OR   A
    RRA
    LD   B, A                   ; B = half byte 2
    LD   A, H
    RRA
    LD   C, A                   ; C = half byte 1
    LD   A, L
    RRA                         ; A = half byte 0
    ADD  A, L
    LD   L, A
    LD   A, H
    ADC  A, C
    LD   H, A
    LD   A, E
    ADC  A, B
    LD   E, A

.add_base:
    LD   BC, REGEN_HPBASE
    ADD  HL, BC
    JP   NC, .nb
    INC  E
.nb:
    LD   A, (regen_frac_lo)
    ADD  A, L
    LD   (regen_frac_lo), A
    LD   A, (zp_regen_frac)
    ADC  A, H
    LD   (zp_regen_frac), A
    LD   A, E
    ADC  A, 0
    JP   Z, .pop_hp_ret
    LD   L, A
    LD   H, 0
    CALL eff_heal

.pop_hp_ret:
    POP  BC
    RET

_turn_tick_mana:
    LD   A, (player_data + PL_SPELL_TYPE)
    OR   A
    RET  Z
    LD   HL, player_data + PL_MANA
    LD   A, (player_data + PL_MAX_MANA)
    CP   (HL)
    RET  Z
    RET  C

    LD   A, (abi_turn)
    RRA
    JP   NC, .inc_mp            ; Even turns (0, 2 mod 4) always regen
    RRA
    RET  C                      ; Turn & 3 == 3 -> skip (regens on 0, 1, 2 of 4 = x1.5)
    LD   A, (player_pflags2)
    AND  PFLAG2_REGEN
    RET  Z                      ; Odd turn without PFLAG2_REGEN -> skip
.inc_mp:
    INC  (HL)
    LD   A, (HL)
    LD   (abi_player_mp), A
    RET

_turn_tick_effects:
    ; Walk HL sequentially across zp_eff_poison .. zp_eff_word_recall
    ; 1. zp_eff_poison: decrement first; damage only if remaining > 0 (TRN-010)
    LD   HL, zp_eff_poison
    LD   A, (HL)
    OR   A
    JP   Z, .blind
    DEC  (HL)
    JP   NZ, .p_dmg
    PUSH HL
    LD   A, HSTR_EFF_POISON_END
    CALL msg_print_huff
    POP  HL
    JP   .blind
.p_dmg:
    PUSH HL
    LD   A, (player_data + PL_CON_CUR)
    CALL player_con_hp_adj
    ADD  A, 4
    LD   HL, poison_damage_tbl
    CALL hl_add_a
    LD   A, (HL)
    OR   A
    JP   P, .ap
    AND  0x7F
    LD   C, A
    LD   HL, (abi_turn)
    CALL div_hl_c
    OR   A
    JP   NZ, .dp                ; OR A cleared CF=0
    LD   A, 1
.ap:
    LD   L, A
    LD   H, 0
    LD   A, DEATH_POISON
    CALL turn_apply_one_damage
.dp:
    POP  HL

.blind:
    INC  HL                     ; zp_eff_blind
    LD   A, (player_curse_flags)
    AND  ITR3_BLIND
    JP   Z, .blind_norm
    LD   A, (HL)
    OR   A
    JP   NZ, .blind_cursed_dec
    INC  (HL)
    LD   A, 1
    LD   (vis_room_revealed), A
    CALL _turn_inc_disturb
    PUSH HL
    LD   HL, zp_dirty_count
    INC  (HL)
    POP  HL
    JP   .conf
.blind_cursed_dec:
    CP   2
    JP   C, .conf
.blind_norm:
    LD   A, HSTR_EFF_BLIND_END
    CALL _turn_dec_hstr
    JP   NC, .conf
    LD   A, 1
    LD   (vis_room_revealed), A
    PUSH HL
    LD   HL, zp_dirty_count
    INC  (HL)
    POP  HL
.conf:
    INC  HL                     ; zp_eff_confuse
    LD   A, HSTR_EFF_CONFUSE_END
    CALL _turn_dec_hstr

    INC  HL                     ; zp_eff_paralyze
    LD   A, HSTR_EFF_PARALYZE_END
    CALL _turn_dec_hstr

    ; Tick Fear before Haste/Slow and Heroism so ITR3_TIMID checks pre-expiry hero
    PUSH HL
    LD   HL, eff_fear_timer
    LD   A, (player_curse_flags)
    AND  ITR3_TIMID
    JP   Z, .fear_norm
    LD   A, (zp_eff_hero)
    OR   A
    JP   NZ, .fear_norm
    LD   A, (HL)
    OR   A
    JP   NZ, .fear_cursed_dec
    INC  (HL)
    CALL _turn_inc_disturb
    JP   .fear_done
.fear_cursed_dec:
    CP   2
    JP   C, .fear_done
.fear_norm:
    LD   A, HSTR_EFF_FEAR_END
    CALL _turn_dec_hstr
.fear_done:
    POP  HL

.spd:
    INC  HL                     ; zp_eff_speed (unsigned haste 0..127)
    LD   A, HSTR_EFF_HASTE_END
    CALL _turn_dec_hstr

.blk:
    ; HL+1 is zp_eff_protect..zp_eff_see_inv (9 bytes), with +4=bless, +5=hero, +6=zp_eff_slow
    INC  HL
    LD   B, 9
    LD   C, 0
.blp:
    LD   A, (HL)
    OR   A
    JP   Z, .bnx
    DEC  (HL)
    JP   NZ, .bnx
    LD   A, C
    CP   4                      ; zp_eff_bless expiry
    JP   NZ, .chk_hr
    PUSH HL
    PUSH BC
    LD   A, 10
    CALL tramp_help_cold
    JP   .exp_pop
.chk_hr:
    CP   5                      ; zp_eff_hero expiry (-10 MHP, clamp HP)
    JP   NZ, .chk_slw
    PUSH HL
    PUSH BC
    LD   HL, (player_data + PL_MHP_LO)
    LD   DE, 10
    CALL sub_hl_de
    JP   NC, .hr_ok
    LD   HL, 1
.hr_ok:
    LD   (player_data + PL_MHP_LO), HL
    LD   (abi_player_mhp), HL
    LD   HL, 0
    CALL eff_heal
    CALL _turn_inc_disturb
    JP   .exp_pop
.chk_slw:
    CP   6                      ; zp_eff_slow expiry (concurrent with haste)
    JP   NZ, .bnx
    PUSH HL
    PUSH BC
    LD   A, HSTR_EFF_SLOW_END
    CALL msg_print_huff
.exp_pop:
    POP  BC
    POP  HL
.bnx:
    INC  HL
    INC  C
    DEC  B
    JP   NZ, .blp

    ; HL is now at zp_eff_word_recall
    LD   A, (HL)
    OR   A
    JP   Z, .invuln
    DEC  (HL)
    CALL Z, _turn_trigger_word_recall

.invuln:
    ; Invulnerability timer (TRN-014 disturb on expiry)
    LD   HL, eff_invuln_timer
    LD   A, (HL)
    OR   A
    JP   Z, .no_invuln
    DEC  (HL)
    CALL Z, _turn_inc_disturb
.no_invuln:

    ; Detect Monsters timer (no disturb on expiry per TRN-014)
    LD   HL, eff_detect_timer
    LD   A, (HL)
    OR   A
    JP   Z, .no_detect
    DEC  (HL)
    JP   NZ, .no_detect
    LD   A, 1
    LD   (muv_clear_detected), A
    LD   (vis_room_revealed), A
    CALL monster_update_visibility_all
    LD   HL, zp_dirty_count
    INC  (HL)
.no_detect:

    CALL _turn_tick_hunger
    RET  C
    JP   _turn_tick_light

_turn_dec_hstr:
    LD   B, A
    LD   A, (HL)
    OR   A
    RET  Z
    DEC  (HL)
    RET  NZ
    LD   A, B
    PUSH HL
    CALL msg_print_huff
    POP  HL
    SCF
    RET

_turn_trigger_word_recall:
    LD   A, (abi_player_dlvl)
    OR   A
    JP   NZ, .tt
    LD   A, (player_data + PL_MAX_DLVL)
    OR   A
    RET  Z                      ; Never been to dungeon -> fizzle
    PUSH AF
    LD   HL, (abi_player_x)
    LD   C, L
    LD   B, H
    CALL _mc_tile_clr_occ
    POP  AF
    LD   (abi_player_dlvl), A
    LD   (player_data + PL_DLEVEL), A
    XOR  A
    CALL _gl_enter_dungeon
    JP   .dn
.tt:
    LD   HL, (abi_player_x)
    LD   C, L
    LD   B, H
    CALL _mc_tile_clr_occ
    CALL _gl_enter_town
.dn:
    CALL los_update_visibility
    CALL monster_update_visibility_all
    CALL game_loop_redraw_fresh
    CALL msg_clear
    LD   A, HSTR_RECALL_ARRIVE
    CALL msg_print_huff
    CALL _turn_inc_disturb
    LD   HL, zp_dirty_count
    INC  (HL)
    RET

_turn_tick_hunger:
    LD   HL, (player_data + PL_FOOD_LO)
    LD   A, H
    OR   L
    JP   Z, .starve_chk         ; Already 0 at entry -> starve after state update
    LD   E, 1                   ; Base digestion: 1 food/turn
    LD   A, (player_pflags2)
    LD   D, A
    AND  PFLAG2_SLOW_DIGEST
    JP   Z, .chk_regen_food
    LD   A, (abi_turn)
    RRA
    JP   NC, .chk_regen_food
    DEC  E                      ; Slow digestion skips base 1 on odd turns
.chk_regen_food:
    LD   A, D
    AND  PFLAG2_REGEN
    JP   Z, .sub_food
    INC  E
    INC  E
    INC  E                      ; Regeneration adds +3 digestion/turn
.sub_food:
    LD   A, E
    OR   A
    JP   Z, .skip_starve
    LD   D, 0                   ; DE = 1, 3, or 4
    CALL sub_hl_de
    JP   NC, .store_food
    LD   HL, 0                  ; Saturate at 0
.store_food:
    LD   (player_data + PL_FOOD_LO), HL
.skip_starve:
    LD   A, 1                   ; suppress starvation damage on decrement / 1->0 turn
    JP   .do_hs
.starve_chk:
    XOR  A                      ; food was already 0 -> take starvation damage
.do_hs:
    PUSH AF
    CALL player_update_hunger_state
    LD   A, B
    CP   C
    JP   NC, .chk_starve
    CALL _turn_inc_disturb
    CALL sound_bell
.chk_starve:
    POP  AF
    OR   A
    RET  NZ
    LD   HL, 1
    LD   A, DEATH_STARVE
    JP   turn_apply_one_damage

player_update_hunger_state:
    LD   HL, (player_data + PL_FOOD_LO)
    EX   DE, HL
    LD   HL, _turn_hng_thresh
    LD   BC, 0x0300             ; B = 3, C = state (0..3)
.hlp:
    LD   A, E
    SUB  (HL)
    INC  HL
    LD   A, D
    SBC  A, (HL)
    INC  HL
    JP   NC, .gh
    INC  C
    DEC  B
    JP   NZ, .hlp
.gh:
    LD   A, (player_data + PL_HUNGER)
    LD   B, A
    LD   A, C
    LD   (player_data + PL_HUNGER), A
    LD   (zp_hunger_state), A
    LD   (abi_hunger_state), A
    RET

_turn_tick_light:
    LD   A, (inv_item_id + EQUIP_LIGHT)
    INC  A
    RET  Z
    LD   HL, inv_p1 + EQUIP_LIGHT
    LD   A, (HL)
    OR   A
    JP   NZ, .tf
.cr:
    XOR  A
    LD   (player_data + PL_LIGHT_RAD), A
    LD   (zp_light_radius), A
    LD   (abi_light_rad), A
    RET
.tf:
    LD   A, (light_tick_counter)
    INC  A
    CP   30
    JP   C, .sv
    XOR  A
    LD   (light_tick_counter), A
    DEC  (HL)
    LD   A, (HL)
    CP   2
    JP   NZ, .co
    LD   A, HSTR_TTL_DIM
    JP   msg_print_huff
.co:
    OR   A
    RET  NZ
    LD   A, HSTR_TTL_OUT
    CALL msg_print_huff
    CALL .cr
    LD   HL, zp_dirty_count
    INC  (HL)
    RET
.sv:
    LD   (light_tick_counter), A
    RET

_turn_inc_disturb:
    LD   A, (zp_disturb)
    INC  A
    RET  Z
    LD   (zp_disturb), A
    RET

    ENDIF
