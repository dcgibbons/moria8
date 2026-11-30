// test_turn.s — Orchestration coverage for common/turn.s

.pc = $0801 "BASIC Stub"
:BasicUpstart2(bootstrap)

.pc = $080E "Bootstrap"

.encoding "screencode_mixed"

bootstrap:
    jmp test_start

.pc = $0830 "Test Code"

#import "../../../../core/6502/zeropage.s"
#import "../../../../core/6502/tables.s"
#import "../../../../core/6502/item_defs.s"
#import "../../../../core/6502/math.s"

.const FLAG_OCCUPIED       = $01
.const FLAG_VISITED        = $04
.const FLAG_LIT            = $08
.const PL_HP_LO            = 33
.const PL_HP_HI            = 34
.const PL_MHP_LO           = 35
.const PL_MHP_HI           = 36
.const PL_MANA             = 37
.const PL_CON_CUR          = 31
.const PL_DLEVEL           = 20
.const PL_LIGHT_RAD        = 55
.const PL_MAX_DLVL         = 56
.const PL_RESERVED         = 64
.const PL_SPELL_TYPE       = 60
eff_detect_timer:    .byte 0
eff_detect_evil_mode:.byte 0
muv_clear_detected:  .byte 0

.macro MapRead_ptr0_y() {
    lda (zp_ptr0),y
}

.macro MapWrite_ptr0_y() {
    sta (zp_ptr0),y
}

.const HSTR_EFF_POISON_END   = 40
.const HSTR_EFF_BLIND_END    = 41
.const HSTR_EFF_CONFUSE_END  = 42
.const HSTR_EFF_PARALYZE_END = 43
.const HSTR_EFF_FEAR_END     = 44
.const HSTR_TTL_DIM          = 45
.const HSTR_TTL_OUT          = 46
.const HSTR_RECALL_ARRIVE    = 47
.const HSTR_EFF_HASTE_END    = 48
.const HSTR_EFF_SLOW_END     = 49
.const HSTR_PID_CARRY        = 178
.const DEATH_POISON  = $FE
.const DEATH_STARVE  = $FF
.const SFX_HUNGER_WARN  = $08
.const SFX_HUNGER_FAINT = $09

player_data:         .fill 80, 0
inv_item_id:         .fill TOTAL_INV_SLOTS, FI_EMPTY
inv_p1:              .fill TOTAL_INV_SLOTS, 0
inv_to_hit:          .fill TOTAL_INV_SLOTS, 0
inv_to_dam:          .fill TOTAL_INV_SLOTS, 0
inv_to_ac:           .fill TOTAL_INV_SLOTS, 0
inv_flags:           .fill TOTAL_INV_SLOTS, 0
inv_ego:             .fill TOTAL_INV_SLOTS, 0
level_entry_dir:     .byte 0
current_tier:        .byte 0
tier_loaded:         .byte 0
vis_room_revealed:   .byte 0
test_map_row:        .fill 80, FLAG_OCCUPIED
map_row_lo:          .fill 48, <test_map_row
map_row_hi:          .fill 48, >test_map_row
map_row_ptr0_x:                     // as core/6502/dungeon_data.s
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    rts

tc_results: .fill 39, $ff

test_seq_next: .byte 0
test_seq_effects: .byte 0
test_seq_hunger: .byte 0
test_seq_regen: .byte 0
test_seq_light: .byte 0
test_seq_pseudo: .byte 0
test_seq_status: .byte 0
test_store_restock_calls: .byte 0
test_status_dirty_calls: .byte 0
test_huff_calls: .byte 0
test_last_huff_id: .byte 0
test_msg_calls: .byte 0
test_last_msg_lo: .byte 0
test_last_msg_hi: .byte 0
test_level_generate_calls: .byte 0
test_monster_spawn_calls: .byte 0
test_item_spawn_calls: .byte 0
test_update_visibility_calls: .byte 0
test_screen_clear_calls: .byte 0
test_viewport_update_calls: .byte 0
test_render_viewport_calls: .byte 0
test_status_draw_calls: .byte 0
test_tier_transition_calls: .byte 0
test_tier_invalidate_calls: .byte 0
test_level_change_calls: .byte 0
test_inv_remove_calls: .byte 0
test_monster_ai_calls: .byte 0
test_monster_ai_return_a: .byte 0
test_monster_ai_return_c: .byte 0
test_player_death_calls: .byte 0
test_sound_calls: .byte 0
test_last_sound: .byte $ff
test_rng_result: .byte 0
test_last_rng_bound: .byte 0

.macro PatchJump(target, replacement) {
    lda #$4c
    sta target
    lda #<replacement
    sta target + 1
    lda #>replacement
    sta target + 2
}

// player.s is not imported: VMS con_adj 0 (CON 7-16), so poison does 1 HP
// a turn here. test_effects.s covers the production con_adj cases (TRN-010).
player_con_hp_adj:
    lda #0
    rts

monster_ai_tick:
    inc test_monster_ai_calls
    lda test_monster_ai_return_c
    beq !clear+
    lda test_monster_ai_return_a
    sec
    rts
!clear:
    lda test_monster_ai_return_a
    clc
    rts

map_get_tile:
    lda map_row_lo,y
    sta zp_ptr0
    lda map_row_hi,y
    sta zp_ptr0_hi
    txa
    tay
    :MapRead_ptr0_y()
    rts

status_mark_dirty:
    inc test_status_dirty_calls
    lda test_seq_next
    sta test_seq_status
    inc test_seq_next
    rts

tramp_store_restock_all:
    inc test_store_restock_calls
    rts

tier_check_transition:
    inc test_tier_transition_calls
    rts

tier_invalidate_state:
    inc test_tier_invalidate_calls
    lda #0
    sta current_tier
    sta tier_loaded
    rts

level_change_generate_current:
    inc test_level_change_calls
    inc test_tier_transition_calls
    inc test_level_generate_calls
    inc test_monster_spawn_calls
    inc test_item_spawn_calls
    inc test_update_visibility_calls
    inc test_screen_clear_calls
    inc test_viewport_update_calls
    inc test_render_viewport_calls
    inc test_status_draw_calls
    lda #$ff
    sta zp_run_dir
    rts

