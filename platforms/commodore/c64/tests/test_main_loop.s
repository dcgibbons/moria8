// test_main_loop.s — Focused dispatch tests for common/game_loop.s
//
// Verifies representative command dispatch paths using a deterministic
// harness that exits through the normal CMD_QUIT path.

.pc = $0801 "BASIC Stub"
:BasicUpstart2(bootstrap)

.pc = $080E "Test Code"

.encoding "screencode_mixed"

.const DUNGEON_GEN_BUSY = 1
// turn.s binds turn_resting (HP regen's resting rate) to game_loop.s's
// auto_rest_active instead of its unit-test stand-in.
#define TURN_PRODUCTION_REST_STATE

bootstrap:
    // RAM at $A000-$BFFF and $E000-$FFFF, I/O kept ($01 = $35): the test
    // bodies run from under the KERNAL (TestBodies), so no IRQ.
    sei
    :BankOutKernal()
    jmp test_start

test_finish:
    ldx #63
!copy:
    lda tc_results,x
    sta $0400,x
    dex
    bpl !copy-
    brk

.pc = $0830 "Main"

// Symbols normally provided by the full platform main or C128 helpers.
c128_select_tier_cache_slot:
    clc
    rts

entry_main:
    rts

exit_trampoline:
    rts

game_over_prompt:
    inc test_game_over_prompt_calls
    rts

tramp_level_generate:
    rts

tramp_game_over_disk_setup:
    inc test_game_over_disk_setup_calls
    jsr tramp_disk_setup
    bcs !done+
    jsr disk_prompt_game
    lda #1
    sta disk_setup_done
    jsr tramp_game_over_prepare
    clc
!done:
    rts

tramp_game_over_disk_setup_failed:
    inc test_game_over_setup_failed_calls
    jmp disk_prompt_game

tramp_game_over_prepare:
    inc test_tramp_game_over_prepare_calls
    rts

tramp_game_over_run:
    inc test_tramp_game_over_run_calls
    rts

tramp_game_over:
    inc test_tramp_game_over_calls
    rts

tramp_winner_royal:
    inc test_winner_royal_calls
    rts

winner_apply_retirement_bonus:
    rts

wizard_reset_session_state:
    rts

wizard_level_jump_active:
    .byte 0

scroll_teleport_level_exec:
    rts

wizard_wall_walk_active:
    lda #0
    rts

disk_setup_done:
    .byte 0
save_slot_index:
    .byte $ff
save_quick_flags:
    .byte 0

cmd_wizard_entry:
    inc test_wizard_calls
    rts

save_game:
    inc test_save_game_calls
    lda save_quick_flags
    sta test_save_quick_flags_seen
    lda test_save_success
    beq !save_fail+
    sec
    rts
!save_fail:
    lda #3                      // simulate candidate slot leak before fail/decline
    sta save_slot_index
    clc
    rts

disk_prompt_save:
    lda disk_setup_done
    cmp #2
    bne !dps_count+
    dec disk_setup_done
    rts
!dps_count:
    inc test_disk_prompt_save_calls
    rts

disk_prompt_game:
    inc test_disk_prompt_game_calls
    rts

t55_probe_ok:
    clc                              // the program disk answers this time
t55_return:
    rts

ds_game_str:
    .text "INSERT PROGRAM DISK" ; .byte 0

tramp_disk_setup:
    inc test_tramp_disk_setup_calls
    lda test_disk_setup_success
    beq !tds_fail+
    lda #2
    sta disk_setup_done
    clc
    rts
!tds_fail:
    sec
    rts

delete_savefile:
    inc test_delete_savefile_calls
    rts

.label tramp_spell_list_display = test_spell_list_display
.label tramp_spell_execute_selected = test_spell_execute_selected
.label tramp_item_gain_spell = test_item_gain_spell
tramp_player_create:
    rts

tramp_ui_char_display:
    rts

tramp_ui_inv_display:
    rts

tramp_ui_inv_select_display:
    rts

tramp_ui_help_display:
    inc test_help_calls
    rts

tramp_ui_equip_display:
    rts

tramp_ui_equip_select_display:
    rts

tramp_store_init_all:
    rts

tramp_store_restock_all:
    rts

tramp_store_enter:
    inc test_store_enter_calls
    rts

.label tramp_item_read_scroll = item_read_scroll
.label tramp_item_aim_wand = item_aim_wand
.label tramp_item_use_staff = item_use_staff
.label tramp_item_refuel = item_refuel
.label tramp_ranged_fire = test_ranged_fire

// SHIFT+X spy: counts dispatches; carry set (a turn) iff test_exchange_carry
// is nonzero. item_exchange itself is not imported here.
tramp_item_exchange:
    inc test_exchange_calls
    lda test_exchange_carry
    cmp #1
    rts

tramp_throw_item:
tramp_bash_command:
tramp_player_tunnel:
    rts

// Chest routing lives in the platform main; cmd_open calls this when the
// target tile holds a chest. Spy counts chest-overlay dispatches.
tramp_chest_open:
    inc test_chest_open_calls
    clc
    rts

test_spell_list_display:
    rts

test_spell_execute_selected:
    rts

test_item_gain_spell:
    inc test_gain_calls
    rts

player_cast_spell:
    rts

player_pray:
    inc test_pray_calls
    rts

magic_recalc_mana:
    rts

magic_check_new_spells:
    rts

check_player_on_store_door:
    clc
    nop
    rts

.assert "check_player_on_store_door patch slot stays 3 bytes wide", tramp_ui_identify - check_player_on_store_door, 3

tramp_ui_identify:
    inc test_recall_ui_calls
    rts

tramp_ui_recall:
    inc test_recall_ui_calls
    rts

tramp_dig_ability:
    rts

tun_dig_ability: .byte 0

.segmentdef TestCreateOverlay [start=$D000, min=$D000, max=$DFFF]
#define PLAYER_CHARGEN_EXTERNAL
#import "../../../../core/6502/zeropage.s"
#import "../memory.s"
#define REU_DETECT_EXTERNAL      // not exercised here; frees room below MAP_BASE
#import "../../common/reu.s"
#import "../screen.s"
#import "../../../../core/6502/color.s"
#import "../config.s"
#import "../input.s"
#import "../../../../core/6502/rng.s"
#import "../../../../core/6502/math.s"
#import "../../../../core/6502/tables.s"
#import "../../../../core/6502/item_defs.s"
#import "../../../../core/6502/player.s"
#import "../../../../core/6502/ui_messages.s"
// ui_status.s and stat_display.s never run here; status_draw is patched by
// install_jump_patch (3-byte JMP slot) and status_mark_dirty is a no-op.
status_draw:
    nop
    nop
    rts
status_mark_dirty:
    rts
#import "../../../../core/6502/ui_help_clear.s"
// Modules this test never executes sit in the $D000 I/O hole so they neither
// push Default past MAP_BASE ($C000) nor overlap Test Bodies ($E700+).
.segment TestCreateOverlay
#import "../../../../core/6502/player_chargen_cold.s"
.segment Default
#import "../../../../core/6502/sound.s"
#import "../../../../core/6502/dungeon_data.s"
#import "../../../../core/6502/store_door_lookup.s"
dg_idx: .byte 0
#import "../../../../core/6502/huffman.s"
#import "../../../../core/6502/dungeon_features.s"
#import "../../../../core/6502/monster.s"
#import "../../../../core/6502/tier_manager.s"
#import "../../common/overlay.s"
// monster_ai.s never runs here (turn_post_action is patched to
// test_turn_post_action); game_loop.s reads mat_scene_dirty and turn.s
// references monster_ai_tick.
mat_scene_dirty: .byte 0
monster_ai_tick:
    jmp test_finish
#import "../../../../core/6502/recall.s"
.segment TestCreateOverlay
#import "../../../../core/6502/player_save.s"
#import "../../../../core/6502/element_resist.s"
monster_can_cast:
monster_pick_spell:
    brk
.segment Default
.macro ChestSummonsSegment() {
    .segment Default
}
.macro ChestSummonsRestoreSegment() {
    .segment Default
}
#define HAL_PLATFORM_ITEM_CAT_CUSTOM
#import "../../../../core/6502/item.s"
// Test 56 calls load_resume_game -> player_recalc_pflags_equipment on a
// Long sword and Plate Mail at STR 10 (no heavy-weapon penalty, no flags).
hal_item_cat_read_byte:
    lda #0
    rts
#import "../../../../core/6502/chest_summons.s"
.macro ChestLootSegment() {
}
.macro ChestLootRestoreSegment() {
}
#import "../../../../core/6502/chest_loot.s"
random_floor_in_room:
    lda #0
    tay
    rts
.segment TestCreateOverlay
#import "../../../../core/6502/special_rooms.s"
.segment Default
#define EGO_ARMOUR_SEGMENT_CUSTOM
.macro EgoArmourSegment() {
    .segment TestCreateOverlay
}
.macro EgoArmourRestoreSegment() {
    .segment Default
}
#define EGO_ARMOUR_DATA_SEGMENT_CUSTOM
.macro EgoArmourDataSegment() {
    .segment TestCreateOverlay
}
.macro EgoArmourDataRestoreSegment() {
    .segment Default
}
#import "../../../../core/6502/ego_items.s"
#import "../../../../core/6502/special_rooms_stubs.s"
#import "../../../../core/6502/player_items.s"
#import "../../../../core/6502/spell_data.s"
.segment TestCreateOverlay
#import "../../../../core/6502/projectile.s"
.segment Default
#import "../../../../core/6502/spell_effects.s"
#import "../dungeon_render.s"
#import "../../../../core/6502/dungeon_los.s"
#import "../../../../core/6502/player_move.s"
#import "../../../../core/6502/player_run.s"
#import "../../../../core/6502/combat.s"
#import "../../../../core/6502/scene_mat_tile.s"
#import "../../../../core/6502/scene_force.s"
#import "../../../../core/6502/scene_dirty.s"
.segment TestCreateOverlay
monster_attack_player:
mon_atk_acid_armour:
mon_atk_apply_damage:
mon_atk_apply_damage_16:
player_death_check:
    brk
mad_dmg_hi: .byte 0
.segment Default
#import "../../../../core/6502/turn.s"
#import "../../../../core/6502/generation_busy.s"
.macro ChestRouteSegment() {
}
.macro ChestRouteRestoreSegment() {
}
#define REPEAT_PREFIX_INLINE
#import "../../../../core/6502/game_loop.s"

save_welcome_str:
    .text "WELCOME BACK" ; .byte 0

tc_results: .fill 64, $ff

test_cmd_idx: .byte 0
test_cmd_len: .byte 0
test_cmd_budget: .byte 0
test_cmd_script: .fill 4, 0
test_case_idx: .byte 0