level_generate:
    inc test_level_generate_calls
    rts

monster_spawn_level:
    inc test_monster_spawn_calls
    rts

item_spawn_level:
    inc test_item_spawn_calls
    rts

update_visibility:
    inc test_update_visibility_calls
    rts

monster_update_visibility_all:
    lda #0
    sta muv_clear_detected
    rts

screen_clear:
    inc test_screen_clear_calls
    rts

viewport_update:
    inc test_viewport_update_calls
    rts

render_viewport:
    inc test_render_viewport_calls
    rts

status_draw:
    inc test_status_draw_calls
    rts

huff_print_msg:
    inc test_huff_calls
    stx test_last_huff_id
    rts

msg_print_ay:                       // as core/6502/ui_messages.s: A/Y = pointer
    sta zp_ptr0
    sty zp_ptr0_hi
msg_print:
    inc test_msg_calls
    lda zp_ptr0
    sta test_last_msg_lo
    lda zp_ptr0_hi
    sta test_last_msg_hi
    rts

msg_clear:
    rts

player_death_check:
    inc test_player_death_calls
    rts

hal_sound_play:
    inc test_sound_calls
    sta test_last_sound
    rts

rng_range:
    sta test_last_rng_bound
    lda test_rng_result
    rts

inv_remove_item:
    inc test_inv_remove_calls
    lda #FI_EMPTY
    sta inv_item_id,x
    lda #0
    sta inv_p1,x
    rts

// Expose production ITR3_BLIND / ITR3_TIMID curse branches and PFLAG2_REGEN in core/6502/turn.s.
#define CORE_PLAYER_IMPORTED
#define TURN_PRODUCTION_PFLAGS2
player_curse_flags: .byte 0
player_pflags2:     .byte 0
#import "../../../../core/6502/turn.s"
#import "../../../../core/6502/scene_force.s"

// monster_ai.s is not imported (monster_ai_tick is stubbed below), so the
// test owns the aggregate scene_force_full_redraw clears.
mat_scene_dirty: .byte 0

install_turn_patches:
    :PatchJump(turn_tick_effects, test_turn_tick_effects)
    :PatchJump(turn_tick_hunger, test_turn_tick_hunger)
    :PatchJump(turn_tick_regen, test_turn_tick_regen)
    :PatchJump(turn_tick_light, test_turn_tick_light)
    :PatchJump(turn_tick_pseudo_id, test_turn_tick_pseudo_id)
    rts

restore_turn_routines:
    lda #$20
    sta turn_tick_effects
    sta turn_tick_hunger
    sta turn_tick_regen
    sta turn_tick_light
    sta turn_tick_pseudo_id
    rts

reset_state:
    lda #0
    sta test_seq_next
    sta test_seq_effects
    sta test_seq_hunger
    sta test_seq_regen
    sta test_seq_light
    sta test_seq_pseudo
    sta test_seq_status
    sta test_store_restock_calls
    sta test_status_dirty_calls
    sta test_huff_calls
    sta test_last_huff_id
    sta test_msg_calls
    sta test_last_msg_lo
    sta test_last_msg_hi
    sta test_level_generate_calls
    sta test_monster_spawn_calls
    sta test_item_spawn_calls
    sta test_update_visibility_calls
    sta test_screen_clear_calls
    sta test_viewport_update_calls
    sta test_render_viewport_calls
    sta test_status_draw_calls
    sta test_tier_transition_calls
    sta test_tier_invalidate_calls
    sta test_level_change_calls
    sta test_inv_remove_calls
    sta test_monster_ai_calls
    sta test_monster_ai_return_a
    sta test_monster_ai_return_c
    sta test_player_death_calls
    sta test_sound_calls
    sta test_rng_result
    sta test_last_rng_bound
    sta zp_turn_lo
    sta zp_turn_hi
    sta turn_scene_dirty
    sta turn_action_redraw_pending
    sta zp_eff_poison
    sta zp_eff_blind
    sta zp_eff_confuse
    sta zp_eff_paralyze
    sta eff_fear_timer
    sta eff_resist_cold_timer
    sta zp_eff_speed
    sta zp_eff_protect
    sta zp_eff_invis
    sta zp_eff_infra
    sta zp_eff_resist
    sta zp_eff_bless
    sta zp_eff_hero
    sta zp_eff_slow
    sta zp_eff_see_inv
    sta zp_eff_word_recall
    sta eff_invuln_timer
    sta eff_detect_timer
    sta player_curse_flags
    sta player_pflags2
    sta zp_disturb
    sta zp_player_mp
    sta player_data + PL_MANA
    sta zp_player_dlvl
    sta player_data + PL_DLEVEL
    sta player_data + PL_MAX_DLVL
    sta level_entry_dir
    sta current_tier
    sta zp_player_x
    sta zp_player_y
    sta vis_room_revealed
    sta light_tick_counter
    sta zp_death_source
    lda #$ff
    sta test_last_sound
    lda #$ff
    sta zp_run_dir
    ldx #TOTAL_INV_SLOTS - 1
!clr_inv:
    lda #FI_EMPTY
    sta inv_item_id,x
    lda #0
    sta inv_p1,x
    sta inv_flags,x
    sta inv_ego,x
    dex
    bpl !clr_inv-
    lda #FLAG_OCCUPIED
    ldx #79
!clr_map:
    sta test_map_row,x
    dex
    bpl !clr_map-
    rts

test_turn_tick_effects:
    lda test_seq_next
    sta test_seq_effects
    inc test_seq_next
    rts

test_turn_tick_hunger:
    lda test_seq_next
    sta test_seq_hunger
    inc test_seq_next
    rts

test_turn_tick_regen:
    lda test_seq_next
    sta test_seq_regen
    inc test_seq_next
    rts

test_turn_tick_light:
    lda test_seq_next
    sta test_seq_light
    inc test_seq_next
    rts

test_turn_tick_pseudo_id:
    lda test_seq_next
    sta test_seq_pseudo
    inc test_seq_next
    rts

test_start:
    sei
    cld
    ldx #$ff
    txs

    ldx #25
    lda #$ff
!init_results:
    sta tc_results,x
    dex
    bpl !init_results-

    // Test 2: poisoned regen suppression leaves HP/fraction unchanged.
    jsr reset_state
    lda #1
    sta zp_eff_poison
    lda #5
    sta zp_regen_frac
    lda #8
    sta zp_player_hp_lo
    sta player_data + PL_HP_LO
    lda #12
    sta zp_player_mhp_lo
    jsr turn_tick_regen
    lda zp_regen_frac
    cmp #5
    bne !t2_fail+
    lda zp_player_hp_lo
    cmp #8
    bne !t2_fail+
    lda #$01
    sta tc_results + 1
    jmp !t2_done+
!t2_fail:
    lda #$00
    sta tc_results + 1
!t2_done:

    // Test 3: starvation damages HP and sets death source.
    jsr reset_state
    lda #0
    sta zp_player_food
    sta zp_player_food_hi
    lda #5
    sta zp_player_hp_lo
    sta player_data + PL_HP_LO
    jsr turn_tick_hunger
    lda zp_player_hp_lo
    cmp #4
    bne !t3_fail+
    lda zp_death_source
    cmp #DEATH_STARVE
    bne !t3_fail+
    lda zp_hunger_state
    cmp #HUNGER_FAINT
    bne !t3_fail+
    lda test_player_death_calls
    cmp #1
    bne !t3_fail+
    lda #$01
    sta tc_results + 2
    jmp !t3_done+
!t3_fail:
    lda #$00
    sta tc_results + 2
!t3_done:

    // Test 4: light warning/depletion path emits messages; the burnt-out light
    // stays worn with no light (VMS moria.inc, Umoria playerUpdateLight).
    jsr reset_state
    ldx #EQUIP_LIGHT
    lda #ITEM_SLOT_WOODEN_TORCH
    sta inv_item_id,x
    lda #3
    sta inv_p1,x
    lda #1
    sta light_tick_counter
    lda #1
    sta zp_light_radius
    sta player_data + PL_LIGHT_RAD
    jsr turn_tick_light
    lda inv_p1 + EQUIP_LIGHT
    cmp #2
    bne !t4_fail+
    lda test_last_huff_id
    cmp #HSTR_TTL_DIM
    bne !t4_fail+
    lda #1
    sta light_tick_counter
    jsr turn_tick_light
    lda inv_p1 + EQUIP_LIGHT
    cmp #1
    bne !t4_fail+
    lda #1
    sta light_tick_counter
    jsr turn_tick_light
    lda inv_item_id + EQUIP_LIGHT
    cmp #ITEM_SLOT_WOODEN_TORCH                         // still worn
    bne !t4_fail+
    lda inv_p1 + EQUIP_LIGHT
    bne !t4_fail+
    lda zp_light_radius
    bne !t4_fail+
    lda test_inv_remove_calls
    bne !t4_fail+
    lda test_last_huff_id
    cmp #HSTR_TTL_OUT
    bne !t4_fail+
    lda #$01
    sta tc_results + 3
    jmp !t4_done+
!t4_fail:
    lda #$00
    sta tc_results + 3
!t4_done:

    // Test 5: recall from dungeon returns to town and runs orchestration tail.
    jsr reset_state
    lda #1
    sta zp_eff_word_recall
    lda #5
    sta zp_player_dlvl
    sta player_data + PL_DLEVEL
    lda #7
    sta player_data + PL_MAX_DLVL
    lda #9
    sta zp_player_x
    lda #4
    sta zp_player_y
    lda #2
    sta zp_run_dir
    jsr turn_tick_effects
    lda zp_player_dlvl
    bne !t5_fail+
    lda level_entry_dir
    cmp #1
    bne !t5_fail+
    lda test_store_restock_calls
    cmp #1
    bne !t5_fail+
    lda test_tier_transition_calls
    cmp #1
    bne !t5_fail+
    lda test_tier_invalidate_calls
    cmp #1
    bne !t5_fail+
    lda test_level_change_calls
    cmp #1
    bne !t5_fail+
    lda test_level_generate_calls
    cmp #1
    bne !t5_fail+
    lda test_monster_spawn_calls
    cmp #1
    bne !t5_fail+
    lda test_item_spawn_calls
    cmp #1
    bne !t5_fail+
    lda test_update_visibility_calls
    cmp #1
    bne !t5_fail+
    lda test_screen_clear_calls
    cmp #1
    bne !t5_fail+
    lda test_viewport_update_calls
    cmp #1
    bne !t5_fail+
    lda test_render_viewport_calls
    cmp #1
    bne !t5_fail+
    lda test_status_draw_calls
    cmp #1
    bne !t5_fail+
    lda zp_run_dir
    cmp #$ff
    bne !t5_fail+
    lda test_last_huff_id
    cmp #HSTR_RECALL_ARRIVE
    bne !t5_fail+
    lda test_map_row + 9
    and #FLAG_OCCUPIED
    bne !t5_fail+
    lda #$01
    sta tc_results + 4
    jmp !t5_done+
!t5_fail:
    lda #$00
    sta tc_results + 4
!t5_done:

    // Test 6: recall from town descends to max depth without town restock.
    jsr reset_state
    lda #1
    sta zp_eff_word_recall
    lda #0
    sta zp_player_dlvl
    lda #9
    sta player_data + PL_MAX_DLVL
    jsr turn_tick_effects
    lda zp_player_dlvl
    cmp #9
    bne !t6_fail+
    lda level_entry_dir
    bne !t6_fail+
    lda test_store_restock_calls
    bne !t6_fail+
    lda test_tier_invalidate_calls
    cmp #1
    bne !t6_fail+
    lda test_level_change_calls
    cmp #1
    bne !t6_fail+
    lda test_tier_transition_calls
    cmp #1
    bne !t6_fail+
    lda #$01
    sta tc_results + 5
    jmp !t6_done+
!t6_fail:
    lda #$00
    sta tc_results + 5