test_turn_calls: .byte 0
test_status_calls: .byte 0
test_render_local_calls: .byte 0
test_render_full_calls: .byte 0
test_viewport_calls: .byte 0
test_msg_clear_calls: .byte 0
test_msg_clear_clears_state: .byte 0
test_do_look_calls: .byte 0
test_update_visibility_calls: .byte 0
test_screen_clear_calls: .byte 0
test_screen_blank_calls: .byte 0
test_screen_unblank_calls: .byte 0
test_screen_put_string_calls: .byte 0
test_ui_safe_clear_calls: .byte 0
test_player_try_move_calls: .byte 0
test_last_move_cmd: .byte 0
test_get_dir_calls: .byte 0
test_door_open_calls: .byte 0
test_chest_open_calls: .byte 0
test_exchange_calls: .byte 0
test_exchange_carry: .byte 0   // nonzero: the stub swap takes a turn
test_read_scroll_calls: .byte 0
test_cast_spell_calls: .byte 0
test_pray_calls: .byte 0
test_gain_calls: .byte 0
test_fire_calls: .byte 0
test_item_pickup_calls: .byte 0
test_search_scan_calls: .byte 0
test_wizard_calls: .byte 0
test_save_game_calls: .byte 0
test_save_quick_flags_seen: .byte 0
test_huff_save_done_calls: .byte 0
test_winner_royal_calls: .byte 0
test_wpsb_calls: .byte 0
test_disk_prompt_save_calls: .byte 0
test_disk_prompt_game_calls: .byte 0
test_tramp_disk_setup_calls: .byte 0
test_game_over_disk_setup_calls: .byte 0
test_game_over_setup_failed_calls: .byte 0
test_tramp_game_over_prepare_calls: .byte 0
test_tramp_game_over_run_calls: .byte 0
test_tramp_game_over_calls: .byte 0
test_delete_savefile_calls: .byte 0
test_game_over_prompt_calls: .byte 0
test_quit_msg_flags: .byte 0        // zp_msg_flags when the case's quit arrived
test_quit_key_idx: .byte 0          // test_key_idx then
test_quit_msg_clear_calls: .byte 0  // test_msg_clear_calls then
test_quit_answer: .byte $59         // the next quit prompt's answer (one-shot; then Y)
test_busy_begin_calls: .byte 0
test_busy_tick_calls: .byte 0
test_busy_end_calls: .byte 0
test_tier_transition_calls: .byte 0
test_force_overlay_tier_reset: .byte 0
test_spawn_tier_seen: .byte 0
test_ui_step_count: .byte 0
test_ui_step_0: .byte 0
test_ui_step_1: .byte 0
test_ui_step_2: .byte 0
test_ui_step_3: .byte 0
test_ui_step_4: .byte 0
test_ui_step_5: .byte 0
test_recall_ui_calls: .byte 0
test_help_calls: .byte 0
test_store_enter_calls: .byte 0
test_store_door_idx: .byte $ff
test_key_idx: .byte 0
test_key_len: .byte 0
test_key_script: .fill 4, 0
test_last_string_lo: .byte 0
test_last_string_hi: .byte 0
test_identify_string_lo: .byte 0
test_identify_string_hi: .byte 0

test_move_ok: .byte 0
test_dir_ok: .byte 0
test_open_ok: .byte 0
test_read_ok: .byte 0
test_cast_ok: .byte 0
test_pickup_ok: .byte 0
test_move_relocated: .byte 0
test_move_disturbs_search: .byte 0
test_scene_dirty: .byte 0
test_trap_fires: .byte 0
test_trap_trigger_calls: .byte 0
test_turn_sets_message: .byte 0
test_turn_disturbs: .byte 0     // Turn raises zp_disturb
test_turn_heal_hp: .byte 0
test_turn_heal_mp: .byte 0
test_turn_resting: .byte 0      // turn_resting seen by any turn of the case
test_turn_resting_flag: .byte 0 // PLF_RESTING seen during any turn of the case
test_run_steps_left: .byte 0    // If nonzero, test_run_continue stops once decremented to 0
test_turn_ticks_paralysis: .byte 0  // Turn counts zp_eff_paralyze down, as turn_tick_effects does
test_any_key_held_sample: .byte 0
test_cancel_key_sample: .byte 0
test_update_clears_reveal: .byte 0
test_stairs_tile: .byte 0
test_save_success: .byte 0
test_disk_setup_success: .byte 0

.macro PatchJump(target, replacement) {
    lda #$4c
    sta target
    lda #<replacement
    sta target + 1
    lda #>replacement
    sta target + 2
}

install_jump_patch:
    :PatchJump(generation_busy_begin_api, test_generation_busy_begin_api)
    :PatchJump(generation_busy_tick_api, test_generation_busy_tick_api)
    :PatchJump(generation_busy_end_api, test_generation_busy_end_api)
    :PatchJump(input_get_command, test_input_get_command)
    :PatchJump(input_get_key, test_input_get_key)
    :PatchJump(input_wait_release, test_input_wait_release)
    :PatchJump(input_run_key_held, test_input_run_key_held)
    :PatchJump(input_run_cancel_check, test_input_run_cancel_check)
    :PatchJump(msg_clear, test_msg_clear)
    :PatchJump(turn_post_action, test_turn_post_action)
    :PatchJump(status_draw, test_status_draw)
    :PatchJump(viewport_update, test_viewport_update)
    :PatchJump(update_visibility, test_update_visibility)
    :PatchJump(render_local_area, test_render_local_area)
    :PatchJump(render_viewport, test_render_viewport)
    :PatchJump(player_try_move, test_player_try_move)
    :PatchJump(item_read_scroll, test_item_read_scroll)
    :PatchJump(player_cast_spell, test_player_cast_spell)
    :PatchJump(trap_check_at_player, test_trap_check)
    :PatchJump(trap_trigger, test_trap_trigger)
    :PatchJump(search_scan_effective_silent, test_search_scan_effective_silent)
    :PatchJump(check_player_on_store_door, test_check_store_door)
    :PatchJump(check_stairs_at_player, test_check_stairs_at_player)
    :PatchJump(run_initialize, test_run_initialize)
    :PatchJump(run_continue, test_run_continue)
    :PatchJump(run_area_affect, test_run_area_affect)
    :PatchJump(do_look, test_do_look)
    :PatchJump(get_direction_target, test_get_direction_target)
    :PatchJump(door_try_open, test_door_try_open)
    :PatchJump(item_pickup, test_item_pickup)
    :PatchJump(screen_blank, test_screen_blank)
    :PatchJump(screen_clear, test_screen_clear)
    :PatchJump(screen_clear_row, test_screen_clear_row)
    :PatchJump(screen_unblank, test_screen_unblank)
    :PatchJump(screen_put_string, test_screen_put_string)
    :PatchJump(ui_clear_full_screen_safe, test_ui_clear_full_screen_safe)
    :PatchJump(overlay_load, test_overlay_load)
    :PatchJump(tier_check_transition, test_tier_check_transition)
    :PatchJump(creature_get_name, test_creature_get_name)
    :PatchJump(monster_spawn_level, test_monster_spawn_level)
    :PatchJump(item_spawn_level, test_item_spawn_level)
    rts

restore_real_input_get_command:
    lda #$a9
    sta input_get_command
    lda #$00
    sta input_get_command + 1
    lda #$85
    sta input_get_command + 2
    rts

restore_real_player_try_move:
    lda #$a2                    // ldx #0
    sta player_try_move
    lda #$00
    sta player_try_move + 1
    lda #$8e                    // stx player_move_relocated
    sta player_try_move + 2
    rts

restore_real_trap_check:
    lda #$ad                    // lda trap_count
    sta trap_check_at_player
    lda #<trap_count
    sta trap_check_at_player + 1
    lda #>trap_count
    sta trap_check_at_player + 2
    rts

reset_state:
    lda #$59                    // Y
    sta test_quit_answer
    lda #0
    sta zp_input_cmd            // CMD_NONE: no case inherits the last case's quit
    sta test_cmd_idx
    sta test_cmd_len
    sta test_case_idx
    sta test_turn_calls
    sta test_status_calls
    sta test_render_local_calls
    sta test_render_full_calls
    sta test_viewport_calls
    sta test_msg_clear_calls
    sta test_msg_clear_clears_state
    sta test_do_look_calls
    sta test_update_visibility_calls
    sta test_screen_clear_calls
    sta test_screen_blank_calls
    sta test_screen_unblank_calls
    sta test_screen_put_string_calls
    sta test_ui_safe_clear_calls
    sta test_player_try_move_calls
    sta test_last_move_cmd
    sta test_get_dir_calls
    sta test_door_open_calls
    sta test_chest_open_calls
    sta test_exchange_calls
    sta test_exchange_carry
    sta test_read_scroll_calls
    sta test_cast_spell_calls
    sta test_pray_calls
    sta test_gain_calls
    sta test_fire_calls
    sta test_item_pickup_calls
    sta test_search_scan_calls
    sta test_wizard_calls
    sta test_save_game_calls
    sta test_save_quick_flags_seen
    sta test_huff_save_done_calls
    sta save_quick_flags
    sta test_winner_royal_calls
    sta test_wpsb_calls
    sta test_disk_prompt_save_calls
    sta test_disk_prompt_game_calls
    sta test_tramp_disk_setup_calls
    sta test_game_over_disk_setup_calls
    sta test_game_over_setup_failed_calls
    sta test_tramp_game_over_prepare_calls
    sta test_tramp_game_over_run_calls
    sta test_tramp_game_over_calls
    sta test_delete_savefile_calls
    sta test_game_over_prompt_calls
    sta test_busy_begin_calls
    sta test_busy_tick_calls
    sta test_busy_end_calls
    sta test_tier_transition_calls
    sta test_force_overlay_tier_reset
    sta test_spawn_tier_seen
    sta test_ui_step_count
    sta test_ui_step_0
    sta test_ui_step_1
    sta test_ui_step_2
    sta test_ui_step_3
    sta test_ui_step_4
    sta test_ui_step_5
    sta test_recall_ui_calls
    sta test_help_calls
    sta test_store_enter_calls
    sta test_key_idx
    sta test_key_len
    sta test_last_string_lo
    sta test_last_string_hi
    sta test_identify_string_lo
    sta test_identify_string_hi
    sta test_move_ok
    sta test_dir_ok
    sta test_open_ok
    sta test_read_ok
    sta test_cast_ok
    sta test_pickup_ok
    sta test_move_relocated
    sta test_move_disturbs_search
    sta test_scene_dirty
    sta test_trap_fires
    sta test_trap_trigger_calls
    sta test_turn_sets_message
    sta test_turn_disturbs
    sta test_turn_heal_hp
    sta test_turn_heal_mp
    sta test_turn_resting
    sta test_turn_resting_flag
    sta test_run_steps_left
    sta zp_disturb
    sta test_turn_ticks_paralysis
    sta test_any_key_held_sample
    sta test_cancel_key_sample
    sta test_update_clears_reveal
    sta test_stairs_tile
    sta test_save_success
    sta test_disk_setup_success
    sta zp_game_flags
    sta zp_msg_flags
    sta zp_eff_confuse
    sta zp_eff_paralyze
    sta vis_room_revealed
    sta msg_row1_col
    sta recall_query_sc
    sta recall_found_type
    sta recall_last_sc
    sta recall_last_idx
    lda #$ff
    sta zp_run_dir
    sta test_store_door_idx
    lda #0
    sta player_move_relocated
    sta zp_search_count
    sta disk_setup_done
    sta player_data + PL_FLAGS
    lda #$ff
    sta save_slot_index
    lda #0
    sta disk_prompt_redraw_pending
    sta auto_rest_active
    lda #10
    sta zp_player_x
    sta zp_player_y
    sta zp_view_x
    sta zp_view_y
    lda #1
    sta zp_player_dlvl
    lda #10
    sta zp_player_hp_lo
    sta zp_player_mhp_lo
    lda #0
    sta zp_player_hp_hi
    sta zp_player_mhp_hi
    lda #5
    sta zp_player_mp
    sta zp_player_mmp
    rts

run_case:
    lda #6
    sta test_cmd_budget
    // The game runs as before, the KERNAL in and IRQs on (tests 51-53 read
    // real keys through it); the test bodies under it run with both off.
    // $36, not BankInKernal's $37: BASIC would hide Main's $A000 and up.
    lda #$36
    sta $01
    cli
    jsr main_loop
    sei
    lda #$35
    sta $01
    rts

test_input_get_command:
    dec test_cmd_budget
    bne !budget_ok+
    ldx test_case_idx
    lda #$00
    sta tc_results,x
    jmp test_finish
!budget_ok:
    ldx test_cmd_idx
    cpx test_cmd_len
    bcc !script_ok+
    lda #CMD_QUIT
    jmp test_set_command