!t6_done:

    // Test 7: recall in town with no max depth fizzles cleanly.
    jsr reset_state
    lda #1
    sta zp_eff_word_recall
    lda #0
    sta zp_player_dlvl
    sta player_data + PL_MAX_DLVL
    jsr turn_tick_effects
    lda zp_player_dlvl
    bne !t7_fail+
    lda test_level_generate_calls
    bne !t7_fail+
    lda test_tier_invalidate_calls
    bne !t7_fail+
    lda test_level_change_calls
    bne !t7_fail+
    lda test_tier_transition_calls
    bne !t7_fail+
    lda test_last_huff_id
    bne !t7_fail+
    lda test_map_row
    and #FLAG_OCCUPIED
    beq !t7_fail+
    lda #$01
    sta tc_results + 6
    jmp !t7_done+
!t7_fail:
    lda #$00
    sta tc_results + 6
!t7_done:

    // Test 8: mana regen ticks every other turn normally, ignores zp_eff_slow
    // ($5B) for MP regen, and ticks 3 of every 4 turns under PFLAG2_REGEN.
    jsr reset_state
    lda #1
    sta player_data + PL_SPELL_TYPE
    lda #10
    sta zp_player_mmp
    lda #0
    sta zp_player_mp
    sta zp_turn_lo
    jsr turn_tick_effects
    lda zp_player_mp
    cmp #1
    bne !t8_fail+
    // Odd turn with zp_eff_slow=5 must not regen MP while ticking slow cleanly
    lda #5
    sta zp_eff_slow
    lda #1
    sta zp_turn_lo
    jsr turn_tick_effects
    lda zp_player_mp
    cmp #1
    bne !t8_fail+
    lda zp_eff_slow
    cmp #4
    bne !t8_fail+
    // PFLAG2_REGEN: turns 0, 1, 2 regen (+1 each); turn 3 skips
    lda #0
    sta zp_eff_slow
    lda #PFLAG2_REGEN
    sta player_pflags2
    lda #0
    sta zp_turn_lo
    jsr turn_tick_effects
    lda zp_player_mp
    cmp #2
    bne !t8_fail+
    lda #1
    sta zp_turn_lo
    jsr turn_tick_effects
    lda zp_player_mp
    cmp #3
    bne !t8_fail+
    lda #2
    sta zp_turn_lo
    jsr turn_tick_effects
    lda zp_player_mp
    cmp #4
    bne !t8_fail+
    lda #3
    sta zp_turn_lo
    jsr turn_tick_effects
    lda zp_player_mp
    cmp #4
    bne !t8_fail+
    lda #$01
    sta tc_results + 7
    jmp !t9+
!t8_fail:
    lda #$00
    sta tc_results + 7

!t9:
    // Test 9: poison damage clamps at 0 instead of wrapping to $FFFF.
    jsr reset_state
    lda #2
    sta zp_eff_poison
    lda #0
    sta zp_player_hp_lo
    sta zp_player_hp_hi
    sta player_data + PL_HP_LO
    sta player_data + PL_HP_HI
    jsr turn_tick_effects
    lda zp_player_hp_lo
    bne !t9_fail+
    lda zp_player_hp_hi
    bne !t9_fail+
    lda player_data + PL_HP_LO
    bne !t9_fail+
    lda player_data + PL_HP_HI
    bne !t9_fail+
    lda zp_death_source
    cmp #DEATH_POISON
    bne !t9_fail+
    lda test_player_death_calls
    cmp #1
    bne !t9_fail+
    lda #$01
    sta tc_results + 8
    jmp !t10+
!t9_fail:
    lda #$00
    sta tc_results + 8

!t10:
    // Test 10: starvation damage clamps at 0 instead of wrapping to $FFFF.
    jsr reset_state
    lda #0
    sta zp_player_food
    sta zp_player_food_hi
    sta zp_player_hp_lo
    sta zp_player_hp_hi
    sta player_data + PL_HP_LO
    sta player_data + PL_HP_HI
    jsr turn_tick_hunger
    lda zp_player_hp_lo
    bne !t10_fail+
    lda zp_player_hp_hi
    bne !t10_fail+
    lda player_data + PL_HP_LO
    bne !t10_fail+
    lda player_data + PL_HP_HI
    bne !t10_fail+
    lda zp_death_source
    cmp #DEATH_STARVE
    bne !t10_fail+
    lda test_player_death_calls
    cmp #1
    bne !t10_fail+
    // PFLAG2_REGEN +3 food drain saturates at 0 without starvation on drop
    lda #0
    sta test_player_death_calls
    lda #PFLAG2_REGEN
    sta player_pflags2
    lda #20
    sta zp_player_food
    lda #0
    sta zp_player_food_hi
    lda #10
    sta zp_player_hp_lo
    sta player_data + PL_HP_LO
    jsr turn_tick_hunger
    lda zp_player_food
    cmp #16
    bne !t10_fail+
    lda #2
    sta zp_player_food
    jsr turn_tick_hunger
    lda zp_player_food
    ora zp_player_food_hi
    bne !t10_fail+
    lda zp_player_hp_lo
    cmp #10
    bne !t10_fail+
    lda test_player_death_calls
    bne !t10_fail+
    lda #$01
    sta tc_results + 9
    jmp t17_test
!t10_fail:
    lda #$00
    sta tc_results + 9
    jmp t17_test

t17_test:
    // Test 17: bless/prayer expiry prints the dedicated expiry message.
    jsr reset_state
    lda #1
    sta zp_eff_bless
    jsr turn_tick_effects
    lda zp_eff_bless
    bne !t17_fail+
    lda test_msg_calls
    cmp #1
    bne !t17_fail+
    lda test_last_msg_lo
    cmp #<turn_prayer_off_msg
    bne !t17_fail+
    lda test_last_msg_hi
    cmp #>turn_prayer_off_msg
    bne !t17_fail+
    lda #$01
    sta tc_results + 16
    jmp t18_test
!t17_fail:
    lda #$00
    sta tc_results + 16
    jmp t18_test

t18_test:
    // Test 18: umoria outer pseudo-ID chance uses level-based bound on 16-turn cadence.
    jsr reset_state
    lda #1
    sta zp_player_lvl
    lda #$0f
    sta zp_turn_lo
    lda #ITEM_SLOT_MACE
    sta inv_item_id + 1
    .if (ITEM_PAGE_MACE != 0) {
        lda #ITEM_PAGE_MACE
        sta inv_ego + 1
    }
    lda #1
    sta inv_p1 + 1
    lda #1
    sta test_rng_result
    jsr turn_tick_pseudo_id
    lda inv_flags + 1
    and #IF_SENSED
    bne !t18_fail+
    lda test_last_rng_bound
    cmp #135
    bne !t18_fail+
    lda test_msg_calls
    cmp #0
    bne !t18_fail+
    lda #$01
    sta tc_results + 17
    jmp t19_test
!t18_fail:
    lda #$00
    sta tc_results + 17
    jmp t19_test

t19_test:
    // Test 19: equipped positive gear uses the exact umoria-style wording.
    jsr reset_state
    lda #40
    sta zp_player_lvl
    lda #$0f
    sta zp_turn_lo
    lda #ITEM_SLOT_MACE
    sta inv_item_id + EQUIP_WEAPON
    .if (ITEM_PAGE_MACE != 0) {
        lda #ITEM_PAGE_MACE
        sta inv_ego + EQUIP_WEAPON
    }
    lda #1
    sta inv_p1 + EQUIP_WEAPON
    lda #0
    sta test_rng_result
    jsr turn_tick_pseudo_id
    lda inv_flags + EQUIP_WEAPON
    and #IF_SENSED
    beq !t19_fail+
    lda test_huff_calls
    cmp #1
    bne !t19_fail+
    lda test_last_huff_id
    cmp #HSTR_PID_CARRY
    bne !t19_fail+
    lda test_msg_calls
    bne !t19_fail+
    lda #$01
    sta tc_results + 18
    jmp t20_test
!t19_fail:
    lda #$00
    sta tc_results + 18
    jmp t20_test

t20_test:
    // Test 20: carried positive gear uses the common carry wording and sensing path.
    jsr reset_state
    lda #1
    sta zp_player_lvl
    lda #$0f
    sta zp_turn_lo
    lda #ITEM_SLOT_MACE
    sta inv_item_id + 1
    .if (ITEM_PAGE_MACE != 0) {
        lda #ITEM_PAGE_MACE
        sta inv_ego + 1
    }
    lda #2
    sta inv_p1 + 1
    lda #0
    sta test_rng_result
    jsr turn_tick_pseudo_id
    lda inv_flags + 1
    and #IF_SENSED
    beq !t20_fail+
    lda test_huff_calls
    cmp #1
    bne !t20_fail+
    lda test_last_huff_id
    cmp #HSTR_PID_CARRY
    bne !t20_fail+
    lda test_msg_calls
    bne !t20_fail+
    lda #$01
    sta tc_results + 19
    jmp t21_test
!t20_fail:
    lda #$00
    sta tc_results + 19
    jmp t21_test

t21_test:
    // Test 21: equipped light source fuel does not pseudo-sense as magic.
    jsr reset_state
    lda #1
    sta zp_player_lvl
    lda #$0f
    sta zp_turn_lo
    lda #ITEM_SLOT_WOODEN_TORCH
    sta inv_item_id + EQUIP_LIGHT
    lda #10
    sta inv_p1 + EQUIP_LIGHT
    lda #0
    sta test_rng_result
    jsr turn_tick_pseudo_id
    lda inv_flags + EQUIP_LIGHT
    and #IF_SENSED
    bne !t21_fail+
    lda test_huff_calls
    cmp #0
    bne !t21_fail+
    lda #$01
    sta tc_results + 20
    jmp !t12+
!t21_fail:
    lda #$00
    sta tc_results + 20
    jmp !t12+

!t1_seq:
    jsr install_turn_patches

    // Test 1: turn_post_action sequencing + counter + dirty flag.
    jsr reset_state
    lda #$ff
    sta zp_turn_lo
    lda #3
    sta zp_turn_hi
    jsr turn_post_action
    lda test_seq_regen          // Regen first: the turn's starting state (TRN-009)
    cmp #0
    bne !t1_fail+
    lda test_seq_effects
    cmp #1
    bne !t1_fail+
    lda test_seq_hunger
    cmp #2
    bne !t1_fail+
    lda test_seq_light
    cmp #3
    bne !t1_fail+
    lda test_seq_pseudo
    cmp #4
    bne !t1_fail+
    lda test_monster_ai_calls
    cmp #1
    bne !t1_fail+
    lda test_seq_status
    cmp #5
    bne !t1_fail+
    lda zp_turn_lo
    bne !t1_fail+
    lda zp_turn_hi
    cmp #4
    bne !t1_fail+
    lda test_store_restock_calls
    bne !t1_fail+
    lda #$01
    sta tc_results + 0
    jmp !t11+
!t1_fail:
    lda #$00
    sta tc_results + 0
    jmp test_finish

!t11:
    // Test 11: pending redraw promotes to scene-dirty once, then clears.
    jsr reset_state
    lda #1
    sta turn_action_redraw_pending
    jsr turn_post_action
    lda turn_scene_dirty
    cmp #1
    bne !t11_fail+
    lda turn_action_redraw_pending
    bne !t11_fail+
    jsr turn_post_action
    lda turn_scene_dirty
    bne !t11_fail+
    lda turn_action_redraw_pending
    bne !t11_fail+
    lda #$01
    sta tc_results + 10
    jmp !t16+
!t11_fail:
    lda #$00
    sta tc_results + 10
    jmp !t16+

!t16:
    // Test 16: monster AI explicit dirty reports still promote turn_scene_dirty.
    jsr reset_state
    lda #1
    sta test_monster_ai_return_a
    lda #0
    sta test_monster_ai_return_c
    jsr turn_post_action
    lda test_monster_ai_calls
    cmp #1
    bne !t16_fail+
    lda turn_scene_dirty
    cmp #1
    bne !t16_fail+
    lda zp_dirty_count
    bne !t16_fail+
    lda #$01
    sta tc_results + 15
    jmp !t22+