!script_ok:
    lda test_cmd_script,x
    inx
    stx test_cmd_idx
test_set_command:
    sta zp_input_cmd
    cmp #CMD_QUIT
    bne !done+
    // The case's state as its quit arrives: the quit's own Y/N prompt
    // prints a message (and may take a -more- key) after it.
    lda zp_msg_flags
    sta test_quit_msg_flags
    lda test_key_idx
    sta test_quit_key_idx
    lda test_msg_clear_calls
    sta test_quit_msg_clear_calls
    lda zp_input_cmd            // A = the command, as input_get_command returns it
!done:
    rts

test_input_get_key:
    ldx test_key_idx
    cpx test_key_len
    bcc !script_ok+
    lda zp_input_cmd            // the quit asks "Y/N": the case's answer
    cmp #CMD_QUIT
    bne !space+
    lda #$59                    // later quits (the harness's own) say Y
    ldx test_quit_answer
    sta test_quit_answer
    txa
    rts
!space:
    lda #$20
    rts

test_input_wait_release:
    lda zp_input_cmd            // the quit prompt's modal prepare empties the
    cmp #CMD_QUIT               // keyboard buffer: script keys left are typed ahead
    bne !done+
    lda test_key_len
    sta test_key_idx
!done:
    rts

test_input_run_key_held:
    lda test_any_key_held_sample
    rts

test_input_run_cancel_check:
    lda test_cancel_key_sample
    rts
!script_ok:
    lda test_key_script,x
    inx
    stx test_key_idx
    rts

test_wpsb_spy:
    inc test_wpsb_calls
    rts

test_huff_print_msg:
    cpx #HSTR_SAVE_DONE
    bne !thpm_done+
    inc test_huff_save_done_calls
!thpm_done:
    rts

test_msg_clear:
    inc test_msg_clear_calls
    lda test_msg_clear_clears_state
    beq !done+
    lda #0
    sta zp_msg_flags
!done:
    rts

test_turn_post_action:
    inc test_turn_calls
    lda test_turn_ticks_paralysis
    beq !no_paralysis_tick+
    lda zp_eff_paralyze
    beq !no_paralysis_tick+
    dec zp_eff_paralyze
!no_paralysis_tick:
    lda turn_resting
    ora test_turn_resting
    sta test_turn_resting
    lda player_data + PL_FLAGS
    and #PLF_RESTING
    ora test_turn_resting_flag
    sta test_turn_resting_flag
    lda test_turn_heal_hp
    beq !no_hp+
    inc zp_player_hp_lo
!no_hp:
    lda test_turn_heal_mp
    beq !no_mp+
    inc zp_player_mp
!no_mp:
    lda test_scene_dirty
    sta turn_scene_dirty
    lda test_turn_disturbs          // Disturbance producer this turn (never cleared per turn)
    beq !no_disturb+
    inc zp_disturb
!no_disturb:
    lda test_turn_sets_message
    beq !done+
    lda #MSG_PENDING
    sta zp_msg_flags
!done:
    rts

test_status_draw:
    inc test_status_calls
    rts

test_viewport_update:
    inc test_viewport_calls
    rts

test_update_visibility:
    inc test_update_visibility_calls
    lda test_update_clears_reveal
    beq !done+
    lda #0
    sta vis_room_revealed
!done:
    rts

test_render_local_area:
    inc test_render_local_calls
    rts

test_render_viewport:
    inc test_render_full_calls
    rts

test_player_try_move:
    sta test_last_move_cmd
    inc test_player_try_move_calls
    lda #0
    sta player_move_relocated
    lda test_move_ok
    beq !blocked+
    lda test_move_relocated
    beq !no_relocate+
    lda #1
    sta player_move_relocated
!no_relocate:
    lda test_move_disturbs_search
    beq !ok+
    jsr player_search_mode_off
!ok:
    sec
    rts
!blocked:
    clc
    rts

test_item_pickup:
    inc test_item_pickup_calls
    lda test_pickup_ok
    beq !fail+
    sec
    rts
!fail:
    clc
    rts

test_search_scan_effective_silent:
    inc test_search_scan_calls
    clc
    rts

test_trap_check:
    lda test_trap_fires
    beq !none+
    lda zp_player_x
    cmp trap_x
    bne !none+
    lda zp_player_y
    cmp trap_y
    bne !none+
    sec
    rts
!none:
    clc
    rts

test_trap_trigger:
    inc test_trap_trigger_calls
    rts

test_check_store_door:
    lda test_store_door_idx
    cmp #$ff
    beq !none+
    sec
    rts
!none:
    clc
    rts

test_check_stairs_at_player:
    lda test_stairs_tile
    lsr
    lsr
    lsr
    lsr
    rts

test_run_initialize:
    sec
    rts

test_run_continue:
    lda test_run_steps_left
    beq !trc_go+
    dec test_run_steps_left
    beq !trc_stop+
!trc_go:
    clc
    rts
!trc_stop:
    sec
    rts

test_run_area_affect:
    lda test_stairs_tile
    beq !continue+
    sec
    rts
!continue:
    clc
    rts

test_do_look:
    inc test_do_look_calls
    rts

test_get_direction_target:
    inc test_get_dir_calls
    lda test_dir_ok
    beq !bad+
    sec
    rts
!bad:
    clc
    rts

test_door_try_open:
    inc test_door_open_calls
    lda test_open_ok
    beq !fail+
    sec
    rts
!fail:
    clc
    rts

test_item_read_scroll:
    inc test_read_scroll_calls
    lda test_read_ok
    beq !fail+
    sec
    rts
!fail:
    clc
    rts

test_player_cast_spell:
    inc test_cast_spell_calls
    lda test_cast_ok
    beq !fail+
    sec
    rts
!fail:
    clc
    rts

test_ranged_fire:
    inc test_fire_calls
    clc
    rts

test_generation_busy_begin_api:
    inc test_busy_begin_calls
    jmp generation_busy_begin

test_generation_busy_tick_api:
    inc test_busy_tick_calls
    jmp generation_busy_tick

test_generation_busy_end_api:
    inc test_busy_end_calls
    jmp generation_busy_end

test_record_ui_step:
    ldx test_ui_step_count
    cpx #5
    bcs !done+
    sta test_ui_step_0,x
    inc test_ui_step_count
!done:
    rts

test_screen_blank:
    inc test_screen_blank_calls
    lda #1
    jsr test_record_ui_step
    rts

test_screen_clear:
    inc test_screen_clear_calls
    lda #2
    jsr test_record_ui_step
    rts

test_screen_clear_row:
    rts

test_screen_unblank:
    inc test_screen_unblank_calls
    lda #4
    jsr test_record_ui_step
    rts

test_screen_put_string:
    inc test_screen_put_string_calls
    lda zp_ptr0
    sta test_last_string_lo
    lda zp_ptr0_hi
    sta test_last_string_hi
    lda #3
    jsr test_record_ui_step
    rts

test_ui_clear_full_screen_safe:
    inc test_ui_safe_clear_calls
    lda #2
    jsr test_record_ui_step
    rts

test_overlay_load:
    lda test_force_overlay_tier_reset
    beq !done+
    lda #0
    sta current_tier
    sta tier_loaded
!done:
    clc
    rts

test_tier_check_transition:
    inc test_tier_transition_calls
    lda zp_player_dlvl
    beq !town+
    cmp #9
    bcc !tier1+
    cmp #16
    bcc !tier2+
    cmp #26
    bcc !tier3+
    lda #4
    bne !store+
!tier3:
    lda #3
    bne !store+
!tier2:
    lda #2
    bne !store+
!tier1:
    lda #1
!store:
    sta current_tier
    lda #1
    sta tier_loaded
    rts
!town:
    lda #0
    sta current_tier
    sta tier_loaded
    rts

test_creature_get_name:
    lda #$18
    sta creature_name_buf + 0
    lda #0
    sta creature_name_buf + 1
    lda #<creature_name_buf
    ldy #>creature_name_buf
    rts

test_monster_spawn_level:
    lda current_tier
    sta test_spawn_tier_seen
    rts

test_item_spawn_level:
    rts

main_loop_default_end:
// The test bodies, under the KERNAL: with them in Main the binary ran
// 3.5 KB into MAP_BASE ($C000-$CEFF), where the game's map writes during a
// case could overwrite test code (2026-11-07).
// A block of Default, so the PRG loads it (a segment of its own is assembled
// for its symbols only, as TestUnusedOverlay is); autostart's injection
// writes the gap's zeros to the RAM under the I/O hole and the ROMs.
.pc = $E700 "Test Bodies"
test_start:
    sei
    cld
    ldx #$ff
    txs

    ldx #47
    lda #$ff
!clr:
    sta tc_results,x
    dex
    bpl !clr-

    jsr install_jump_patch

    // Test 1: REST consumes one turn and redraws status.
    jsr reset_state
    lda #0
    sta test_case_idx
    lda #CMD_REST
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_turn_calls
    cmp #1
    bne !t1_fail+
    lda test_status_calls
    cmp #1
    bne !t1_fail+
    lda #$01
    sta tc_results + 0
    jmp !t1_done+
!t1_fail:
    lda #$00
    sta tc_results + 0
!t1_done:

    // Test 2: LOOK dispatches helper and consumes no turn.
    jsr reset_state
    lda #1
    sta test_case_idx
    lda #CMD_LOOK
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_do_look_calls
    cmp #1
    bne !t2_fail+
    lda test_turn_calls
    bne !t2_fail+
    lda #$01
    sta tc_results + 1
    jmp !t2_done+
!t2_fail:
    lda #$00
    sta tc_results + 1
!t2_done:

    // Test 3: MOVE_N routes through player_try_move and consumes a turn on success.
    jsr reset_state
    lda #2
    sta test_case_idx
    lda #1
    sta test_move_ok
    lda #CMD_MOVE_N
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_player_try_move_calls
    cmp #1
    bne !t3_fail+
    lda test_last_move_cmd
    cmp #CMD_MOVE_N
    bne !t3_fail+
    lda test_turn_calls
    cmp #1
    bne !t3_fail+
    lda test_render_local_calls
    cmp #1
    bne !t3_fail+
    lda test_status_calls
    cmp #1
    bne !t3_fail+
    lda #$01
    sta tc_results + 2
    jmp !t3_done+
!t3_fail:
    lda #$00
    sta tc_results + 2
!t3_done:

    // Test 4: OPEN with invalid direction consumes no turn and skips door handler.
    jsr reset_state
    lda #3
    sta test_case_idx
    lda #CMD_OPEN
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_get_dir_calls
    cmp #1
    bne !t4_fail+
    lda test_door_open_calls
    bne !t4_fail+
    lda test_turn_calls
    bne !t4_fail+
    lda #$01
    sta tc_results + 3
    jmp !t4_done+
!t4_fail:
    lda #$00
    sta tc_results + 3
!t4_done:

    // Test 5: forced full-redraw tail in search mode consumes the normal turn
    // plus the extra search turn, then reaches full redraw.
    jsr reset_state
    lda #4
    sta test_case_idx
    lda #PLF_SEARCHING
    sta player_data + PL_FLAGS
    lda #6
    sta test_cmd_budget
    sec
    jsr command_result_main_or_redraw_full
    lda test_turn_calls
    cmp #2
    bne !t5_fail+
    lda test_search_scan_calls
    cmp #1
    bne !t5_fail+
    lda test_update_visibility_calls
    cmp #1
    bne !t5_fail+
    lda test_viewport_calls
    cmp #1
    bne !t5_fail+
    lda test_render_full_calls
    cmp #1
    bne !t5_fail+
    lda test_status_calls
    cmp #1
    bne !t5_fail+
    lda #$01
    sta tc_results + 4
    jmp !t5_done+
!t5_fail:
    lda #$00
    sta tc_results + 4
!t5_done:

    // Test 6: READ success consumes a turn, updates visibility, and uses
    // local redraw when the scene is otherwise clean.
    jsr reset_state
    lda #5
    sta test_case_idx
    lda #1
    sta test_read_ok
    lda #CMD_READ
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_read_scroll_calls
    cmp #1
    bne !t6_fail+
    lda test_turn_calls
    cmp #1
    bne !t6_fail+
    lda test_update_visibility_calls
    cmp #1
    bne !t6_fail+
    lda test_viewport_calls
    cmp #1
    bne !t6_fail+
    lda test_render_local_calls
    cmp #1
    bne !t6_fail+
    lda test_render_full_calls
    bne !t6_fail+
    lda test_status_calls
    cmp #1
    bne !t6_fail+
    lda #$01
    sta tc_results + 5
    jmp !t6_done+
!t6_fail:
    lda #$00
    sta tc_results + 5
!t6_done:

    // Test 7: CAST no-turn preserves the current gameplay view so
    // wrong-command messages stay visible.
    jsr reset_state
    lda #6
    sta test_case_idx
    lda #CMD_CAST
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_cast_spell_calls
    cmp #1
    bne !t7_fail+
    lda test_turn_calls
    bne !t7_fail+
    lda test_screen_clear_calls
    bne !t7_fail+
    lda test_viewport_calls
    bne !t7_fail+
    lda test_render_full_calls
    bne !t7_fail+
    lda test_status_calls
    bne !t7_fail+
    lda #$01
    sta tc_results + 6
    jmp !t7_done+
!t7_fail:
    lda #$00
    sta tc_results + 6
!t7_done:

    // Test 8: REST redraws viewport when the turn changed the scene.
    jsr reset_state
    lda #7
    sta test_case_idx
    lda #1
    sta test_scene_dirty
    lda #CMD_REST
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_turn_calls
    cmp #1
    bne !t8_fail+
    lda test_viewport_calls
    cmp #1
    bne !t8_fail+
    lda test_render_full_calls
    cmp #1
    bne !t8_fail+
    lda test_status_calls
    cmp #1
    bne !t8_fail+
    lda #$01
    sta tc_results + 7
    jmp !t8_done+
!t8_fail:
    lda #$00
    sta tc_results + 7
!t8_done:

    // Test 9: MOVE with remote scene change falls back to full redraw.
    jsr reset_state
    lda #8
    sta test_case_idx
    lda #1
    sta test_move_ok
    sta test_scene_dirty
    lda #CMD_MOVE_E
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_turn_calls
    cmp #1
    bne !t9_fail+
    lda test_render_local_calls
    beq !t9_chk_full+
    jmp !t9_fail+
!t9_chk_full:
    lda test_viewport_calls
    cmp #1
    bne !t9_fail+
    lda test_render_full_calls
    cmp #1
    bne !t9_fail+
    lda test_status_calls
    cmp #1
    bne !t9_fail+
    lda #$01
    sta tc_results + 8
    jmp !t10+
!t9_fail:
    lda #$00
    sta tc_results + 8
    jmp !t10+

    // Test 10: PICKUP success consumes a turn, recomputes visibility, and uses
    // the local redraw path when the scene is otherwise clean.
!t10:
    jsr reset_state
    lda #9
    sta test_case_idx
    lda #1
    sta test_pickup_ok
    lda #CMD_PICKUP
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_item_pickup_calls
    cmp #1
    bne !t10_fail+
    lda test_turn_calls
    cmp #1
    bne !t10_fail+
    lda test_update_visibility_calls
    cmp #1
    bne !t10_fail+
    lda test_render_full_calls
    bne !t10_fail+
    lda test_viewport_calls
    cmp #1
    bne !t10_fail+
    lda test_render_local_calls
    cmp #1
    bne !t10_fail+
    lda test_status_calls
    cmp #1
    bne !t10_fail+
    lda #$01
    sta tc_results + 9
    jmp !t11+
!t10_fail:
    lda #$00
    sta tc_results + 9
    jmp !t11+

    // Test 11: READ still falls back to full redraw when a pre-update room
    // reveal is pending, even if update_visibility clears the flag.
!t11:
    jsr reset_state
    lda #10
    sta test_case_idx
    lda #1
    sta test_read_ok
    sta vis_room_revealed
    sta test_update_clears_reveal
    lda #CMD_READ
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_update_visibility_calls
    cmp #1
    bne !t11_fail+
    lda test_viewport_calls
    cmp #1
    bne !t11_fail+
    lda test_render_local_calls
    bne !t11_fail+
    lda test_render_full_calls
    cmp #1
    bne !t11_fail+
    lda test_status_calls
    cmp #1
    bne !t11_fail+
    lda #$01
    sta tc_results + 10
    jmp !t12+
!t11_fail:
    lda #$00
    sta tc_results + 10
!t12:
    jsr reset_state
    lda #11
    sta test_case_idx
    lda #TILE_STAIRS_DN
    sta test_stairs_tile
    lda #CMD_STAIRS_DN
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_busy_begin_calls
    cmp #1
    bne !t12_fail+
    lda test_busy_end_calls
    cmp #1
    bne !t12_fail+
    lda test_busy_tick_calls
    beq !t12_fail+
    lda test_render_full_calls
    cmp #1
    bne !t12_fail+
    lda test_status_calls
    cmp #1
    bne !t12_fail+
    lda #$01
    sta tc_results + 11
    jmp !t13+
!t12_fail:
    lda #$00
    sta tc_results + 11
    jmp !t13+

    // Test 13: WIZARD dispatches to the wizard entry handler and consumes no turn.
!t13:
    jsr reset_state
    lda #12
    sta test_case_idx
    lda #CMD_WIZARD
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_wizard_calls
    cmp #1
    bne !t13_fail+
    lda test_turn_calls
    bne !t13_fail+
    lda #$01
    sta tc_results + 12
    jmp !t14+
!t13_fail:
    lda #$00
    sta tc_results + 12
    jmp !t14+

    // Test 14: level_change_generate_current restores tier state after overlay
    // load invalidation, before monster spawning on deep levels, and clears
    // stale message state matching the cleared screen.
!t14:
    jsr reset_state
    lda #49
    sta zp_player_dlvl
    lda #1
    sta test_force_overlay_tier_reset
    lda #MSG_PENDING | MSG_FULL
    sta zp_msg_flags
    lda #18
    sta msg_row1_col
    jsr level_change_generate_current
    lda zp_msg_flags
    bne !t14_fail+
    lda msg_row1_col
    bne !t14_fail+
    lda test_tier_transition_calls
    cmp #1
    bne !t14_fail+
    lda test_spawn_tier_seen
    cmp #4
    bne !t14_fail+
    lda #$01
    sta tc_results + 13
    jmp !t15+
!t14_fail:
    lda #$00
    sta tc_results + 13
    jmp !t15+

    // Test 15: generation busy UI blanks before clear/draw and remains
    // visible after the frame is fully prepared.
!t15:
    jsr reset_state
    lda #14
    sta test_case_idx
    lda #COL_RED
    sta zp_text_color
    jsr generation_busy_begin
    lda test_screen_blank_calls
    cmp #1
    beq !t15_chk_clear+
    jmp !t15_fail+
!t15_chk_clear:
    lda test_ui_safe_clear_calls
    cmp #1
    beq !t15_chk_put+
    jmp !t15_fail+
!t15_chk_put:
    lda test_screen_put_string_calls
    cmp #1
    beq !t15_chk_unblank+
    jmp !t15_fail+
!t15_chk_unblank:
    lda test_screen_unblank_calls
    cmp #1
    beq !t15_chk_step0+
    jmp !t15_fail+
!t15_chk_step0:
    lda test_ui_step_0
    cmp #1
    beq !t15_chk_step1+
    jmp !t15_fail+
!t15_chk_step1:
    lda test_ui_step_1
    cmp #2
    beq !t15_chk_step2+
    jmp !t15_fail+
!t15_chk_step2:
    lda test_ui_step_2
    cmp #2
    beq !t15_chk_step3+
    jmp !t15_fail+
!t15_chk_step3:
    lda test_ui_step_3
    cmp #3
    beq !t15_chk_step4+
    jmp !t15_fail+
!t15_chk_step4:
    lda test_ui_step_4
    cmp #4
    beq !t15_chk_active+
    jmp !t15_fail+
!t15_chk_active:
    lda test_screen_clear_calls
    cmp #1
    bne !t15_fail+
    lda generation_busy_active_api
    cmp #1
    bne !t15_fail+
    jsr generation_busy_end
    lda generation_busy_active_api
    bne !t15_fail+
    lda zp_text_color
    cmp #COL_RED
    bne !t15_fail+
    lda #$01
    sta tc_results + 14
    jmp !t16+
!t15_fail:
    lda #$00
    sta tc_results + 14
    jmp !t16+

    // Test 16: search-mode toggle sets the mode bit, redraws status, and
    // consumes no turn.
!t16:
    jsr reset_state
    lda #15
    sta test_case_idx
    lda #CMD_SEARCH_MODE
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda player_data + PL_FLAGS
    and #PLF_SEARCHING
    beq !t16_fail+
    lda test_turn_calls
    bne !t16_fail+
    lda test_status_calls
    cmp #1
    bne !t16_fail+
    lda #$01
    sta tc_results + 15
    jmp !t17+
!t16_fail:
    lda #$00
    sta tc_results + 15
    jmp !t17+

    // Test 17: successful movement in search mode consumes the normal turn
    // plus the extra search turn, and runs one search scan.
!t17:
    jsr reset_state
    lda #16
    sta test_case_idx
    lda #1
    sta test_move_ok
    sta test_move_relocated
    lda #PLF_SEARCHING
    sta player_data + PL_FLAGS
    lda #CMD_MOVE_N
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_turn_calls
    cmp #2
    bne !t17_fail+
    lda test_search_scan_calls
    cmp #1
    bne !t17_fail+
    lda player_data + PL_FLAGS
    and #PLF_SEARCHING
    cmp #PLF_SEARCHING
    bne !t17_fail+
    lda #$01
    sta tc_results + 16
    jmp !t18+
!t17_fail:
    lda #$00
    sta tc_results + 16
    jmp !t18+

    // Test 18: attack-only movement disturbance clears search mode and skips
    // the extra search turn.
!t18:
    jsr reset_state
    lda #17
    sta test_case_idx
    lda #1
    sta test_move_ok
    sta test_move_disturbs_search
    lda #PLF_SEARCHING
    sta player_data + PL_FLAGS
    lda #CMD_MOVE_E
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_turn_calls
    cmp #1
    bne !t18_fail+
    lda test_search_scan_calls
    bne !t18_fail+
    lda player_data + PL_FLAGS
    and #PLF_SEARCHING
    bne !t18_fail+
    lda #$01
    sta tc_results + 17
    jmp !t19+
!t18_fail:
    lda #$00
    sta tc_results + 17
    jmp !t19+

    // Test 19: running in search mode keeps the mode active and applies the
    // same extra search-turn behavior on a one-step stop.
!t19:
    jsr reset_state
    lda #18
    sta test_case_idx
    lda #1
    sta test_move_ok
    lda #PLF_SEARCHING
    sta player_data + PL_FLAGS
    lda #TILE_STAIRS_DN
    sta test_stairs_tile
    lda #CMD_RUN_E
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_player_try_move_calls
    cmp #1
    bne !t19_fail+
    lda test_last_move_cmd
    cmp #CMD_MOVE_E
    bne !t19_fail+
    lda test_turn_calls
    cmp #2
    bne !t19_fail+
    lda test_search_scan_calls
    cmp #1
    bne !t19_fail+
    lda zp_run_dir
    cmp #$ff
    bne !t19_fail+
    lda player_data + PL_FLAGS
    and #PLF_SEARCHING
    cmp #PLF_SEARCHING
    bne !t19_fail+
    lda #$01
    sta tc_results + 18
    jmp !t20+