!t16_fail:
    lda #$00
    sta tc_results + 15
    jmp !t22+

!t22:
    // Test 22: carry-only monster movement does not dirty lit rooms.
    // monster_ai_tick reports explicit dirty in A when a visible/detected tile
    // needs redraw. Carry alone only means some monster acted somewhere.
    jsr reset_state
    lda #10
    sta zp_player_x
    lda #0
    sta zp_player_y
    lda #(FLAG_VISITED | FLAG_LIT)
    sta test_map_row + 10
    lda #1
    sta test_monster_ai_return_c
    lda #0
    sta test_monster_ai_return_a
    jsr turn_post_action
    lda turn_scene_dirty
    bne !t22_fail+
    lda #$01
    sta tc_results + 21
    jmp !t23+
!t22_fail:
    lda #$00
    sta tc_results + 21
    jmp !t23+

!t23:
    // Test 23: the carry-only promotion does not fire on unlit tiles.
    jsr reset_state
    lda #10
    sta zp_player_x
    lda #0
    sta zp_player_y
    lda #0
    sta test_map_row + 10
    lda #1
    sta test_monster_ai_return_c
    lda #0
    sta test_monster_ai_return_a
    jsr turn_post_action
    lda turn_scene_dirty
    bne !t23_fail+
    lda #$01
    sta tc_results + 22
    jmp !t26+
!t23_fail:
    lda #$00
    sta tc_results + 22
    jmp !t26+

!t26:
    // Test 26: scene_force_full_redraw vetoes the cheap redraw path by
    // clearing mat_scene_dirty, and leaves no zp_dirty_count latch to
    // leak into the next turn_post_action's turn_scene_dirty (the
    // auto-run stop-logic regression).
    jsr reset_state
    lda #1
    sta mat_scene_dirty
    lda #1
    jsr scene_force_full_redraw
    lda turn_scene_dirty
    cmp #1
    bne !t26_fail+
    lda mat_scene_dirty
    bne !t26_fail+
    lda zp_dirty_count
    bne !t26_fail+
    jsr turn_post_action
    lda turn_scene_dirty
    bne !t26_fail+
    lda #$01
    sta tc_results + 25
    jmp test_finish
!t26_fail:
    lda #$00
    sta tc_results + 25
    jmp test_finish

!t27:
    // Test 27: haste timer expiry prints HSTR_EFF_HASTE_END at zero.
    jsr reset_state
    lda #1
    sta zp_eff_speed
    jsr turn_tick_effects
    lda zp_eff_speed
    bne !t27_fail+
    lda test_huff_calls
    cmp #1
    bne !t27_fail+
    lda test_last_huff_id
    cmp #HSTR_EFF_HASTE_END
    bne !t27_fail+
    lda #$01
    sta tc_results + 26
    jmp !t28+
!t27_fail:
    lda #$00
    sta tc_results + 26

!t28:
    // Test 28: slow timer (zp_eff_slow) expiry prints HSTR_EFF_SLOW_END at zero
    // without touching active haste (zp_eff_speed).
    jsr reset_state
    lda #1
    sta zp_eff_slow
    lda #4
    sta zp_eff_speed
    jsr turn_tick_effects
    lda zp_eff_slow
    bne !t28_fail+
    lda zp_eff_speed
    cmp #3
    bne !t28_fail+
    lda test_huff_calls
    cmp #1
    bne !t28_fail+
    lda test_last_huff_id
    cmp #HSTR_EFF_SLOW_END
    bne !t28_fail+
    lda #$01
    sta tc_results + 27
    jmp !t29+
!t28_fail:
    lda #$00
    sta tc_results + 27

!t29:
    // Test 29: concurrent haste + slow decay silently mid-timer and print both
    // expiry messages when expiring on the same turn.
    jsr reset_state
    lda #5
    sta zp_eff_speed
    lda #3
    sta zp_eff_slow
    jsr turn_tick_effects
    lda zp_eff_speed
    cmp #4
    bne !t29_fail+
    lda zp_eff_slow
    cmp #2
    bne !t29_fail+
    lda test_huff_calls
    bne !t29_fail+
    lda #1
    sta zp_eff_speed
    sta zp_eff_slow
    jsr turn_tick_effects
    lda zp_eff_speed
    ora zp_eff_slow
    bne !t29_fail+
    lda test_huff_calls
    cmp #2
    bne !t29_fail+
    lda test_last_huff_id
    cmp #HSTR_EFF_SLOW_END
    bne !t29_fail+
    lda #$01
    sta tc_results + 28
    jmp !t34+
!t29_fail:
    lda #$00
    sta tc_results + 28

!t34:
    // Test 34: cursed ITR3_BLIND onset (0->1) disturbs once (and is safe when
    // zp_disturb wraps $ff->$00); staying cursed (1->1) does not re-disturb.
    jsr reset_state
    lda #ITR3_BLIND
    sta player_curse_flags
    jsr turn_tick_effects
    lda zp_eff_blind
    cmp #1
    bne !t34_fail+
    lda zp_disturb
    cmp #1
    bne !t34_fail+
    // Second tick while already blind (1->1): stays 1, no re-disturb
    lda #0
    sta zp_disturb
    jsr turn_tick_effects
    lda zp_eff_blind
    cmp #1
    bne !t34_fail+
    lda zp_disturb
    bne !t34_fail+
    // Wrap-safety: zp_disturb == $ff -> $00 must still take bne !no_blind+
    lda #0
    sta zp_eff_blind
    lda #$ff
    sta zp_disturb
    jsr turn_tick_effects
    lda zp_eff_blind
    cmp #1
    bne !t34_fail+
    lda #$01
    sta tc_results + 33
    jmp !t35+
!t34_fail:
    lda #$00
    sta tc_results + 33