!t19_fail:
    lda #$00
    sta tc_results + 18

    // Test 20: load_resume_game clears transient search mode state.
!t20:
    jsr reset_state
    lda #19
    sta test_case_idx
    lda #PLF_SEARCHING
    sta player_data + PL_FLAGS
    lda #7
    sta zp_search_count
    lda #CMD_QUIT
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    lda #2
    sta test_cmd_budget
    lda #MSG_PENDING | MSG_FULL
    sta zp_msg_flags
    lda #1
    sta test_msg_clear_clears_state
    sta test_key_len
    lda #$20
    sta test_key_script
    jsr load_resume_game
    lda player_data + PL_FLAGS
    and #PLF_SEARCHING
    bne !t20_fail+
    lda zp_search_count
    bne !t20_fail+
    lda test_quit_key_idx
    bne !t20_fail+
    lda test_quit_msg_flags
    cmp #MSG_PENDING
    bne !t20_fail+
    lda #$01
    sta tc_results + 19
    jmp !t21+
!t20_fail:
    lda #$00
    sta tc_results + 19
    jmp !t21+

    // Test 21: a single CMD_SAVE performs on-demand Disk Setup and then
    // continues straight into the actual save-and-quit flow.
!t21:
    jsr reset_state
    lda #20
    sta test_case_idx
    lda #1
    sta test_disk_setup_success
    sta test_save_success
    lda #CMD_SAVE
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_tramp_disk_setup_calls
    cmp #1
    bne !t21_fail+
    lda test_disk_prompt_save_calls
    bne !t21_fail+
    lda test_save_game_calls
    cmp #1
    bne !t21_fail+
    lda test_disk_prompt_game_calls
    cmp #1
    bne !t21_fail+
    lda test_game_over_prompt_calls
    cmp #1
    bne !t21_fail+
    lda test_delete_savefile_calls
    bne !t21_fail+
    lda #$01
    sta tc_results + 20
    jmp !t22+
!t21_fail:
    lda #$00
    sta tc_results + 20
    jmp !t22+

    // Test 22: a single CMD_SAVE performs on-demand Disk Setup, then a failed
    // save returns to gameplay instead of taking the game-over path.
!t22:
    jsr reset_state
    lda #21
    sta test_case_idx
    lda #1
    sta test_disk_setup_success
    lda #CMD_SAVE
    sta test_cmd_script
    lda #CMD_MOVE_N
    sta test_cmd_script + 1
    lda #2
    sta test_cmd_len
    lda #1
    sta test_move_ok
    jsr run_case
    lda test_tramp_disk_setup_calls
    cmp #1
    bne !t22_fail+
    lda test_save_game_calls
    cmp #1
    bne !t22_fail+
    lda test_disk_prompt_save_calls
    bne !t22_fail+
    lda test_disk_prompt_game_calls
    cmp #1
    bne !t22_fail+
    lda test_player_try_move_calls
    cmp #1
    bne !t22_fail+
    lda test_game_over_prompt_calls
    cmp #1
    bne !t22_fail+
    lda test_delete_savefile_calls
    bne !t22_fail+
    lda #$01
    sta tc_results + 21
    jmp !t23+
!t22_fail:
    lda #$00
    sta tc_results + 21
    jmp !t23+

    // Test 23: returning from a modal gameplay view restores the active tier
    // before redrawing on C64.
!t23:
    jsr reset_state
    lda #22
    sta test_case_idx
    lda #0
    sta current_tier
    sta tier_loaded
    lda #10
    sta zp_player_dlvl
    lda #$20
    sta test_key_script + 0
    lda #1
    sta test_key_len
    lda #CMD_CHAR_INFO
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_tier_transition_calls
    cmp #1
    bne !t23_fail+
    lda current_tier
    cmp #2
    bne !t23_fail+
    lda test_viewport_calls
    cmp #1
    bne !t23_fail+
    lda test_render_full_calls
    cmp #1
    bne !t23_fail+
    lda test_status_calls
    cmp #1
    bne !t23_fail+
    lda #$01
    sta tc_results + 22
    jmp !t24+
!t23_fail:
    lda #$00
    sta tc_results + 22

    // Test 24: `/` identifies a symbol without recall data, tier reloads,
    // or the legacy modal recall UI.
!t24:
    jsr reset_state
    lda #23
    sta test_case_idx
    lda #0
    sta current_tier
    sta tier_loaded
    lda #10
    sta zp_player_dlvl
    lda #$50
    sta test_key_script + 0
    lda #1
    sta test_key_len
    ldx #MAX_CREATURES - 1
!t24_seed_recall:
    lda cr_display,x
    cmp #$10
    bne !t24_seed_next+
    lda #1
    sta recall_kills,x
    jmp !t24_seed_done+
!t24_seed_next:
    dex
    bpl !t24_seed_recall-
!t24_seed_done:
    lda #CMD_RECALL
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_tier_transition_calls
    beq !t24_tier_ok+
    lda #$02
    sta tc_results + 23
    jmp test_finish
!t24_tier_ok:
    lda test_recall_ui_calls
    cmp #1
    beq !t24_ui_ok+
    lda #$03
    sta tc_results + 23
    jmp test_finish
!t24_ui_ok:
    lda test_msg_clear_calls
    cmp #1
    beq !t24_clear_ok+
    lda #$04
    sta tc_results + 23
    jmp test_finish
!t24_clear_ok:
!t24_pass:
    lda #$01
    sta tc_results + 23
    jmp !t25+
!t24_fail:
    lda #$00
    sta tc_results + 23
    jmp test_finish

    // Test 25: changing dungeon levels clears detect-monsters state.
!t25:
    jsr reset_state
    lda #24
    sta test_case_idx
    lda #TILE_STAIRS_DN
    sta test_stairs_tile
    lda #7
    sta eff_detect_timer
    lda #CMD_STAIRS_DN
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    lda #MSG_PENDING | MSG_FULL
    sta zp_msg_flags
    lda #1
    sta test_msg_clear_clears_state
    sta test_key_len
    lda #$20
    sta test_key_script
    jsr run_case
    lda zp_player_dlvl
    cmp #2
    bne !t25_fail+
    lda eff_detect_timer
    bne !t25_fail+
    lda test_quit_key_idx
    bne !t25_fail+
    lda test_quit_msg_flags
    cmp #MSG_PENDING
    bne !t25_fail+
    lda #$01
    sta tc_results + 24
    jmp !t26+
!t25_fail:
    lda #$00
    sta tc_results + 24
    jmp !t26+

    // Test 26: stationary update-visibility commands snapshot the render
    // baseline before running, so local redraw does not use stale movement
    // positions.
!t26:
    jsr reset_state
    lda #25
    sta test_case_idx
    lda #1
    sta test_cast_ok
    lda #2
    sta old_player_x
    lda #3
    sta old_player_y
    lda #4
    sta old_view_x
    lda #5
    sta old_view_y
    lda #CMD_CAST
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_render_local_calls
    cmp #1
    bne !t26_fail+
    lda test_render_full_calls
    bne !t26_fail+
    lda old_player_x
    cmp zp_player_x
    bne !t26_fail+
    lda old_player_y
    cmp zp_player_y
    bne !t26_fail+
    lda old_view_x
    cmp zp_view_x
    bne !t26_fail+
    lda old_view_y
    cmp zp_view_y
    bne !t26_fail+
    lda #$01
    sta tc_results + 25
    jmp !t27+
!t26_fail:
    lda #$00
    sta tc_results + 25
    jmp !t27+

    // Test 27: a message or zp_disturb stops running after one step, while
    // render-only turn_scene_dirty triggers full redraws without stopping it.
!t27:
    jsr reset_state
    lda #26
    sta test_case_idx
    lda #1
    sta test_move_ok
    sta test_move_relocated
    sta test_turn_sets_message
    lda #CMD_RUN_N
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda zp_run_dir
    cmp #$ff
    bne !t27_fail_a+
    lda test_turn_calls
    cmp #1
    bne !t27_fail_a+
    lda test_quit_msg_clear_calls
    cmp #2
    bne !t27_fail_a+
    lda test_quit_msg_flags
    cmp #MSG_PENDING
    beq !t27_sub_b+
!t27_fail_a:
    jmp !t27_fail+
!t27_sub_b:
    // Subcase B: zp_disturb stops auto-run after one step.
    jsr reset_state
    lda #26
    sta test_case_idx
    lda #1
    sta test_move_ok
    sta test_move_relocated
    sta test_turn_disturbs
    lda #CMD_RUN_N
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda zp_run_dir
    cmp #$ff
    bne !t27_fail+
    lda test_turn_calls
    cmp #1
    bne !t27_fail+
    // Subcase C: render-only turn_scene_dirty forces full redraws without stopping run.
    jsr reset_state
    lda #26
    sta test_case_idx
    lda #1
    sta test_move_ok
    sta test_move_relocated
    sta test_scene_dirty
    lda #2
    sta test_run_steps_left
    lda #CMD_RUN_N
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda zp_run_dir
    cmp #$ff
    bne !t27_fail+
    lda test_turn_calls
    cmp #2
    bne !t27_fail+
    lda test_render_local_calls
    bne !t27_fail+
    lda test_render_full_calls
    cmp #2
    bne !t27_fail+
    lda #$01
    sta tc_results + 26
    jmp !t28+
!t27_fail:
    lda #$00
    sta tc_results + 26
    jmp !t28+

    // Test 28: starting a run clears any previously pending message so
    // the runner does not immediately stop on stale message state.
!t28:
    jsr reset_state
    lda #27
    sta test_case_idx
    lda #MSG_PENDING
    sta zp_msg_flags
    lda #1
    sta test_msg_clear_clears_state
    lda #CMD_RUN_N
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_quit_msg_clear_calls
    cmp #1
    bne !t28_fail+
    lda test_quit_msg_flags
    bne !t28_fail+
    lda #$01
    sta tc_results + 27
    jmp !t29+
!t28_fail:
    lda #$00
    sta tc_results + 27
    jmp !t29+

    // Test 29: HELP exits immediately on C64 STOP/RUN-STOP without
    // advancing to later pages.
!t29:
    jsr reset_state
    lda #28
    sta test_case_idx
    lda #CMD_HELP
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    lda #$03
    sta test_key_script + 0
    lda #1
    sta test_key_len
    jsr run_case
    lda test_help_calls
    cmp #1
    bne !t29_fail+
    lda test_viewport_calls
    cmp #1
    bne !t29_fail+
    lda test_render_full_calls
    cmp #1
    bne !t29_fail+
    lda test_status_calls
    cmp #1
    bne !t29_fail+
    lda #$01
    sta tc_results + 28
    jmp !t30+
!t29_fail:
    lda #$00
    sta tc_results + 28
    jmp !t30+

    // Test 30: real input_get_command ignores an unmapped key, then raw $66
    // from the shared input_tables.s entry dispatches to learn/gain via stub
    // (C64 input_get_key normalizes $61-$7A -> $C1-$DA before lookup; see test_input.s Test 16).
!t30:
    jsr restore_real_input_get_command
    jsr reset_state
    lda #29
    sta test_case_idx
    lda #$3b                // ';' (unmapped)
    sta test_key_script + 0
    lda #$66
    sta test_key_script + 1
    lda #$d1
    sta test_key_script + 2
    lda #3
    sta test_key_len
    jsr run_case
    lda test_gain_calls
    cmp #1
    bne !t30_fail+
    lda test_fire_calls
    bne !t30_fail+
    lda #$01
    sta tc_results + 29
    jmp !t31+
!t30_fail:
    lda #$00
    sta tc_results + 29
    jmp !t31+

    // Test 31: real input_get_command routes shifted F to fire, not learn.
!t31:
    jsr reset_state
    lda #30
    sta test_case_idx
    lda #$c6
    sta test_key_script + 0
    lda #$d1
    sta test_key_script + 1
    lda #2
    sta test_key_len
    jsr run_case
    lda test_fire_calls
    cmp #1
    bne !t31_fail+
    lda test_gain_calls
    bne !t31_fail+
    lda #$01
    sta tc_results + 30
    jmp !t32+
!t31_fail:
    lda #$00
    sta tc_results + 30
    jmp !t32+

    // Test 32: real input_get_command routes M to cast.
!t32:
    jsr reset_state
    lda #31
    sta test_case_idx
    lda #1
    sta test_cast_ok
    lda #$4d
    sta test_key_script + 0
    lda #$d1
    sta test_key_script + 1
    lda #2
    sta test_key_len
    jsr run_case
    lda test_cast_spell_calls
    cmp #1
    bne !t32_fail+
    lda #$01
    sta tc_results + 31
    jmp !t33+
!t32_fail:
    lda #$00
    sta tc_results + 31
    jmp !t33+

    // Test 33: SHIFT+J enters a revealed trap and stops after it fires.
!t33:
    jsr restore_real_player_try_move
    jsr restore_real_trap_check
    jsr reset_state
    lda #32
    sta test_case_idx

    lda #27
    sta zp_player_x
    sta player_data + PL_MAP_X
    lda #28
    sta zp_player_y
    sta player_data + PL_MAP_Y

    ldx #28
!t33_floor_loop:
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #26
    lda #TILE_WALL_H | FLAG_VISITED
    :MapWrite_ptr0_y()
    ldy #27
    lda #TILE_FLOOR | FLAG_VISITED
    :MapWrite_ptr0_y()
    ldy #28
    lda #TILE_WALL_H | FLAG_VISITED
    :MapWrite_ptr0_y()
    inx
    cpx #31
    bne !t33_floor_loop-

    ldx #31
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #26
    lda #TILE_WALL_H | FLAG_VISITED
    :MapWrite_ptr0_y()
    ldy #27
    lda #TILE_FLOOR | FLAG_VISITED
    :MapWrite_ptr0_y()
    ldy #28
    lda #TILE_WALL_H | FLAG_VISITED
    :MapWrite_ptr0_y()

    lda #1
    sta trap_count
    lda #27
    sta trap_x
    lda #31
    sta trap_y
    lda #0
    sta trap_type
    lda #1
    sta test_trap_fires

    lda #$ca                    // SHIFT+J
    sta test_key_script + 0
    lda #$d1                    // Q after run stops
    sta test_key_script + 1
    lda #2
    sta test_key_len
    jsr run_case

    lda zp_player_x
    cmp #27
    bne !t33_fail+
    lda zp_player_y
    cmp #31
    bne !t33_fail+
    lda zp_run_dir
    cmp #$ff
    bne !t33_fail+
    lda test_turn_calls
    cmp #3
    bne !t33_fail+
    lda test_trap_trigger_calls
    cmp #1
    bne !t33_fail+
    ldx #31
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #27
    :MapRead_ptr0_y()
    and #TILE_TYPE_MASK
    cmp #TILE_TRAP
    bne !t33_fail+
    lda #$01
    sta tc_results + 32
    jmp !t34+
!t33_fail:
    lda #$00
    sta tc_results + 32
    jmp !t34+

    // Test 34: CTRL+R at full recovery consumes no turn and clears search mode.
!t34:
    jsr install_jump_patch
    jsr reset_state
    lda #33
    sta test_case_idx
    lda #PLF_SEARCHING
    sta player_data + PL_FLAGS
    lda #CMD_AUTOREST
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_turn_calls
    bne !t34_fail+
    lda auto_rest_active
    bne !t34_fail+
    lda player_data + PL_FLAGS
    and #PLF_SEARCHING
    bne !t34_fail+
    lda test_status_calls
    cmp #1                      // Repaints Row 21 so Search* clears immediately.
    bne !t34_fail+
    lda #$01
    sta tc_results + 33
    jmp !t35+
!t34_fail:
    lda #$00
    sta tc_results + 33
    jmp !t35+

    // Test 35: auto-rest advances turns until HP/mana recover.
!t35:
    jsr reset_state
    lda #34
    sta test_case_idx
    lda #9
    sta zp_player_hp_lo
    lda #4
    sta zp_player_mp
    lda #1
    sta test_turn_heal_hp
    sta test_turn_heal_mp
    lda #2
    sta turn_scene_dirty        // Dirty count from the preceding command is stale.
    lda #CMD_AUTOREST
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_turn_calls
    cmp #1
    bne !t35_fail+
    lda auto_rest_active
    bne !t35_fail+
    lda test_turn_resting_flag
    cmp #PLF_RESTING
    bne !t35_fail+
    lda player_data + PL_FLAGS
    and #PLF_RESTING
    bne !t35_fail+
    lda zp_player_hp_lo
    cmp #10
    bne !t35_fail+
    lda zp_player_mp
    cmp #5
    bne !t35_fail+
    lda #$01
    sta tc_results + 34
    jmp !t36+
!t35_fail:
    lda #$00
    sta tc_results + 34
    jmp !t36+

    // Test 36: an attention message stops auto-rest after one turn.
!t36:
    jsr reset_state
    lda #35
    sta test_case_idx
    lda #9
    sta zp_player_hp_lo
    lda #1
    sta test_turn_sets_message
    lda #CMD_AUTOREST
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_turn_calls
    cmp #1
    bne !t36_fail+
    lda auto_rest_active
    bne !t36_fail+
    lda #$01
    sta tc_results + 35
    jmp !t37+
!t36_fail:
    lda #$00
    sta tc_results + 35
    jmp !t37+

    // Test 37: any held key stops active auto-rest before a turn, clears
    // PLF_RESTING, and redraws the status bar to erase "Rest*".
!t37:
    jsr reset_state
    lda #36
    sta test_case_idx
    lda #1
    sta auto_rest_active
    sta run_input_armed
    sta test_any_key_held_sample
    lda #PLF_RESTING
    sta player_data + PL_FLAGS
    lda #9
    sta zp_player_hp_lo
    jsr run_case
    lda test_turn_calls
    bne !t37_fail+
    lda auto_rest_active
    bne !t37_fail+
    lda player_data + PL_FLAGS
    and #PLF_RESTING
    bne !t37_fail+
    lda test_status_calls
    cmp #1
    bne !t37_fail+
    lda #$01
    sta tc_results + 36
    jmp !t38+
!t37_fail:
    lda #$00
    sta tc_results + 36
    jmp !t38+

    // Test 38: running onto a town store door stops and enters the store.
!t38:
    jsr reset_state
    lda #37
    sta test_case_idx
    lda #0
    sta zp_player_dlvl
    lda #1
    sta test_move_ok
    sta test_move_relocated
    lda #4
    sta test_store_door_idx
    lda #CMD_RUN_E
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_player_try_move_calls
    cmp #1
    bne !t38_fail+
    lda test_store_enter_calls
    cmp #1
    bne !t38_fail+
    lda zp_store_idx
    cmp #4
    bne !t38_fail+
    lda zp_run_dir
    cmp #$ff
    bne !t38_fail+
    lda #$01
    sta tc_results + 37
    jmp !t39+
!t38_fail:
    lda #$00
    sta tc_results + 37
    jmp !t39+

    // Test 39: Balrog kill detection uses the killed creature identity, not
    // ambient tier state that C64 overlay/string-bank traffic can invalidate.
!t39:
    jsr reset_state
    lda #0
    sta current_tier
    sta tier_loaded
    lda #CREATURE_BALROG
    sta cmb_type
    lda #100
    sta cr_level + CREATURE_BALROG
    jsr combat_note_kill
    lda zp_game_flags
    and #GAME_FLAG_WINNER
    beq !t39_fail+
    lda cmb_winner_pending
    cmp #1
    bne !t39_fail+
    lda #$01
    sta tc_results + 38
    jmp !t40+
!t39_fail:
    lda #$00
    sta tc_results + 38
    jmp !t40+

    // Test 40: first death after fresh Disk Setup prepares game-over before
    // save-media I/O, then runs the high-score/death phase exactly once.
!t40:
    jsr reset_state
    lda #1
    sta test_disk_setup_success
    lda #DEATH_TRAP_PIT
    sta zp_death_source
    jsr player_died
    lda test_game_over_disk_setup_calls
    cmp #1
    bne !t40_fail+
    lda test_tramp_disk_setup_calls
    cmp #1
    bne !t40_fail+
    lda test_tramp_game_over_prepare_calls
    cmp #1
    bne !t40_fail+
    lda test_disk_prompt_save_calls
    cmp #1
    bne !t40_fail+
    lda test_tramp_game_over_run_calls
    cmp #1
    bne !t40_fail+
    lda test_disk_prompt_game_calls
    cmp #2
    bne !t40_fail+
    lda test_game_over_prompt_calls
    cmp #1
    bne !t40_fail+
    lda #$01
    sta tc_results + 39
    jmp !t41+
!t40_fail:
    lda #$00
    sta tc_results + 39

    // Test 41: OPEN on a chest at the target tile routes to the chest
    // overlay trampoline, never reaching the door handler.
!t41:
    jsr reset_state
    lda #40
    sta test_case_idx
    lda #1
    sta test_dir_ok
    jsr item_init_floor
    lda #ITEM_SLOT_SMALL_WOODEN_CHEST
    sta fi_item_id
    lda #10
    sta fi_x
    sta df_target_x
    lda #12
    sta fi_y
    sta df_target_y
    lda #CMD_OPEN
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_chest_open_calls
    cmp #1
    bne !t41_fail+
    lda test_door_open_calls
    bne !t41_fail+
    lda test_turn_calls
    bne !t41_fail+              // Stub trampoline returns clc: no turn
    lda #$01
    sta tc_results + 40
    jmp !t42+
!t41_fail:
    lda #$00
    sta tc_results + 40

    // Test 42: OPEN on a plain (non-chest) tile stays on the door path and
    // never touches the chest overlay trampoline.
!t42:
    jsr reset_state
    lda #41
    sta test_case_idx
    lda #1
    sta test_dir_ok
    sta test_open_ok
    jsr item_init_floor
    lda #10
    sta df_target_x
    lda #12
    sta df_target_y
    lda #CMD_OPEN
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_chest_open_calls
    bne !t42_fail+
    lda test_door_open_calls
    cmp #1
    bne !t42_fail+
    lda test_turn_calls
    cmp #1
    bne !t42_fail+
    lda #$01
    sta tc_results + 41
    jmp !t43+
!t42_fail:
    lda #$00
    sta tc_results + 41
    jmp test_finish

    // Test 43: CMD_SAVE with the winner flag set is blocked: no save, no disk
    // setup, and the blocked message prints instead.
!t43:
    jsr reset_state
    :PatchJump(winner_print_save_blocked, test_wpsb_spy)
    lda #42
    sta test_case_idx
    lda #1
    sta test_disk_setup_success
    sta test_save_success
    lda zp_game_flags
    ora #GAME_FLAG_WINNER
    sta zp_game_flags
    lda #CMD_SAVE
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    // The budget-exhaust quit runs the retirement epilogue, which legitimately
    // touches the disk-prompt/setup spies; only save_game and the blocked
    // message are exclusive to the save path.
    lda test_save_game_calls
    bne !t43_fail+
    lda test_wpsb_calls
    cmp #1
    bne !t43_fail+
    lda test_game_over_prompt_calls
    cmp #1
    bne !t43_fail+
    lda #$01
    sta tc_results + 42
    jmp !t43_done+