!t35:
    // Test 35: cursed ITR3_TIMID onset (0->1) disturbs once when not heroic;
    // staying cursed (1->1) does not re-disturb; heroism suppresses onset.
    jsr reset_state
    lda #ITR3_TIMID
    sta player_curse_flags
    lda #2
    sta zp_eff_hero             // Heroism suppresses ITR3_TIMID onset
    jsr turn_tick_effects
    lda eff_fear_timer
    bne !t35_fail+
    lda zp_disturb
    bne !t35_fail+
    // Without heroism: 0->1 triggers and disturbs
    lda #0
    sta zp_eff_hero
    jsr turn_tick_effects
    lda eff_fear_timer
    cmp #1
    bne !t35_fail+
    lda zp_disturb
    cmp #1
    bne !t35_fail+
    // Staying cursed (1->1): no re-disturb
    lda #0
    sta zp_disturb
    jsr turn_tick_effects
    lda eff_fear_timer
    cmp #1
    bne !t35_fail+
    lda zp_disturb
    bne !t35_fail+
    lda #$01
    sta tc_results + 34
    jmp !t36+
!t35_fail:
    lda #$00
    sta tc_results + 34

!t36:
    // Test 36: zp_eff_hero expiry (1->0) disturbs; mid-timer (2->1) stays quiet.
    jsr reset_state
    lda #2
    sta zp_eff_hero
    lda #50
    sta player_data + PL_MHP_LO
    sta zp_player_mhp_lo
    sta player_data + PL_HP_LO
    sta zp_player_hp_lo
    jsr turn_tick_effects       // 2 -> 1: quiet
    lda zp_eff_hero
    cmp #1
    bne !t36_fail+
    lda zp_disturb
    bne !t36_fail+
    jsr turn_tick_effects       // 1 -> 0: MHP -10 and disturbs
    lda zp_eff_hero
    bne !t36_fail+
    lda zp_disturb
    cmp #1
    bne !t36_fail+
    lda zp_player_mhp_lo
    cmp #40
    bne !t36_fail+
    lda #$01
    sta tc_results + 35
    jmp !t37+
!t36_fail:
    lda #$00
    sta tc_results + 35

!t37:
    // Test 37: eff_invuln_timer expiry (1->0) disturbs; mid-timer (2->1) quiet.
    jsr reset_state
    lda #2
    sta eff_invuln_timer
    jsr turn_tick_effects       // 2 -> 1: quiet
    lda eff_invuln_timer
    cmp #1
    bne !t37_fail+
    lda zp_disturb
    bne !t37_fail+
    jsr turn_tick_effects       // 1 -> 0: disturbs
    lda eff_invuln_timer
    bne !t37_fail+
    lda zp_disturb
    cmp #1
    bne !t37_fail+
    lda #$01
    sta tc_results + 36
    jmp !t38+
!t37_fail:
    lda #$00
    sta tc_results + 36

!t38:
    // Test 38: Word of Recall arrival (dungeon -> town) disturbs; town fizzle
    // with PL_MAX_DLVL == 0 does not disturb.
    jsr reset_state
    lda #0
    sta zp_player_dlvl
    sta player_data + PL_MAX_DLVL
    lda #1
    sta zp_eff_word_recall
    jsr turn_tick_effects       // Town fizzle
    lda zp_disturb
    bne !t38_fail+
    lda #3
    sta zp_player_dlvl
    lda #1
    sta zp_eff_word_recall
    jsr turn_tick_effects       // Dungeon -> town arrival
    lda zp_player_dlvl
    bne !t38_fail+
    lda zp_disturb
    cmp #1
    bne !t38_fail+
    lda #$01
    sta tc_results + 37
    jmp !t39+
!t38_fail:
    lda #$00
    sta tc_results + 37

!t39:
    // Test 39: benign silent timers in !tse_loop (protect, invis, infra,
    // resist, resist_cold, see_inv) and eff_detect_timer expire silently,
    // while zp_eff_slow ($5B) is skipped by !tse_loop and ticks via its own
    // handler without suppression.
    jsr reset_state
    lda #1
    sta zp_eff_protect
    sta zp_eff_invis
    sta zp_eff_infra
    sta zp_eff_resist
    sta eff_resist_cold_timer
    sta zp_eff_see_inv
    sta eff_detect_timer
    lda #5
    sta zp_eff_slow
    jsr turn_tick_effects
    lda zp_eff_protect
    ora zp_eff_invis
    ora zp_eff_infra
    ora zp_eff_resist
    ora eff_resist_cold_timer
    ora zp_eff_see_inv
    ora eff_detect_timer
    bne !t39_fail+
    lda zp_eff_slow
    cmp #4
    bne !t39_fail+
    lda zp_disturb
    bne !t39_fail+
    lda #$01
    sta tc_results + 38
    jmp !t1_seq-
!t39_fail:
    lda #$00
    sta tc_results + 38
    jmp !t1_seq-

!t12:
    // Test 12: entering HUNGRY plays the mild hunger alert once.
    jsr reset_state
    lda #HUNGER_FULL
    sta zp_hunger_state
    lda #149
    sta zp_player_food
    lda #0
    sta zp_player_food_hi
    jsr turn_tick_hunger
    lda zp_hunger_state
    cmp #HUNGER_HUNGRY
    bne !t12_fail+
    lda test_sound_calls
    cmp #1
    bne !t12_fail+
    lda test_last_sound
    cmp #SFX_HUNGER_WARN
    bne !t12_fail+
    lda #$01
    sta tc_results + 11
    jmp !t13+
!t12_fail:
    lda #$00
    sta tc_results + 11

!t13:
    // Test 13: entering WEAK plays the mild hunger alert once.
    jsr reset_state
    lda #HUNGER_HUNGRY
    sta zp_hunger_state
    lda #49
    sta zp_player_food
    lda #0
    sta zp_player_food_hi
    jsr turn_tick_hunger
    lda zp_hunger_state
    cmp #HUNGER_WEAK
    bne !t13_fail+
    lda test_sound_calls
    cmp #1
    bne !t13_fail+
    lda test_last_sound
    cmp #SFX_HUNGER_WARN
    bne !t13_fail+
    lda #$01
    sta tc_results + 12
    jmp !t14+