!t43_fail:
    lda #$00
    sta tc_results + 42
!t43_done:
    lda zp_game_flags
    and #~GAME_FLAG_WINNER & $ff
    sta zp_game_flags

    // Test 44: CMD_QUIT with the winner flag routes through retirement (royal
    // overlay) instead of the ordinary quit path.
!t44:
    jsr reset_state
    lda #43
    sta test_case_idx
    lda zp_game_flags
    ora #GAME_FLAG_WINNER
    sta zp_game_flags
    lda #CMD_QUIT
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_winner_royal_calls
    cmp #1
    bne !t44_fail+
    lda test_game_over_prompt_calls
    cmp #1
    bne !t44_fail+
    lda #$01
    sta tc_results + 43
    jmp !t44_done+
!t44_fail:
    lda #$00
    sta tc_results + 43
!t44_done:
    lda zp_game_flags
    and #~GAME_FLAG_WINNER & $ff
    sta zp_game_flags

    // Test 45: a rest turn that reports damage or worsening hunger
    // (turn_rest_disturbed) stops auto-rest after that turn. VMS Moria
    // take_hit calls rest_off; hunger alerts interrupt resting (TRN-007).
    jsr reset_state
    lda #44
    sta test_case_idx
    lda #8
    sta zp_player_hp_lo
    lda #1
    sta test_turn_heal_hp
    sta test_turn_disturbs
    lda #CMD_AUTOREST
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_turn_calls
    cmp #1
    bne !t45_fail+
    lda auto_rest_active
    bne !t45_fail+
    lda test_turn_resting_flag
    cmp #PLF_RESTING
    bne !t45_fail+
    lda player_data + PL_FLAGS
    and #PLF_RESTING
    bne !t45_fail+
    lda test_status_calls
    cmp #2                      // 1 for the rest turn + 1 on !auto_rest_stop
    bne !t45_fail+
    lda #$01
    sta tc_results + 44
    jmp !t46+
!t45_fail:
    lda #$00
    sta tc_results + 44

    // Test 46: a disturbance left over from before CTRL+R is stale: auto-rest
    // entry clears it, and resting continues until recovered.
!t46:
    jsr reset_state
    lda #45
    sta test_case_idx
    lda #8
    sta zp_player_hp_lo
    lda #1
    sta test_turn_heal_hp
    sta turn_rest_disturbed     // Stale, from the preceding command
    lda #CMD_AUTOREST
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_turn_calls
    cmp #2
    bne !t46_fail+
    lda auto_rest_active
    bne !t46_fail+
    lda zp_player_hp_lo
    cmp #10
    bne !t46_fail+
    lda #$01
    sta tc_results + 45
    jmp !t47+
!t46_fail:
    lda #$00
    sta tc_results + 45

    // Test 47: HP regeneration's resting rate (turn_tick_regen reads
    // turn_resting, TRN-009) follows the real auto-rest flag: set on the
    // turns CTRL+R rests, clear on an ordinary '.' rest turn.
!t47:
    jsr reset_state
    lda #46
    sta test_case_idx
    lda #8
    sta zp_player_hp_lo
    lda #1
    sta test_turn_heal_hp
    lda #CMD_AUTOREST
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_turn_calls
    beq !t47_fail+
    lda test_turn_resting
    beq !t47_fail+
    jsr reset_state
    lda #46
    sta test_case_idx
    lda #CMD_REST
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_turn_calls
    cmp #1
    bne !t47_fail+
    lda test_turn_resting
    bne !t47_fail+
    lda #$01
    sta tc_results + 46
    jmp !t48+
!t47_fail:
    lda #$00
    sta tc_results + 46

    // Test 48: the last paralyzed turn hands the player a command before
    // the monsters act (VMS moria.inc / Umoria playDungeon order, TRN-011).
    // Paralysis 2: one paralyzed turn (2 -> 1), then the counter runs out at
    // the start of the next turn and the scripted REST is read and played:
    // 2 turns. The old order spent a second paralyzed turn (3 turns).
    // The paralyzed turn ends as any turn does, the view updated and the map
    // redrawn (TURN_RENDER_CONTRACT: teleport invalidates the scene at once):
    // a monster's Teleport To moved the player there, and
    // with the status line alone the map kept the old '@' until the next
    // command (C64 Balrog playtest, 2026-11-07). So two view updates.
!t48:
    jsr reset_state
    lda #47
    sta test_case_idx
    lda #1
    sta test_turn_ticks_paralysis
    lda #2
    sta zp_eff_paralyze
    lda #CMD_REST
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda zp_eff_paralyze
    bne !t48_fail+
    lda test_turn_calls
    cmp #2
    bne !t48_fail+
    lda test_viewport_calls
    cmp #2                          // the paralyzed turn's, then the REST's
    bne !t48_fail+
    lda #$01
    sta tc_results + 47
    jmp !t49+
!t48_fail:
    lda #$00
    sta zp_eff_paralyze
    sta tc_results + 47

    // Test 49: only a move onto the square springs its trap (VMS moria.inc
    // move_char: carry -> hit_trap in the moved branch; the attack branch
    // calls py_attack alone). Real trap_check_at_player with a trap under
    // the player: a melee turn (move succeeds, no relocation) must not
    // trigger it; a relocating move onto it triggers it once.
!t49:
    jsr reset_state
    lda #48
    sta test_case_idx
    jsr restore_real_trap_check
    jsr t49_trap_under_player
    lda #1
    sta test_move_ok
    lda #CMD_MOVE_N
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_turn_calls
    cmp #1
    bne !t49_fail+
    lda test_trap_trigger_calls
    bne !t49_fail+
    jsr reset_state
    lda #48
    sta test_case_idx
    jsr t49_trap_under_player
    lda #1
    sta test_move_ok
    sta test_move_relocated
    lda #CMD_MOVE_N
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_trap_trigger_calls
    cmp #1
    bne !t49_fail+
    lda #0
    sta trap_count
    lda #$01
    sta tc_results + 48
    jmp !t50+
!t49_fail:
    lda #0
    sta trap_count
    lda #$00
    sta tc_results + 48
    jmp !t50+

    // Test 50: SHIFT+Q answered N plays on: a typed-ahead Y is flushed, the
    // N is read, no turn passes, the question leaves the message line, and
    // only the harness's own quit afterwards reaches game_over_prompt.
!t50:
    jsr reset_state
    lda #49
    sta test_case_idx
    lda #CMD_QUIT
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    lda #$59                    // Y, typed ahead of the prompt
    sta test_key_script
    lda #$4e                    // N, the answer
    sta test_quit_answer
    lda #1
    sta test_key_len
    sta test_msg_clear_clears_state
    jsr run_case
    lda test_quit_answer        // the N was read (then the harness's Y)
    cmp #$59
    bne !t50_fail+
    lda test_turn_calls
    bne !t50_fail+
    lda test_game_over_prompt_calls
    cmp #1
    bne !t50_fail+
    lda test_quit_msg_flags     // as the harness's quit arrived, after the N
    bne !t50_fail+
    lda #$01
    sta tc_results + 49
    jmp !t51+
!t50_fail:
    lda #$00
    sta tc_results + 49
    jmp !t51+

    // Test 51: real input_get_command maps SHIFT+X ($D8) to CMD_EXCHANGE;
    // a swap (carry set) consumes one turn and Look is not run.
!t51:
    jsr restore_real_input_get_command  // tests 51-53 type real keys
    jsr reset_state
    lda #50
    sta test_case_idx
    lda #1
    sta test_exchange_carry
    lda #$d8
    sta test_key_script + 0
    lda #$d1
    sta test_key_script + 1
    lda #2
    sta test_key_len
    jsr run_case
    lda test_exchange_calls
    cmp #1
    bne !t51_fail+
    lda test_turn_calls
    cmp #1
    bne !t51_fail+
    lda test_do_look_calls
    bne !t51_fail+
    lda #$01
    sta tc_results + 50
    jmp !t52+
!t51_fail:
    lda #$00
    sta tc_results + 50
    jmp !t52+

    // Test 52: plain X ($58) is still Look; a refused exchange (carry
    // clear) consumes no turn.
!t52:
    jsr reset_state
    lda #51
    sta test_case_idx
    lda #$58
    sta test_key_script + 0
    lda #$d8
    sta test_key_script + 1
    lda #$d1
    sta test_key_script + 2
    lda #3
    sta test_key_len
    jsr run_case
    lda test_do_look_calls
    cmp #1
    bne !t52_fail+
    lda test_exchange_calls
    cmp #1
    bne !t52_fail+
    lda test_turn_calls
    bne !t52_fail+
    lda #$01
    sta tc_results + 51
    jmp !t53+
!t52_fail:
    lda #$00
    sta tc_results + 51
    jmp !t53+

    // Test 53: a swap in search mode consumes two turns (TRN-002).
!t53:
    jsr reset_state
    lda #52
    sta test_case_idx
    lda #1
    sta test_exchange_carry
    lda #PLF_SEARCHING
    sta player_data + PL_FLAGS
    lda #$d8
    sta test_key_script + 0
    lda #$d1
    sta test_key_script + 1
    lda #2
    sta test_key_len
    jsr run_case
    lda test_exchange_calls
    cmp #1
    bne !t53_fail+
    lda test_turn_calls
    cmp #2
    bne !t53_fail+
    lda #$01
    sta tc_results + 52
    jmp !t54+
!t53_fail:
    lda #$00
    sta tc_results + 52

    // Test 54: a disk prompt since the last pass (asset_load_ask_for_disk
    // sets disk_prompt_redraw_pending) rebuilds the gameplay view before
    // the next command is read, and the flag is cleared: that redraw, then
    // the REST's own view update. A Plus/4 playtest level-up's failed load
    // left "Insert program disk" over the map (2026-11-07).
!t54:
    jsr install_jump_patch           // scripted commands again after 51-53's real keys
    jsr reset_state
    lda #53
    sta test_case_idx
    lda #1
    sta disk_prompt_redraw_pending
    lda #CMD_REST
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda disk_prompt_redraw_pending
    bne !t54_fail+
    lda test_viewport_calls
    cmp #2
    bne !t54_fail+
    lda #$01
    sta tc_results + 53
    jmp !t55+
!t54_fail:
    lda #0
    sta disk_prompt_redraw_pending
    sta tc_results + 53

    // Test 55: the program-media prompt (disk_prompt_game_required_error)
    // clears the screen, so it owes the next pass a redraw too: a Plus/4
    // look's probe failed, a key brought the disk back and the game played
    // on under "Insert program disk" (build queue, 2026-11-09).
!t55:
    lda #0
    sta disk_prompt_redraw_pending
#if PLATFORM_REQUIRES_MEDIA_PROBE
    :PatchJump(hal_storage_require_program_media, t55_probe_ok)
    :PatchJump(hal_storage_init_selected_drive, t55_return)
#else
    :PatchJump(disk_prompt_game, t55_probe_ok)
#endif
    :PatchJump(input_get_modal_dismiss_key, t55_return)
    jsr disk_prompt_game_required_error
    lda disk_prompt_redraw_pending
    beq !t55_fail+
    lda #$01
    .byte $2c
!t55_fail:
    lda #$00
    sta tc_results + 54
    lda #$ee                    // restore `inc test_disk_prompt_game_calls`
    sta disk_prompt_game
    lda #<test_disk_prompt_game_calls
    sta disk_prompt_game + 1
    lda #>test_disk_prompt_game_calls
    sta disk_prompt_game + 2

    // Test 56: a loaded game gets its weapon's to-hit back and the AC the
    // monsters and status line read (zp_player_ac) from the worn armour:
    // neither is saved, and the load rebuilt to-hit from stats alone and
    // left zp_player_ac at the saved value. All stats 10 (no stat bonus),
    // a Long sword (+5,+0) and Plate Mail [25,+0] (VMS): to-hit 5, AC 25.
!t56:
    jsr reset_state
    lda #55
    sta test_case_idx
    ldx #STAT_COUNT - 1
    lda #10
!t56_stats:
    sta player_data + PL_STR_BASE,x
    dex
    bpl !t56_stats-
    jsr item_init_inventory
    lda #ITEM_SLOT_LONG_SWORD                          // Long sword (+5,+0)
    sta inv_item_id + EQUIP_WEAPON
    .if (ITEM_PAGE_LONG_SWORD != 0) {
        lda #ITEM_PAGE_LONG_SWORD
        sta inv_ego + EQUIP_WEAPON
    }
    lda #5
    sta inv_to_hit + EQUIP_WEAPON
    lda #ITEM_SLOT_PLATE_MAIL
    sta inv_item_id + EQUIP_BODY
    lda #$77                        // stale, as saved
    sta player_data + PL_TOHIT
    sta zp_player_ac
    lda #CMD_QUIT
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    lda #2
    sta test_cmd_budget
    lda #1
    sta test_key_len
    lda #$20
    sta test_key_script
    jsr load_resume_game
    lda player_data + PL_TOHIT
    cmp #5
    bne !t56_fail+
    lda zp_player_ac
    cmp #25
    bne !t56_fail+
    lda #$01
    sta tc_results + 55
    jmp !t57+
!t56_fail:
    lda #0
    sta tc_results + 55

    // Test 57: render-only turn_scene_dirty triggers full redraws during
    // auto-rest without stopping it; PLF_RESTING stays set while resting and
    // is cleared with status_draw on recovery stop (TRN-014).
!t57:
    jsr reset_state
    lda #56
    sta test_case_idx
    lda #8
    sta zp_player_hp_lo
    lda #1
    sta test_turn_heal_hp
    sta test_scene_dirty
    lda #CMD_AUTOREST
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_turn_calls
    cmp #2
    bne !t57_fail+
    lda test_render_full_calls
    cmp #2
    bne !t57_fail+
    lda auto_rest_active
    bne !t57_fail+
    lda test_turn_resting_flag
    cmp #PLF_RESTING
    bne !t57_fail+
    lda player_data + PL_FLAGS
    and #PLF_RESTING
    bne !t57_fail+
    lda test_status_calls
    cmp #3                      // 2 rest turns + 1 on !auto_rest_stop
    bne !t57_fail+
    lda #$01
    sta tc_results + 56
    jmp !t58+
!t57_fail:
    lda #$00
    sta tc_results + 56

    // Test 58: stale zp_disturb from before CMD_RUN_* is discarded at the top
    // of run_step so auto-run continues across steps until stopped (TRN-014).
!t58:
    jsr reset_state
    lda #57
    sta test_case_idx
    lda #1
    sta zp_disturb              // Stale disturbance from prior turn
    sta test_move_ok
    sta test_move_relocated
    lda #2
    sta test_run_steps_left
    lda #CMD_RUN_N
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda zp_run_dir
    cmp #$ff
    bne !t58_fail+
    lda test_turn_calls
    cmp #2
    bne !t58_fail+
    lda #$01
    sta tc_results + 57
    jmp !t59+
!t58_fail:
    lda #$00
    sta tc_results + 57

    // Test 59: game_new_start clears stale $40-$4f / zp_dirty_count /
    // zp_disturb / PLF_RESTING; load_resume_game clears zp_disturb /
    // PLF_RESTING while preserving saved turn counter and PLF_MALE.
!t59:
    jsr reset_state
    lda #58
    sta test_case_idx
    lda #5
    sta zp_disturb
    lda #$cf
    sta zp_turn_lo
    lda #$a8
    sta zp_turn_hi
    lda #$02
    sta zp_hunger_state
    lda #$01
    sta zp_confuse_melee
    lda #$03
    sta zp_dirty_count
    lda #(PLF_MALE | PLF_RESTING)
    sta player_data + PL_FLAGS
    lda #CMD_QUIT
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    lda #2
    sta test_cmd_budget
    lda #1
    sta test_key_len
    lda #$20
    sta test_key_script
    jsr game_new_start
    lda zp_disturb
    ora zp_turn_lo
    ora zp_turn_hi
    ora zp_hunger_state
    ora zp_confuse_melee
    ora zp_dirty_count
    bne !t59_fail+
    lda player_data + PL_FLAGS
    cmp #PLF_MALE
    bne !t59_fail+
    jsr reset_state
    lda #58
    sta test_case_idx
    lda #3
    sta zp_disturb
    lda #$34
    sta zp_turn_lo
    lda #$12
    sta zp_turn_hi
    lda #(PLF_MALE | PLF_RESTING)
    sta player_data + PL_FLAGS
    lda #CMD_QUIT
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    lda #2
    sta test_cmd_budget
    lda #1
    sta test_key_len
    lda #$20
    sta test_key_script
    jsr load_resume_game
    lda zp_disturb
    bne !t59_fail+
    lda zp_turn_lo
    cmp #$34
    bne !t59_fail+
    lda zp_turn_hi
    cmp #$12
    bne !t59_fail+
    lda player_data + PL_FLAGS
    cmp #PLF_MALE
    bne !t59_fail+
    lda #$01
    .byte $2c
!t59_fail:
    lda #$00
    sta tc_results + 58

    // Test 60: first-time CMD_QUICKSAVE (save_slot_index == $ff) marks screen
    // dirty, redraws gameplay view, prints HSTR_SAVE_DONE, clears flags, and
    // resumes gameplay in 0 turns before the next command.
!t60:
    jsr reset_state
    :PatchJump(huff_print_msg, test_huff_print_msg)
    lda #59
    sta test_case_idx
    lda #1
    sta disk_setup_done
    sta test_save_success
    sta test_move_ok
    lda #CMD_QUICKSAVE
    sta test_cmd_script
    lda #CMD_MOVE_N
    sta test_cmd_script + 1
    lda #2
    sta test_cmd_len
    jsr run_case
    lda test_save_game_calls
    cmp #1
    bne !t60_fail+
    lda test_save_quick_flags_seen
    cmp #(SAVE_QFLAG_QUICK | SAVE_QFLAG_SCREEN_DIRTY)
    bne !t60_fail+
    lda save_quick_flags
    bne !t60_fail+
    lda test_ui_safe_clear_calls
    cmp #2                      // 1 pre-save clear + 1 in ui_view_redraw_gameplay_view
    bne !t60_fail+
    lda test_viewport_calls
    cmp #2                      // 1 from ui_view_redraw_gameplay_view + 1 from CMD_MOVE_N
    bne !t60_fail+
    lda test_huff_save_done_calls
    cmp #1
    bne !t60_fail+
    lda test_turn_calls
    cmp #1                      // CMD_QUICKSAVE took 0 turns; CMD_MOVE_N took 1 turn
    bne !t60_fail+
    lda test_player_try_move_calls
    cmp #1
    bne !t60_fail+
    lda test_game_over_prompt_calls
    cmp #1                      // only trailing auto-CMD_QUIT exited
    bne !t60_fail+
    lda #$01
    .byte $2c
!t60_fail:
    lda #$00
    sta tc_results + 59

    // Test 61: repeat CMD_QUICKSAVE (save_slot_index = 2) uses SAVE_QFLAG_FAST,
    // skips full-screen clear/redraw, refreshes status + HSTR_SAVE_DONE in place,
    // and resumes gameplay in 0 turns.
!t61:
    jsr reset_state
    lda #60
    sta test_case_idx
    lda #1
    sta disk_setup_done
    sta test_save_success
    lda #2
    sta save_slot_index
    lda #CMD_QUICKSAVE
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_save_game_calls
    cmp #1
    bne !t61_fail+
    lda test_save_quick_flags_seen
    cmp #(SAVE_QFLAG_QUICK | SAVE_QFLAG_FAST)
    bne !t61_fail+
    lda save_quick_flags
    bne !t61_fail+
    lda test_ui_safe_clear_calls
    bne !t61_fail+
    lda test_viewport_calls
    bne !t61_fail+
    lda test_status_calls
    cmp #1
    bne !t61_fail+
    lda test_huff_save_done_calls
    cmp #1
    bne !t61_fail+
    lda test_turn_calls
    bne !t61_fail+
    lda #$01
    .byte $2c
!t61_fail:
    lda #$00
    sta tc_results + 60

    // Test 62: failed/cancelled CMD_QUICKSAVE clears flags and continues gameplay
    // without printing HSTR_SAVE_DONE.
!t62:
    jsr reset_state
    lda #61
    sta test_case_idx
    lda #1
    sta disk_setup_done
    sta test_move_ok
    lda #2
    sta save_slot_index
    lda #CMD_QUICKSAVE
    sta test_cmd_script
    lda #CMD_MOVE_N
    sta test_cmd_script + 1
    lda #2
    sta test_cmd_len
    jsr run_case
    lda test_save_game_calls
    cmp #1
    bne !t62_fail+
    lda save_quick_flags
    bne !t62_fail+
    lda test_huff_save_done_calls
    bne !t62_fail+
    lda save_slot_index
    cmp #2
    bne !t62_fail+
    lda test_player_try_move_calls
    cmp #1
    bne !t62_fail+
    lda #$01
    .byte $2c
!t62_fail:
    lda #$00
    sta tc_results + 61

    // Test 63: CMD_QUICKSAVE with GAME_FLAG_WINNER is blocked without calling save_game.
!t63:
    jsr reset_state
    :PatchJump(winner_print_save_blocked, test_wpsb_spy)
    lda #62
    sta test_case_idx
    lda #1
    sta disk_setup_done
    sta test_save_success
    lda zp_game_flags
    ora #GAME_FLAG_WINNER
    sta zp_game_flags
    lda #CMD_QUICKSAVE
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_save_game_calls
    bne !t63_fail+
    lda test_wpsb_calls
    cmp #1
    bne !t63_fail+
    lda save_quick_flags
    bne !t63_fail+
    lda #$01
    .byte $2c
!t63_fail:
    lda #$00
    sta tc_results + 62
    lda zp_game_flags
    and #~GAME_FLAG_WINNER & $ff
    sta zp_game_flags

    // Test 64: CMD_SAVE (CTRL+X) with an active slot still clears screen, runs
    // non-quick save, omits game_loop HSTR_SAVE_DONE, and exits to title.
!t64:
    jsr reset_state
    lda #63
    sta test_case_idx
    lda #1
    sta disk_setup_done
    sta test_save_success
    lda #2
    sta save_slot_index
    lda #CMD_SAVE
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_save_game_calls
    cmp #1
    bne !t64_fail+
    lda test_save_quick_flags_seen
    cmp #SAVE_QFLAG_SCREEN_DIRTY
    bne !t64_fail+
    lda save_quick_flags
    bne !t64_fail+
    lda test_ui_safe_clear_calls
    cmp #1
    bne !t64_fail+
    lda test_huff_save_done_calls
    bne !t64_fail+
    lda test_game_over_prompt_calls
    cmp #1
    bne !t64_fail+
    lda #$01
    .byte $2c
!t64_fail:
    lda #$00
    sta tc_results + 63
    jmp test_finish

// A trap of type 0 at the player's reset position (10, 10).
t49_trap_under_player:
    lda zp_player_x
    sta trap_x
    lda zp_player_y
    sta trap_y
    lda #1
    sta trap_count
    lda #0
    sta trap_type
    rts

main_loop_test_end:
.assert "Main-loop Main stays below MAP_BASE", main_loop_default_end <= MAP_BASE, true
.assert "Main-loop test bodies stay below the CPU vectors", main_loop_test_end <= $FFFA, true