!t13_fail:
    lda #$00
    sta tc_results + 12
    jmp !t14+

!t14:
    // Test 14: entering FAINT plays the severe hunger alert once.
    jsr reset_state
    lda #HUNGER_WEAK
    sta zp_hunger_state
    lda #9
    sta zp_player_food
    lda #0
    sta zp_player_food_hi
    jsr turn_tick_hunger
    lda zp_hunger_state
    cmp #HUNGER_FAINT
    bne !t14_fail+
    lda test_sound_calls
    cmp #1
    bne !t14_fail+
    lda test_last_sound
    cmp #SFX_HUNGER_FAINT
    bne !t14_fail+
    lda #$01
    sta tc_results + 13
    jmp !t15+
!t14_fail:
    lda #$00
    sta tc_results + 13
    jmp !t15+

!t15:
    // Test 15: steady faint and recovery recompute do not replay alerts.
    jsr reset_state
    lda #HUNGER_FAINT
    sta zp_hunger_state
    lda #9
    sta zp_player_food
    lda #0
    sta zp_player_food_hi
    jsr turn_tick_hunger
    lda zp_hunger_state
    cmp #HUNGER_FAINT
    bne !t15_fail+
    lda test_sound_calls
    bne !t15_fail+

    lda #HUNGER_WEAK
    sta zp_hunger_state
    lda #200
    sta zp_player_food
    jsr player_update_hunger_state
    lda zp_hunger_state
    cmp #HUNGER_FULL
    bne !t15_fail+
    lda test_sound_calls
    bne !t15_fail+
    lda test_last_sound
    cmp #$ff
    bne !t15_fail+
    lda #$01
    sta tc_results + 14
    jmp !t24+
!t15_fail:
    lda #$00
    sta tc_results + 14
    jmp !t24+

!t24:
    // Test 24: production heroism expiry removes temporary HP and clamps current HP.
    jsr reset_state
    lda #1
    sta zp_eff_hero
    lda #50
    sta player_data + PL_MHP_LO
    sta zp_player_mhp_lo
    lda #0
    sta player_data + PL_MHP_HI
    sta zp_player_mhp_hi
    lda #55
    sta zp_player_hp_lo
    sta player_data + PL_HP_LO
    lda #0
    sta zp_player_hp_hi
    sta player_data + PL_HP_HI
    jsr turn_tick_effects
    lda zp_eff_hero
    bne !t24_fail+
    lda player_data + PL_MHP_LO
    cmp #40
    bne !t24_fail+
    lda zp_player_mhp_lo
    cmp #40
    bne !t24_fail+
    lda zp_player_hp_lo
    cmp #40
    bne !t24_fail+
    lda player_data + PL_HP_LO
    cmp #40
    bne !t24_fail+
    lda #$01
    sta tc_results + 23
    jmp !t25+
!t24_fail:
    lda #$00
    sta tc_results + 23
    jmp !t25+

!t25:
    // Test 25: production fear timer decrements in turn_tick_effects.
    jsr reset_state
    lda #2
    sta eff_fear_timer
    jsr turn_tick_effects
    lda eff_fear_timer
    cmp #1
    bne !t25_fail+
    lda #$01
    sta tc_results + 24
    jmp !t27-
!t25_fail:
    lda #$00
    sta tc_results + 24

// Tests 30-33 run last, whatever path reached test_finish: the auto-rest
// disturbance event (turn_rest_disturbed, TRN-014 superseding TRN-007) and its producers.
test_finish:
    // Test 30: an ordinary turn neither sets nor clears the disturbance
    // (only producers set it; auto-rest entry clears it).
    jsr reset_state
    jsr install_turn_patches
    lda #0
    sta turn_rest_disturbed
    jsr turn_post_action
    lda turn_rest_disturbed
    bne !t30_fail+
    lda #1
    sta turn_rest_disturbed
    jsr turn_post_action
    lda turn_rest_disturbed
    beq !t30_fail+
    lda #$01
    sta tc_results + 29
    jmp !t31+
!t30_fail:
    lda #$00
    sta tc_results + 29

!t31:
    // Test 31: per-turn damage (production turn_apply_one_damage, used by
    // the poison and starvation ticks) disturbs.
    jsr reset_state
    lda #0
    sta turn_rest_disturbed
    sta zp_player_hp_hi
    lda #20
    sta zp_player_hp_lo
    jsr turn_apply_one_damage
    lda turn_rest_disturbed
    beq !t31_fail+
    lda zp_player_hp_lo
    cmp #19
    bne !t31_fail+
    lda #$01
    sta tc_results + 30
    jmp !t32+
!t31_fail:
    lda #$00
    sta tc_results + 30

!t32:
    // Test 32: hunger getting worse (production turn_maybe_play_hunger_alert,
    // called by every food tick) disturbs.
    jsr reset_state
    lda #0
    sta turn_rest_disturbed
    lda #HUNGER_HUNGRY
    sta zp_hunger_state
    lda #HUNGER_FULL            // Previous state
    jsr turn_maybe_play_hunger_alert
    lda turn_rest_disturbed
    beq !t32_fail+
    lda #$01
    sta tc_results + 31
    jmp !t33+
!t32_fail:
    lda #$00
    sta tc_results + 31

!t33:
    // Test 33: unchanged or improved hunger does not disturb.
    jsr reset_state
    lda #0
    sta turn_rest_disturbed
    lda #HUNGER_FULL
    sta zp_hunger_state
    lda #HUNGER_FULL            // Unchanged
    jsr turn_maybe_play_hunger_alert
    lda #HUNGER_HUNGRY          // Improved (ate): HUNGRY -> FULL
    jsr turn_maybe_play_hunger_alert
    lda turn_rest_disturbed
    bne !t33_fail+
    lda #$01
    sta tc_results + 32
    jmp test_copy_results
!t33_fail:
    lda #$00
    sta tc_results + 32

test_copy_results:
    ldx #38
!copy:
    lda tc_results,x
    sta $0400,x
    dex
    bpl !copy-
    brk
