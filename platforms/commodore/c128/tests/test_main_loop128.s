#importonce
// test_main_loop128.s — Focused dispatch tests for common/game_loop.s on C128

#import "../../../shared/item_catalog/item_ids.s"

#define C128_PRODUCT_MODAL_PERSIST
#define HAL_PLATFORM_GAME_LOOP_MODAL_PERSIST
#define HAL_PLATFORM_GAME_LOOP_VISIBILITY_PRESERVE_REVEAL_EXTERNAL
// As config128.s: test 16b drives the C128 "." run prefix, which game_loop.s
// builds only under this define.
#define PLATFORM_RUN_PREFIX_PARSER

.pc = $0801 "BASIC Stub"
:BasicUpstart2(test_start)

.pc = $0300 "Test Stub"

test_start:
    jsr init_common_mmu_helpers   // as boot does: common-RAM MMU helpers at $0C00
    jmp test_entry

.pc = $3000 "Test Code"

.encoding "screencode_mixed"

.const TILE_STAIRS_DN = $90
.const HSTR_SAVE_WELCOME = 0
.const HSTR_EFF_PARALYZE_END = 0   // game_loop.s paralysis expiry (TRN-011)
.const HSTR_QUIT_CONFIRM = 0       // game_loop.s quit prompt (huff_print_msg is a stub here)
.const HSTR_SAVE_DONE = 2          // game_loop.s quick-save completion message
.const EGO_TYPE_COUNT = 56
.const IF_IDENTIFIED = $02
.const IF_SENSED = $08
.const SFX_PICKUP = 0
.const DEATH_ALIVE = $00
.const DEATH_TRAP_PIT = $F9

.macro MapRead_ptr0_y() {
    jsr mmu_safe_map_read_ptr0
}

c128_restore_runtime_vectors:
    rts

c128_restore_runtime_state_core:
    rts

c128_restore_runtime_state:
    rts

c128_restore_saved_banking:
    rts

c128_restore_runtime_guards:
    rts

rng_seed:
    rts

hal_sound_play:
    rts

huff_print_msg:
    cpx #HSTR_SAVE_DONE
    bne !hpm_done+
    inc test_huff_save_done_calls
!hpm_done:
    rts

detect_evil_clear_reveal:
    rts

msg_init:
    rts

eff_fear_timer:
    .byte 0

safe_setbnk:
    rts

w_readst:
    rts

w_setlfs:
    rts

w_setnam:
    rts

w_open:
    rts

w_close:
    rts

w_chkin:
    rts

w_clrchn:
    rts

w_chrout:
    rts

w_load:
    rts

c128_stack_guard_snapshot_banking:
    rts

entry_main:
    rts

exit_trampoline:
    inc test_exit_calls
    rts

game_over_prompt:
    inc test_game_over_prompt_calls
    rts

tramp_level_generate:
    rts

generation_busy_begin:
    rts

generation_busy_tick:
    rts

generation_busy_end:
    rts

tramp_game_over_disk_setup:
    inc test_game_over_disk_setup_calls
    jmp tramp_disk_setup

tramp_game_over_disk_setup_failed:
    inc test_game_over_setup_failed_calls
    rts

tramp_game_over_prepare:
    inc test_tramp_game_over_prepare_calls
    rts

tramp_game_over_run:
    inc test_tramp_game_over_calls
    rts

tramp_game_over:
    jsr tramp_game_over_prepare
    jmp tramp_game_over_run

tramp_winner_royal:
    inc test_winner_royal_calls
    rts

test_wpsb_spy:
    inc test_wpsb_calls
    rts

winner_apply_retirement_bonus:
    rts

wizard_reset_session_state:     // as core/6502/wizard.s: game_new_start relies on it
    lda #0                      // to clear the unsaved invulnerability timer
    sta eff_invuln_timer
    rts

wizard_level_jump_active:
    .byte 0

wizard_wall_walk_active:
    lda #0
    rts

disk_setup_done:
    .byte 0
disk_mode:
    .byte 0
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
    clc
    rts

c128_modal_require_persist:
    inc test_c128_modal_require_persist_calls
    rts

c128_modal_require_play:
    inc test_c128_modal_require_play_calls
    rts

load_game:
    jmp test_load_game

title_load_game:
    jsr rng_seed
    lda #SFX_PICKUP
    jsr hal_sound_play
    jsr msg_init
    jsr disk_prompt_save
    jsr load_game
    bcc !title_load_fail+
    jsr disk_prompt_game
    jmp load_resume_game
!title_load_fail:
    jsr input_get_modal_dismiss_key
    jsr disk_prompt_game
    rts

disk_prompt_save:
    lda disk_mode
    cmp #1
    bne !dps_count+
    lda disk_setup_done
    bne !dps_skip+
!dps_count:
    inc test_disk_prompt_save_calls
!dps_skip:
    rts

disk_prompt_game:
    lda test_tramp_game_over_calls
    beq !dpg_count+
    lda test_death_screen_dismissed
    bne !dpg_count+
    inc test_disk_prompt_before_death_dismiss
!dpg_count:
    inc test_disk_prompt_game_calls
    rts

tramp_disk_setup:
    inc test_tramp_disk_setup_calls
    lda test_disk_setup_success
    beq !tds_fail+
    lda #1
    sta disk_setup_done
    clc
    rts
!tds_fail:
    sec
    rts

delete_savefile:
    inc test_delete_savefile_calls
    rts

tramp_ui_help_display:
    inc test_help_calls
    inc test_help_clear_calls
    lda #2
    sta help_page_count
    lda test_help_calls
    cmp #3
    bcc *+5
    jmp test_fail
    rts

tramp_ui_inv_display:
    inc test_inventory_calls
    rts
ui_inv_select_display:
    inc test_inventory_calls
    rts
.label tramp_ui_inv_select_display = ui_inv_select_display

tramp_ui_char_display:
    inc test_char_calls
    rts

tramp_ui_equip_display:
    inc test_equipment_calls
    rts

tramp_ego_put_suffix:
    rts

tramp_store_init_all:
    rts

tramp_store_restock_all:
    rts

tramp_store_enter:
    inc test_store_enter_calls
    rts

tramp_player_create:
    rts

player_recalc_equipment:
    rts

overlay_load:
    sta current_overlay
    inc test_overlay_load_calls
    lda test_force_overlay_tier_reset
    beq !done+
    lda test_overlay_load_calls
    cmp #1
    bne !done+
    jsr tier_invalidate_state
    lda #0
    sta current_overlay
!done:
    clc
    rts

monster_spawn_level:
    lda current_tier
    sta test_spawn_tier_seen
    lda current_overlay
    sta test_spawn_overlay_seen
    rts

item_spawn_level:
    rts

level_entry_dir:
    .byte 0
current_tier:
    .byte 0
tier_loaded:
    .byte 0
tier_silent_restore:
    .byte 0

screen_blank:
    rts

screen_clear:
    jmp test_screen_clear

ui_clear_full_screen_safe:
    jmp test_screen_clear

tramp_item_init_identification:
    rts

player_try_move:
    jmp test_player_try_move

update_visibility:
    jmp test_update_visibility

game_loop_update_visibility_preserve_reveal:
    jsr update_visibility
    lda vis_force_redraw_pending
    beq !done+
    lsr vis_force_redraw_pending
    sta vis_room_revealed
!done:
    rts

trap_check_at_player:
    jmp test_trap_check

check_player_on_store_door:
    jmp test_check_store_door

check_stairs_at_player:
    lda test_stairs_tile
    lsr
    lsr
    lsr
    lsr
    rts

door_try_close:
    rts

door_jam_command:
    rts

do_search:
    rts

tramp_item_pickup:
item_pickup:
    rts

item_drop:
    rts

item_wear:
    rts

tramp_item_wear:
    jmp item_wear

item_takeoff:
    rts

tramp_item_takeoff:
    jmp item_takeoff

item_eat:
    rts

tramp_item_eat:
    jmp item_eat

item_quaff:
    rts

tramp_item_quaff:
    jmp item_quaff

item_read_scroll:
    rts

item_aim_wand:
    rts

item_use_staff:
    rts

item_gain_spell:
    rts

item_refuel:
    rts

.label tramp_item_read_scroll = item_read_scroll
.label tramp_item_aim_wand = item_aim_wand
.label tramp_item_use_staff = item_use_staff
.label tramp_item_refuel = item_refuel

// SHIFT+X spy. item_exchange is never imported here: its array asserts
// would fail against this file's own inventory arrays. Carry set (a turn)
// iff test_exchange_carry is nonzero.
tramp_item_exchange:
    inc test_exchange_calls
    lda test_exchange_carry
    cmp #1
    rts

player_tunnel:
    rts

do_look:
    jmp test_do_look

run_count: .byte 0

run_initialize:
    sec
    rts

run_continue:
    lda test_run_steps_left
    beq !rc_go+
    dec test_run_steps_left
    beq !rc_stop+
!rc_go:
    clc
    rts
!rc_stop:
    sec
    rts

run_area_affect:
    lda test_run_should_stop
    beq !continue+
    sec
    rts
!continue:
    clc
    rts

msg_show_more:
    rts

player_sync_from_zp:
    rts

rng_range:
    lda #0
    rts

item_cat_decode_ego:
ego_get_suffix_ptr:
    lda #0
    tay
    rts

item_get_name_ptr:
    lda #0
    tay
    rts

hal_sound_init:
    rts

input_run_scan_held_raw:
    lda test_any_key_held_sample
    rts
irs_count_modifiers: .byte 0    // input_run_raw128.s's flag, for input_wait_release

viewport_update:
    jmp test_viewport_update

render_local_area:
    jmp test_render_local_area

render_viewport:
    jmp test_render_viewport

render_viewport_scroll_delta:
    inc test_render_scroll_delta_calls
    lda test_scroll_delta_success
    beq !fail+
    sec
    rts
!fail:
    clc
    rts

screen_unblank:
    rts

status_draw:
    jmp test_status_draw

msg_print_ay:                       // as core/6502/ui_messages.s: A/Y = pointer
    sta zp_ptr0
    sty zp_ptr0_hi
msg_print:
    rts

tier_invalidate_state:
    lda #0
    sta current_tier
    sta tier_loaded
    rts

tier_restore_after_overlay:
    rts

tier_check_transition:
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

player_calc_stats:
    rts

player_calc_hp:
    rts

msg_clear:
    rts

turn_post_action:
    jmp test_turn_post_action
regen_frac_lo: .byte 0           // core/6502/turn.s; HP regen fraction low byte (cleared on new game/load)
md_count: .byte 0                // core/6502/monster_death.s; staged monster drops (cleared on load)

ui_help_clear_all:
    jmp test_ui_help_clear_all
help_page_idx: .byte 0
help_page_count: .byte 1

tramp_ui_identify:
    inc test_recall_calls
    rts

tramp_ui_recall:
    inc test_recall_calls
    rts

tramp_item_gain_spell:
    inc test_gain_calls
    rts

creature_get_name:
    rts

tramp_dig_ability:
    rts

tramp_player_cast_spell:
    jmp test_tramp_player_cast_spell

tramp_player_pray:
    inc test_pray_calls
    rts

tramp_magic_check_new_spells:
tramp_magic_recalc_mana:
    rts

// combat.s is not imported here; game_loop.s runs deferred level-up magic.
levelup_magic_pending: .byte 0

tramp_ranged_fire:
    inc test_fire_calls
    rts

tramp_player_tunnel:
    jmp player_tunnel

tramp_throw_item:
    rts

tramp_bash_command:
    rts

// Chest routing lives in the platform main; cmd_open calls this when the
// target tile holds a chest. No chest items exist in these tests.
tramp_chest_open:
    clc
    rts

// Resident chest pre-dispatch helper lives in item.s, which this test does
// not import; no chest items exist in these tests.
chest_find_at_df_target:
    clc
    rts

disarm_command:
    rts

player_search_mode_off:
    lda player_data + 54
    and #$ef
    sta player_data + 54
    rts

player_search_mode_on:
    lda player_data + 54
    ora #$10
    sta player_data + 54
    rts

player_search_clear_transient_state:
    jsr player_search_mode_off
    lda #0
    sta zp_search_count
    rts

player_move_maybe_passive_search:
    rts

search_scan_effective_silent:
    inc test_search_scan_calls
    clc
    rts

c128_preload_fn_len: .byte 0
c128_kernal_return_mmu: .byte 0
c128_kernal_return_port0: .byte 0
c128_kernal_return_port1: .byte 0
kernal_irq_vec_lo: .byte 0
kernal_irq_vec_hi: .byte 0
safe_irq_restore: rts
kernal_hw_irq_vec_lo: .byte 0
kernal_hw_irq_vec_hi: .byte 0
kernal_hw_nmi_vec_lo: .byte 0
kernal_hw_nmi_vec_hi: .byte 0
c128_preload_status: .byte 0
c128_stack_guard_canary_lo: .byte $a5
c128_stack_guard_expected: .byte 0
c128_stack_guard_actual: .byte 0
c128_stack_guard_stage: .byte 0
c128_stack_guard_canary_hi: .byte $5a
c128_stack_guard_port0: .byte 0
c128_stack_guard_port1: .byte 0
c128_stack_guard_mmu: .byte 0
c128_stack_guard_ret_lo: .byte 0
c128_stack_guard_ret_hi: .byte 0
c128_stack_guard_fail_code: .byte 0
c128_stack_guard_substage: .byte 0
c128_cache_enabled: .byte 0
c128_cache_tiers_ready: .byte 0
c128_cache_overlays_ready: .byte 0
c128_cache_failed: .byte 0
c128_cache_tier_bits: .byte 0
c128_cache_overlay_bits: .byte 0
c128_cache_overlay_bits_hi: .byte 0
c128_cache_test_skip_tier: .byte 0
c128_cache_test_skip_overlay: .byte 0
ovl_cache_base_lo: .byte 0
ovl_cache_base_hi: .byte 0
ovl_ready_mask:
    .byte 0, %00000001, %00000010, %00000100, %00001000, %00010000, %00100000, %01000000, %10000000
.const SPELL_MAGE = 1
.const OVL_DUNGEON_GEN = 4
.const FI_EMPTY = $ff
.const ITEM_PAGE_BIT = $40
.const EGO_ID_MASK = $3f
.const TOTAL_INV_SLOTS = 34
.const EQUIP_WEAPON = 22
.const EQUIP_BODY = 23
.const EQUIP_LIGHT = 28
.const EQUIP_CLOAK = 32
.const EQUIP_SECONDARY = 33
.const ICAT_DIGGING = 0
.const INPUT_ROW = 24
.const FLAG_LIT = $08
.const MAX_CREATURES = 65
.const PL_FLAGS = 54
.const PL_DLEVEL = 20
.const PL_MAX_DLVL = 56
.const PL_LIGHT_RAD = 55
.const PL_SPELL_TYPE = 60
.const PL_TODMG = 41
.const PL_CLASS = 18
.const CLASS_WARRIOR = 0
.const CLASS_ROGUE = 3
.const PLF_MALE = $01
.const PLF_SEARCHING = $10
.const PLF_RESTING = $20
current_overlay: .byte 0
ovl_fn_addr_lo: .byte 0, 0, 0, 0, 0, 0
ovl_fn_addr_hi: .byte 0, 0, 0, 0, 0, 0
ovl_fn_len:     .byte 0, 0, 0, 0, 0, 0
ovl_reu_start_lo: .byte 0, 0, 0, 0, 0, 0, 0
ovl_reu_start_hi: .byte 0, 0, 0, 0, 0, 0, 0
ovl_reu_size_lo:  .byte 0, 0, 0, 0, 0, 0, 0
ovl_reu_size_hi:  .byte 0, 0, 0, 0, 0, 0, 0
ol_target:        .byte 0
// Local test map stub: keep the synthetic map below $C000 so it stays in plain RAM
// even with C128 I/O visible. Width/height must match live MAP_COLS/MAP_ROWS.
.const TEST_MAP_COLS = 198
.const TEST_MAP_ROWS = 66
map_row_lo: .fill TEST_MAP_ROWS, <($8000 + i * TEST_MAP_COLS)
map_row_hi: .fill TEST_MAP_ROWS, >($8000 + i * TEST_MAP_COLS)
player_data: .fill 80, 0
player_move_relocated: .byte 0
item_cur_page: .byte 0
it_category: .fill 256, 0
item_get_category_inv_x:
    lda inv_ego,x
    and #ITEM_PAGE_BIT
    sta item_cur_page
    ldy inv_item_id,x
    cpy #FI_EMPTY
    beq !igci_empty+
    lda it_category,y
    rts
!igci_empty:
    lda #$ff
    rts
inv_item_id: .fill TOTAL_INV_SLOTS, 0
inv_ego: .fill TOTAL_INV_SLOTS, 0
inv_qty: .fill TOTAL_INV_SLOTS, 0
inv_p1: .fill TOTAL_INV_SLOTS, 0
inv_to_hit: .fill TOTAL_INV_SLOTS, 0
inv_to_dam: .fill TOTAL_INV_SLOTS, 0
inv_to_ac: .fill TOTAL_INV_SLOTS, 0
inv_flags: .fill TOTAL_INV_SLOTS, 0
uinv_filter: .byte $ff
tun_dig_ability: .byte 0
old_player_x: .byte 0
old_player_y: .byte 0
old_view_x: .byte 0
old_view_y: .byte 0
cr_display: .fill MAX_CREATURES, 0
recall_kills: .fill MAX_CREATURES, 0
recall_deaths: .fill MAX_CREATURES, 0
recall_attacks: .fill MAX_CREATURES, 0
recall_spells: .fill MAX_CREATURES, 0
.label c128_kernal_irq_tail_runtime_owned = $03fd
#define HAL_PLATFORM_PLAYER_MAGIC_HELPERS_EXTERNAL

#import "../../../../core/6502/zeropage.s"
#import "../memory128.s"
#import "../input128.s"
// Aux-data accessors (recall counters) used by game_loop_helpers.s. On
// Commodore these are direct main-RAM reads (common/mmu_macros.s); defined
// inline here because this suite does not import the macro file (its map
// macros are already provided by memory128.s / input128.s).
.macro AuxReadX(label) {
    lda label,x
}
.macro AuxReadY(label) {
    lda label,y
}
.macro AuxWriteX(label) {
    sta label,x
}
.macro AuxWriteY(label) {
    sta label,y
}
.macro ChestRouteSegment() {
}
.macro ChestRouteRestoreSegment() {
}
.const MSG_ROW      = 0
.const COL_MSG_TEXT = $0f
.const MSG_PENDING  = $01
repeat_cmd:         .byte 0
repeat_flags:       .byte 0
repeat_dir_idx:     .byte $ff
repeat_target_tile: .byte 0
auto_rest_turns:    .byte 0
df_target_row_ptr:
    rts
c128_modal_save_game:
    lda test_modal_quick_fast
    beq !cmg_dirty+
    lda save_quick_flags
    ora #SAVE_QFLAG_FAST
    sta save_quick_flags
    jmp save_game
!cmg_dirty:
    lda save_quick_flags
    ora #SAVE_QFLAG_SCREEN_DIRTY
    sta save_quick_flags
    jmp save_game
#define REPEAT_PREFIX_INLINE
#import "../../../../core/6502/game_loop.s"
// No chest items exist in these dispatch tests, so the deferred chest hooks
// (whose real bodies live in chest_summons.s / chest_loot.s and need item,
// monster, and dungeon_features deps this minimal suite does not import) are
// stubbed like the other game_loop externals.
chest_run_pending_summons:
chest_run_deferred:
chest_fulfill_loot:
    rts
#import "../../../../core/6502/scene_dirty.s"
#import "../../../../core/6502/scene_force.s"
mat_scene_dirty: .byte 0

item_init_inventory:
    ldx #TOTAL_INV_SLOTS - 1
    lda #FI_EMPTY
!iiv_loop:
    sta inv_item_id,x
    dex
    bpl !iiv_loop-
    ldx #TOTAL_INV_SLOTS - 1
    lda #0
!iiv_stat_loop:
    sta inv_qty,x
    sta inv_p1,x
    sta inv_to_hit,x
    sta inv_to_dam,x
    sta inv_to_ac,x
    sta inv_flags,x
    sta inv_ego,x
    dex
    bpl !iiv_stat_loop-
    rts

save_welcome_str:
    .text "WELCOME BACK" ; .byte 0

test_cmd_idx: .byte 0
test_cmd_len: .byte 0
test_cmd_budget: .byte 0
test_cmd_script: .fill 4, 0
test_turn_calls: .byte 0
test_status_calls: .byte 0
test_render_local_calls: .byte 0
test_render_full_calls: .byte 0
test_viewport_calls: .byte 0
test_render_scroll_delta_calls: .byte 0
test_do_look_calls: .byte 0
test_player_try_move_calls: .byte 0
test_last_move_cmd: .byte 0
test_get_dir_calls: .byte 0
test_door_open_calls: .byte 0
test_move_ok: .byte 0
test_dir_ok: .byte 0
test_open_ok: .byte 0
vis_room_revealed: .byte 0
vis_force_redraw_pending: .byte 0
test_wait_release_calls: .byte 0
test_get_key_calls: .byte 0
test_help_calls: .byte 0
test_inventory_calls: .byte 0
test_char_calls: .byte 0
test_equipment_calls: .byte 0
test_recall_calls: .byte 0
test_screen_clear_calls: .byte 0
test_help_clear_calls: .byte 0
test_game_over_prompt_calls: .byte 0
test_exit_calls: .byte 0
test_case_id: .byte 0
t38_plain_views: .byte 0
test_cast_spell_calls: .byte 0
test_pray_calls: .byte 0
test_gain_calls: .byte 0
test_fire_calls: .byte 0
test_exchange_calls: .byte 0
test_exchange_carry: .byte 0
test_search_scan_calls: .byte 0
test_wizard_calls: .byte 0
test_save_game_calls: .byte 0
test_save_quick_flags_seen: .byte 0
test_huff_save_done_calls: .byte 0
test_modal_quick_fast: .byte 0
test_winner_royal_calls: .byte 0
test_wpsb_calls: .byte 0
test_load_game_calls: .byte 0
test_disk_prompt_save_calls: .byte 0
test_disk_prompt_game_calls: .byte 0
test_tramp_disk_setup_calls: .byte 0
test_game_over_disk_setup_calls: .byte 0
test_game_over_setup_failed_calls: .byte 0
test_tramp_game_over_prepare_calls: .byte 0
test_tramp_game_over_calls: .byte 0
test_death_screen_dismissed: .byte 0
test_disk_prompt_before_death_dismiss: .byte 0
test_delete_savefile_calls: .byte 0
test_c128_modal_require_persist_calls: .byte 0
test_c128_modal_require_play_calls: .byte 0
test_store_enter_calls: .byte 0
test_store_door_idx: .byte $ff
msg_row1_col: .byte 0
eff_detect_timer: .byte 0
piw_filter: .byte 0
test_cast_ok: .byte 0
test_save_success: .byte 0
test_load_success: .byte 0
test_disk_setup_success: .byte 0
test_move_relocated: .byte 0
test_move_disturbs_search: .byte 0
test_scene_dirty: .byte 0
test_turn_disturbs: .byte 0
test_turn_heal_hp: .byte 0
test_turn_resting_flag: .byte 0
test_run_steps_left: .byte 0
test_any_key_held_sample: .byte 0
test_update_clears_reveal: .byte 0
test_scroll_delta_success: .byte 0
test_force_view_scroll_y: .byte 0
test_stairs_tile: .byte 0
test_run_should_stop: .byte 0
test_tier_transition_calls: .byte 0
test_force_overlay_tier_reset: .byte 0
test_overlay_load_calls: .byte 0
test_spawn_tier_seen: .byte 0
test_spawn_overlay_seen: .byte 0
test_key_script: .fill 4, 0
test_key_len: .byte 0
test_key_idx: .byte 0

.macro PatchJump(target, replacement) {
    lda #$4c
    sta target
    lda #<replacement
    sta target + 1
    lda #>replacement
    sta target + 2
}

install_jump_patch:
    :PatchJump(platform_main_loop_begin_api, test_platform_main_loop_begin_api)
    :PatchJump(platform_runtime_resync_api, test_platform_runtime_resync_api)
    :PatchJump(input_get_command, test_input_get_command)
    :PatchJump(input_wait_release, test_input_wait_release)
    :PatchJump(input_get_key, test_input_get_key)
    :PatchJump(input_get_key_fast, test_input_get_key)
    :PatchJump(load_game, test_load_game)
    rts

restore_real_input_get_command:
    lda #$a9
    sta input_get_command
    lda #$01
    sta input_get_command + 1
    lda #$85
    sta input_get_command + 2
    rts

reset_state:
    lda #0
    sta zp_input_cmd            // CMD_NONE: no case inherits the last case's quit
    sta test_cmd_idx
    sta test_cmd_len
    sta test_turn_calls
    sta test_status_calls
    sta test_render_local_calls
    sta test_render_full_calls
    sta test_viewport_calls
    sta test_render_scroll_delta_calls
    sta test_do_look_calls
    sta test_player_try_move_calls
    sta test_last_move_cmd
    sta test_get_dir_calls
    sta test_door_open_calls
    sta test_move_ok
    sta test_dir_ok
    sta test_open_ok
    sta test_wait_release_calls
    sta test_get_key_calls
    sta test_help_calls
    sta test_inventory_calls
    sta test_char_calls
    sta test_equipment_calls
    sta test_recall_calls
    sta test_screen_clear_calls
    sta test_help_clear_calls
    sta test_game_over_prompt_calls
    sta test_exit_calls
    sta test_cast_spell_calls
    sta test_pray_calls
    sta test_gain_calls
    sta test_fire_calls
    sta test_exchange_calls
    sta test_exchange_carry
    sta test_search_scan_calls
    sta test_wizard_calls
    sta test_save_game_calls
    sta test_save_quick_flags_seen
    sta test_huff_save_done_calls
    sta test_modal_quick_fast
    sta save_quick_flags
    sta test_winner_royal_calls
    sta test_wpsb_calls
    sta test_load_game_calls
    sta test_disk_prompt_save_calls
    sta test_disk_prompt_game_calls
    sta test_tramp_disk_setup_calls
    sta test_game_over_disk_setup_calls
    sta test_game_over_setup_failed_calls
    sta test_tramp_game_over_prepare_calls
    sta test_tramp_game_over_calls
    sta test_death_screen_dismissed
    sta test_disk_prompt_before_death_dismiss
    sta test_delete_savefile_calls
    sta test_c128_modal_require_persist_calls
    sta test_c128_modal_require_play_calls
    sta test_store_enter_calls
    sta test_cast_ok
    sta test_save_success
    sta test_load_success
    sta test_disk_setup_success
    sta test_move_relocated
    sta test_move_disturbs_search
    sta test_scene_dirty
    sta test_turn_disturbs
    sta test_turn_heal_hp
    sta test_turn_resting_flag
    sta test_run_steps_left
    sta test_any_key_held_sample
    sta zp_disturb
    sta auto_rest_active
    sta test_update_clears_reveal
    sta test_scroll_delta_success
    sta test_force_view_scroll_y
    sta test_stairs_tile
    sta test_run_should_stop
    sta test_tier_transition_calls
    sta test_force_overlay_tier_reset
    sta test_overlay_load_calls
    sta test_spawn_tier_seen
    sta test_spawn_overlay_seen
    sta test_key_len
    sta test_key_idx
    sta current_overlay
    sta player_move_relocated
    sta zp_search_count
    sta disk_setup_done
    sta disk_mode
    sta player_data + PL_FLAGS
    sta zp_game_flags
    sta zp_msg_flags
    sta msg_row1_col
    sta zp_eff_confuse
    sta zp_eff_paralyze
    sta vis_room_revealed
    sta vis_force_redraw_pending
    lda #$ff
    sta zp_run_dir
    sta test_store_door_idx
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
    lda #8
    sta test_cmd_budget
    jsr main_loop
    rts

test_input_get_command:
    dec test_cmd_budget
    bne !budget_ok+
    jmp test_fail
!budget_ok:
    ldx test_cmd_idx
    cpx test_cmd_len
    bcc !script_ok+
    lda #CMD_QUIT
    sta zp_input_cmd
    rts
!script_ok:
    lda test_cmd_script,x
    inx
    stx test_cmd_idx
    sta zp_input_cmd
    rts

test_platform_main_loop_begin_api:
    rts

test_platform_runtime_resync_api:
    rts

test_turn_post_action:
    inc test_turn_calls
    lda player_data + PL_FLAGS
    and #PLF_RESTING
    ora test_turn_resting_flag
    sta test_turn_resting_flag
    lda test_turn_heal_hp
    beq !tpa_no_hp+
    inc zp_player_hp_lo
!tpa_no_hp:
    lda test_scene_dirty
    sta turn_scene_dirty
    lda test_turn_disturbs
    beq !tpa_done+
    inc zp_disturb
!tpa_done:
    rts

test_status_draw:
    inc test_status_calls
    rts

test_viewport_update:
    inc test_viewport_calls
    lda test_force_view_scroll_y
    beq !done+
    inc zp_view_y
!done:
    rts

test_update_visibility:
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

test_trap_check:
    clc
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

test_input_wait_release:
    lda zp_input_cmd            // the harness's quit prompt waits too: not the case's
    cmp #CMD_QUIT
    beq !twr_quit+
    inc test_wait_release_calls
    rts
!twr_quit:
    lda test_key_len            // and empties the keyboard buffer: script keys
    sta test_key_idx            // left are typed ahead
    rts

test_input_get_key:
    inc test_get_key_calls
    lda test_tramp_game_over_calls
    beq !not_death_dismiss+
    lda #1
    sta test_death_screen_dismissed
!not_death_dismiss:
    ldx test_key_idx
    cpx test_key_len
    bcs !default+
    lda test_key_script,x
    inx
    stx test_key_idx
    rts
!default:
    lda zp_input_cmd            // the quit asks "Y/N": the harness confirms,
    cmp #CMD_QUIT               // and that answer is not one of the case's reads
    bne !space+
    dec test_get_key_calls
    lda #$59                    // Y
    rts
!space:
    lda #$20
    rts

test_load_game:
    inc test_load_game_calls
    lda test_load_success
    beq !fail+
    sec
    rts
!fail:
    clc
    rts

test_tramp_player_cast_spell:
    inc test_cast_spell_calls
    lda test_cast_ok
    beq !fail+
    sec
    rts
!fail:
    clc
    rts

test_screen_clear:
    inc test_screen_clear_calls
    rts

screen_clear_row:
    rts

test_ui_help_clear_all:
    inc test_help_clear_calls
    rts

mmu_safe_map_read_ptr0:
    lda (zp_ptr0),y
    rts

get_direction_target:
    jmp test_get_direction_target

door_try_open:
    jmp test_door_try_open

screen_put_string:
    rts

screen_put_char:
    rts

.label hal_screen_blank = screen_blank
.label hal_screen_clear = screen_clear
.label hal_screen_clear_row = screen_clear_row
.label hal_screen_put_string = screen_put_string
.label hal_screen_put_char = screen_put_char
.label hal_screen_unblank = screen_unblank

test_entry:
    sei
    cld
    ldx #$ff
    txs
    lda #MMU_ALL_RAM
    sta $ff00
    jsr install_jump_patch

    // Test 1: MOVE_N routes through player_try_move and consumes a turn.
    lda #1
    sta test_case_id
    jsr reset_state
    lda #1
    sta test_move_ok
    lda #CMD_MOVE_N
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_player_try_move_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_last_move_cmd
    cmp #CMD_MOVE_N
    beq *+5
    jmp test_fail
    lda test_turn_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_render_local_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_status_calls
    cmp #1
    beq *+5
    jmp test_fail

    // Test 2: REST consumes one turn and redraws status.
    lda #2
    sta test_case_id
    jsr reset_state
    lda #CMD_REST
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_turn_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_status_calls
    cmp #1
    beq *+5
    jmp test_fail

    // Test 3: LOOK dispatches helper and consumes no turn.
    lda #3
    sta test_case_id
    jsr reset_state
    lda #CMD_LOOK
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_do_look_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_turn_calls
    beq *+5
    jmp test_fail

    // Test 4: OPEN success consumes a turn and redraws.
    lda #4
    sta test_case_id
    jsr reset_state
    lda #1
    sta test_dir_ok
    sta test_open_ok
    sta test_scene_dirty   // A real door open changes the map tile, which
                           // dirties the scene; model it explicitly rather
                           // than depending on leftover state from test 3.
    lda #CMD_OPEN
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_get_dir_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_door_open_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_turn_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_viewport_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_render_full_calls
    cmp #1
    beq *+5
    jmp test_fail

    // Test 5: HELP exits immediately on ESC and redraws once.
    lda #5
    sta test_case_id
    jsr reset_state
    lda #CMD_HELP
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    lda #1
    sta test_key_len
    lda #KEY_ESC
    sta test_key_script + 0
    jsr run_case
    lda test_help_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_wait_release_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_get_key_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_help_clear_calls
    cmp #2
    beq *+5
    jmp test_fail
    lda test_status_calls
    cmp #1
    beq *+5
    jmp test_fail

    // Test 6: HELP exits immediately on STOP and redraws once.
    lda #6
    sta test_case_id
    jsr reset_state
    lda #CMD_HELP
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    lda #1
    sta test_key_len
    lda #$03
    sta test_key_script + 0
    jsr run_case
    lda test_help_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_wait_release_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_get_key_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_help_clear_calls
    cmp #2
    beq *+5
    jmp test_fail
    lda test_status_calls
    cmp #1
    beq *+5
    jmp test_fail

    // Test 7: HELP advances on SPACE and redraws after the final page.
    lda #7
    sta test_case_id
    jsr reset_state
    lda #CMD_HELP
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    lda #2
    sta test_key_len
    lda #$20
    sta test_key_script + 0
    sta test_key_script + 1
    jsr run_case
    lda test_help_calls
    cmp #2
    beq *+5
    jmp test_fail
    lda test_wait_release_calls
    cmp #2
    beq *+5
    jmp test_fail
    lda test_get_key_calls
    cmp #2
    beq *+5
    jmp test_fail
    lda test_help_clear_calls
    cmp #3
    beq *+5
    jmp test_fail
    lda test_status_calls
    cmp #1
    beq *+5
    jmp test_fail

    // Test 8: INVENTORY uses dismiss gating and redraws via help-clear.
    lda #8
    sta test_case_id
    jsr reset_state
    lda #CMD_INVENTORY
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_inventory_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_wait_release_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_get_key_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_help_clear_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_status_calls
    cmp #1
    beq *+5
    jmp test_fail

    // Test 7: CHAR INFO dismisses with a key and restores gameplay via screen clear.
    lda #7
    sta test_case_id
    jsr reset_state
    lda #CMD_CHAR_INFO
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_char_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_wait_release_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_get_key_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_screen_clear_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_status_calls
    cmp #1
    beq *+5
    jmp test_fail

    // Test 8: CAST no-turn preserves the current gameplay view so
    // wrong-command messages stay visible.
    lda #8
    sta test_case_id
    jsr reset_state
    lda #CMD_CAST
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_cast_spell_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_turn_calls
    beq *+5
    jmp test_fail
    lda test_screen_clear_calls
    beq *+5
    jmp test_fail
    lda test_viewport_calls
    beq *+5
    jmp test_fail
    lda test_render_full_calls
    beq *+5
    jmp test_fail
    lda test_status_calls
    beq *+5
    jmp test_fail

    // Test 9: REST redraws viewport when the turn changed the scene.
    lda #9
    sta test_case_id
    jsr reset_state
    lda #1
    sta test_scene_dirty
    lda #CMD_REST
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_turn_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_viewport_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_render_full_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_render_local_calls
    beq *+5
    jmp test_fail
    lda test_status_calls
    cmp #1
    beq *+5
    jmp test_fail

    // Test 10: MOVE with remote scene change falls back to full redraw.
    lda #10
    sta test_case_id
    jsr reset_state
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
    beq *+5
    jmp test_fail
    lda test_viewport_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_render_full_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_render_local_calls
    beq *+5
    jmp test_fail
    lda test_status_calls
    cmp #1
    beq *+5
    jmp test_fail

    // Test 32: movement consumes a pending transient-overlay redraw without
    // preserving stale vis_room_revealed forever.
    lda #32
    sta test_case_id
    jsr reset_state
    lda #1
    sta test_move_ok
    sta vis_force_redraw_pending
    sta test_update_clears_reveal
    lda #CMD_MOVE_E
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_turn_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_viewport_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_render_full_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_render_local_calls
    beq *+5
    jmp test_fail
    lda test_status_calls
    cmp #1
    beq *+5
    jmp test_fail

    // Test 11: WIZARD dispatches to the wizard handler and consumes no turn.
    lda #11
    sta test_case_id
    jsr reset_state
    lda #CMD_WIZARD
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_wizard_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_turn_calls
    beq *+5
    jmp test_fail

    // Test 12: level_change_generate_current reloads the dungeon overlay after
    // tier activation clobbers $E000, before monster spawning on deep levels,
    // and clears stale message state matching the cleared screen.
    lda #12
    sta test_case_id
    jsr reset_state
    lda #49
    sta zp_player_dlvl
    lda #1
    sta test_force_overlay_tier_reset
    lda #$03                    // MSG_PENDING | MSG_FULL
    sta zp_msg_flags
    lda #18
    sta msg_row1_col
    jsr level_change_generate_current
    lda zp_msg_flags
    beq *+5
    jmp test_fail
    lda msg_row1_col
    beq *+5
    jmp test_fail
    lda test_tier_transition_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_overlay_load_calls
    cmp #2
    beq *+5
    jmp test_fail
    lda test_spawn_tier_seen
    cmp #4
    beq *+5
    jmp test_fail
    lda test_spawn_overlay_seen
    cmp #OVL_DUNGEON_GEN
    beq *+5
    jmp test_fail

    // Test 13: search-mode toggle sets the mode bit and consumes no turn.
    lda #13
    sta test_case_id
    jsr reset_state
    lda #CMD_SEARCH_MODE
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda player_data + PL_FLAGS
    and #PLF_SEARCHING
    bne *+5
    jmp test_fail
    lda test_turn_calls
    beq *+5
    jmp test_fail
    lda test_status_calls
    cmp #1
    beq *+5
    jmp test_fail

    // Test 14: successful movement in search mode consumes two turns and one search scan.
    lda #14
    sta test_case_id
    jsr reset_state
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
    beq *+5
    jmp test_fail
    lda test_search_scan_calls
    cmp #1
    beq *+5
    jmp test_fail

    // Test 15: attack-only movement disturbance clears search mode and skips extra search.
    lda #15
    sta test_case_id
    jsr reset_state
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
    beq *+5
    jmp test_fail
    lda test_search_scan_calls
    beq *+5
    jmp test_fail
    lda player_data + PL_FLAGS
    and #PLF_SEARCHING
    beq *+5
    jmp test_fail

    // Test 16: running in search mode keeps the mode active and applies the
    // same extra search-turn behavior on a one-step stop.
    lda #16
    sta test_case_id
    jsr reset_state
    lda #1
    sta test_move_ok
    lda #PLF_SEARCHING
    sta player_data + PL_FLAGS
    lda #1
    sta test_run_should_stop
    lda #CMD_RUN_E
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_player_try_move_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_last_move_cmd
    cmp #CMD_MOVE_E
    beq *+5
    jmp test_fail
    lda test_turn_calls
    cmp #2
    beq *+5
    jmp test_fail
    lda test_search_scan_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda zp_run_dir
    cmp #$ff
    beq *+5
    jmp test_fail
    lda player_data + PL_FLAGS
    and #PLF_SEARCHING
    cmp #PLF_SEARCHING
    beq *+5
    jmp test_fail

    // Test 16b: real "." run-prefix waits for a fresh direction key and runs.
    lda #16
    sta test_case_id
    jsr restore_real_input_get_command
    jsr reset_state
    lda #1
    sta test_move_ok
    sta test_run_should_stop
    lda #$2e
    sta test_key_script + 0
    lda #$36
    sta test_key_script + 1
    lda #$d1
    sta test_key_script + 2
    lda #3
    sta test_key_len
    jsr run_case
    lda test_wait_release_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_get_key_calls      // ".", the direction, then "Q" ends the case
    cmp #3
    beq *+5
    jmp test_fail
    lda test_player_try_move_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_last_move_cmd
    cmp #CMD_MOVE_E
    beq *+5
    jmp test_fail
    lda zp_run_dir
    cmp #$ff
    beq *+5
    jmp test_fail
    jsr install_jump_patch

    // Test 17: running onto a town store door enters the store.
    lda #17
    sta test_case_id
    jsr reset_state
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
    beq *+5
    jmp test_fail
    lda test_store_enter_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda zp_store_idx
    cmp #4
    beq *+5
    jmp test_fail
    lda zp_run_dir
    cmp #$ff
    beq *+5
    jmp test_fail

    // Test 18: load_resume_game clears transient search mode state.
    lda #18
    sta test_case_id
    jsr reset_state
    lda #PLF_SEARCHING
    sta player_data + PL_FLAGS
    lda #5
    sta zp_search_count
    lda #CMD_QUIT
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    lda #2
    sta test_cmd_budget
    jsr load_resume_game
    lda player_data + PL_FLAGS
    and #PLF_SEARCHING
    beq *+5
    jmp test_fail
    lda zp_search_count
    beq *+5
    jmp test_fail

    // Test 18: load_resume_game seeds a neutral viewport before the first
    // deadband-based viewport_update call.
    lda #18
    sta test_case_id
    jsr reset_state
    lda #$ff
    sta zp_view_x
    sta zp_view_y
    lda #1
    sta test_force_view_scroll_y
    lda #CMD_QUIT
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    lda #2
    sta test_cmd_budget
    jsr load_resume_game
    lda test_viewport_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda zp_view_x
    beq *+5
    jmp test_fail
    lda zp_view_y
    cmp #1
    beq *+5
    jmp test_fail
    lda test_render_full_calls
    cmp #1
    beq *+5
    jmp test_fail

    // Test 19: scroll + remote scene dirtiness must bypass the C128 delta path.
    lda #19
    sta test_case_id
    jsr reset_state
    lda #1
    sta test_move_ok
    sta test_scene_dirty
    sta test_scroll_delta_success
    sta test_force_view_scroll_y
    lda #CMD_MOVE_S
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_viewport_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_render_full_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_render_local_calls
    beq *+5
    jmp test_fail
    lda test_render_scroll_delta_calls
    beq *+5
    jmp test_fail
    lda test_status_calls
    cmp #1
    beq *+5
    jmp test_fail

    // Test 20: a successful first CMD_SAVE on C128 preloads modal persist
    // before Disk Setup, then stays on save media for the write.
    lda #20
    sta test_case_id
    jsr reset_state
    lda #1
    sta test_disk_setup_success
    sta test_save_success
    sta disk_mode
    lda #CMD_SAVE
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_tramp_disk_setup_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_c128_modal_require_persist_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_disk_prompt_save_calls
    beq *+5
    jmp test_fail
    lda test_save_game_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_disk_prompt_game_calls
    beq *+5
    jmp test_fail
    lda test_game_over_prompt_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_delete_savefile_calls
    beq *+5
    jmp test_fail

    // Test 21: a failed first CMD_SAVE keeps the same no-extra-program-prompt
    // ordering before resuming gameplay.
    lda #21
    sta test_case_id
    jsr reset_state
    lda #1
    sta test_disk_setup_success
    sta test_move_ok
    sta disk_mode
    lda #CMD_SAVE
    sta test_cmd_script
    lda #CMD_MOVE_N
    sta test_cmd_script + 1
    lda #2
    sta test_cmd_len
    jsr run_case
    lda test_tramp_disk_setup_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_c128_modal_require_persist_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_save_game_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_disk_prompt_save_calls
    beq *+5
    jmp test_fail
    lda test_disk_prompt_game_calls
    beq *+5
    jmp test_fail
    lda test_player_try_move_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_game_over_prompt_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_delete_savefile_calls
    beq *+5
    jmp test_fail

    // Test 22: player_died routes through the shared game-return owner after
    // death-screen disk I/O when disk setup is already complete.
    lda #22
    sta test_case_id
    jsr reset_state
    lda #1
    sta disk_setup_done
    sta disk_mode
    lda #7
    sta zp_death_source
    jsr player_died
    lda test_disk_prompt_save_calls
    beq *+5
    jmp test_fail
    lda test_tramp_game_over_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_death_screen_dismissed
    cmp #1
    beq *+5
    jmp test_fail
    lda test_disk_prompt_before_death_dismiss
    beq *+5
    jmp test_fail
    lda test_disk_prompt_game_calls
    cmp #1
    beq *+5
    jmp test_fail
    // player_died ends with the game_over_prompt hook (back to the title).
    lda test_game_over_prompt_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_exit_calls
    beq *+5
    jmp test_fail
    lda test_delete_savefile_calls
    beq *+5
    jmp test_fail

    // Test 23: pre-update room reveal still forces a full redraw when
    // update_visibility clears vis_room_revealed.
    lda #23
    sta test_case_id
    jsr reset_state
    lda #1
    sta test_cast_ok
    sta vis_room_revealed
    sta test_update_clears_reveal
    lda #CMD_CAST
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_cast_spell_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_viewport_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_render_full_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_render_local_calls
    beq *+5
    jmp test_fail
    lda test_status_calls
    cmp #1
    beq *+5
    jmp test_fail

    // Test 24: stationary update-visibility commands snapshot the render
    // baseline before running, so local redraw does not use stale movement
    // positions.
    lda #24
    sta test_case_id
    jsr reset_state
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
    beq *+5
    jmp test_fail
    lda test_render_full_calls
    beq *+5
    jmp test_fail
    lda old_player_x
    cmp zp_player_x
    beq *+5
    jmp test_fail
    lda old_player_y
    cmp zp_player_y
    beq *+5
    jmp test_fail
    lda old_view_x
    cmp zp_view_x
    beq *+5
    jmp test_fail
    lda old_view_y
    cmp zp_view_y
    beq *+5
    jmp test_fail

    // Test 25: title load failure keeps the error modal up for a fresh
    // dismiss key before returning to the title menu.
    lda #25
    sta test_case_id
    jsr reset_state
    lda #1
    sta disk_mode
    sta disk_setup_done
    lda #0
    sta test_load_success
    lda #$20
    sta test_key_script
    lda #1
    sta test_key_len
    jsr title_load_game
    lda test_load_game_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_wait_release_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_get_key_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_disk_prompt_game_calls
    cmp #1
    beq *+5
    jmp test_fail

    // Test 26: real input_get_command ignores an unmapped key, then
    // lowercase f dispatches to learn/gain.
    lda #26
    sta test_case_id
    jsr restore_real_input_get_command
    jsr reset_state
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
    beq *+5
    jmp test_fail
    lda test_fire_calls
    beq *+5
    jmp test_fail

    // Test 27: real input_get_command routes shifted F to ranged fire.
    lda #27
    sta test_case_id
    jsr reset_state
    lda #$c6
    sta test_key_script + 0
    lda #$d1
    sta test_key_script + 1
    lda #2
    sta test_key_len
    jsr run_case
    lda test_fire_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_gain_calls
    beq *+5
    jmp test_fail

    // Test 28: real input_get_command routes M to cast.
    lda #28
    sta test_case_id
    jsr reset_state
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
    beq *+5
    jmp test_fail

    // Test 29: real input_get_command routes P to prayer.
    lda #29
    sta test_case_id
    jsr reset_state
    lda #$50
    sta test_key_script + 0
    lda #$d1
    sta test_key_script + 1
    lda #2
    sta test_key_len
    jsr run_case
    lda test_pray_calls
    cmp #1
    beq *+5
    jmp test_fail

    // Test 35: real input_get_command maps SHIFT+X ($D8) to CMD_EXCHANGE;
    // a swap (carry set) consumes one turn and Look is not run.
    lda #35
    sta test_case_id
    jsr reset_state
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
    beq *+5
    jmp test_fail
    lda test_turn_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_do_look_calls
    beq *+5
    jmp test_fail

    // Test 36: plain X ($58) is still Look; a refused exchange (carry
    // clear) consumes no turn.
    lda #36
    sta test_case_id
    jsr reset_state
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
    beq *+5
    jmp test_fail
    lda test_exchange_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_turn_calls
    beq *+5
    jmp test_fail

    // Test 37: a swap in search mode consumes two turns (TRN-002).
    lda #37
    sta test_case_id
    jsr reset_state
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
    beq *+5
    jmp test_fail
    lda test_turn_calls
    cmp #2
    beq *+5
    jmp test_fail

    // Test 30: render-only turn_scene_dirty forces full redraws (bypassing
    // C128 scroll-delta) without stopping auto-run; zp_disturb stops after
    // one step; stale zp_disturb from before CMD_RUN_* is discarded.
    lda #30
    sta test_case_id
    jsr install_jump_patch
    jsr reset_state
    lda #1
    sta test_move_ok
    sta test_move_relocated
    sta test_scene_dirty
    sta test_scroll_delta_success
    sta test_force_view_scroll_y
    lda #2
    sta test_run_steps_left
    lda #CMD_RUN_N
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda zp_run_dir
    cmp #$ff
    beq *+5
    jmp test_fail
    lda test_turn_calls
    cmp #2
    beq *+5
    jmp test_fail
    lda test_render_local_calls
    beq *+5
    jmp test_fail
    lda test_render_scroll_delta_calls
    beq *+5
    jmp test_fail
    lda test_render_full_calls
    cmp #2
    beq *+5
    jmp test_fail
    // Part B: zp_disturb stops auto-run after one step (and full redraw runs).
    jsr reset_state
    lda #1
    sta test_move_ok
    sta test_move_relocated
    sta test_scene_dirty
    sta test_turn_disturbs
    sta test_scroll_delta_success
    sta test_force_view_scroll_y
    lda #CMD_RUN_N
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda zp_run_dir
    cmp #$ff
    beq *+5
    jmp test_fail
    lda test_turn_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_render_local_calls
    beq *+5
    jmp test_fail
    lda test_render_scroll_delta_calls
    beq *+5
    jmp test_fail
    lda test_render_full_calls
    cmp #1
    beq *+5
    jmp test_fail
    // Part C: stale zp_disturb before CMD_RUN_* is discarded at top of run_step.
    jsr reset_state
    lda #1
    sta zp_disturb
    sta test_move_ok
    sta test_move_relocated
    lda #2
    sta test_run_steps_left
    lda #CMD_RUN_N
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_turn_calls
    cmp #2
    beq *+5
    jmp test_fail

    // Test 31: new game clears transient inventory/equipment and invulnerability
    // state left by a loaded game before adding starter gear.
    lda #31
    sta test_case_id
    jsr reset_state
    lda #ITEM_SLOT_RAPIER
    sta inv_item_id + 2
    lda #7
    sta inv_qty + 2
    sta inv_p1 + 2
    sta inv_to_hit + EQUIP_WEAPON
    sta inv_to_dam + EQUIP_WEAPON
    sta inv_to_ac + EQUIP_BODY
    sta inv_flags + 2
    lda #(ITEM_PAGE_RAPIER | 7)
    sta inv_ego + 2
    lda #$ff
    sta eff_invuln_timer
    lda #$20
    sta test_key_script
    lda #1
    sta test_key_len
    jsr game_new_start
    lda eff_invuln_timer
    beq *+5
    jmp test_fail
    // Slot 2 holds the starter's four spare torches (134 turns each;
    // VMS player_init: 5 torches): not the loaded game's
    // Rapier x7, and none of its p1/flags/ego.
    lda inv_item_id + 2
    cmp #ITEM_SLOT_WOODEN_TORCH
    beq *+5
    jmp test_fail
    lda inv_qty + 2
    cmp #4
    beq *+5
    jmp test_fail
    lda inv_p1 + 2
    cmp #134
    beq *+5
    jmp test_fail
    lda inv_flags + 2
    beq *+5
    jmp test_fail
    lda inv_ego + 2
    cmp #ITEM_PAGE_WOODEN_TORCH
    beq *+5
    jmp test_fail
    lda inv_to_hit + EQUIP_WEAPON
    beq *+5
    jmp test_fail
    lda inv_to_dam + EQUIP_WEAPON
    beq *+5
    jmp test_fail
    lda inv_to_ac + EQUIP_BODY
    beq *+5
    jmp test_fail
    lda inv_item_id + 0
    cmp #ITEM_SLOT_RATION_OF_FOOD
    beq *+5
    jmp test_fail
    lda inv_ego + 0
    cmp #ITEM_PAGE_RATION_OF_FOOD
    beq *+5
    jmp test_fail
    lda inv_item_id + EQUIP_LIGHT
    cmp #ITEM_SLOT_WOODEN_TORCH
    beq *+5
    jmp test_fail
    lda inv_ego + EQUIP_LIGHT
    cmp #ITEM_PAGE_WOODEN_TORCH
    beq *+5
    jmp test_fail
    lda inv_item_id + EQUIP_WEAPON
    cmp #ITEM_SLOT_DAGGER
    beq *+5
    jmp test_fail
    lda inv_ego + EQUIP_WEAPON
    cmp #ITEM_PAGE_DAGGER
    beq *+5
    jmp test_fail
    lda inv_item_id + EQUIP_BODY
    cmp #ITEM_SLOT_LEATHER_ARMOR
    beq *+5
    jmp test_fail
    lda inv_ego + EQUIP_BODY
    cmp #ITEM_PAGE_LEATHER_ARMOR
    beq *+5
    jmp test_fail

    // Test 32: first death after fresh Disk Setup prepares game-over before
    // save-media I/O, then returns to program media after dismissal.
    lda #32
    sta test_case_id
    jsr reset_state
    lda #1
    sta test_disk_setup_success
    sta disk_mode
    lda #DEATH_TRAP_PIT
    sta zp_death_source
    jsr player_died
    lda test_game_over_disk_setup_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_tramp_disk_setup_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_tramp_game_over_prepare_calls
    beq *+5
    jmp test_fail
    lda test_disk_prompt_save_calls
    beq *+5
    jmp test_fail
    lda test_tramp_game_over_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_death_screen_dismissed
    cmp #1
    beq *+5
    jmp test_fail
    lda test_disk_prompt_before_death_dismiss
    beq *+5
    jmp test_fail
    lda test_disk_prompt_game_calls
    cmp #1
    beq *+5
    jmp test_fail
    // Test 33: CMD_SAVE with the winner flag set is blocked before the modal
    // persist preload: no save, no persist require, blocked message runs.
    // (The budget-exhaust quit exercises the retirement epilogue, which also
    // touches the disk prompt/setup spies, so only save-path-exclusive spies
    // are asserted.)
    lda #33
    sta test_case_id
    jsr reset_state
    :PatchJump(winner_print_save_blocked, test_wpsb_spy)
    lda #1
    sta test_disk_setup_success
    sta test_save_success
    sta disk_mode
    lda zp_game_flags
    ora #GAME_FLAG_WINNER
    sta zp_game_flags
    lda #CMD_SAVE
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_save_game_calls
    beq *+5
    jmp test_fail
    lda test_c128_modal_require_persist_calls
    beq *+5
    jmp test_fail
    lda test_wpsb_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_game_over_prompt_calls
    cmp #1
    beq *+5
    jmp test_fail

    // Test 34: CMD_QUIT with the winner flag routes through retirement (royal
    // overlay) instead of the ordinary quit path.
    lda #34
    sta test_case_id
    jsr reset_state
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
    beq *+5
    jmp test_fail
    lda test_game_over_prompt_calls
    cmp #1
    beq *+5
    jmp test_fail

    // Test 38: a disk prompt since the last pass (asset_load_ask_for_disk
    // sets disk_prompt_redraw_pending) rebuilds the gameplay view once
    // before the next command is read, and the flag is cleared: one view
    // update more than the same REST without it. A Plus/4 playtest
    // level-up's failed load left "Insert program disk" over the map
    // (2026-11-07).
    lda #38
    sta test_case_id
    jsr reset_state
    lda #CMD_REST
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_viewport_calls
    sta t38_plain_views
    jsr reset_state
    lda #1
    sta disk_prompt_redraw_pending
    lda #CMD_REST
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda disk_prompt_redraw_pending
    beq *+5
    jmp test_fail
    lda test_viewport_calls
    sec
    sbc t38_plain_views
    cmp #1
    beq *+5
    jmp test_fail

    // Test 39: C128 auto-rest sets PLF_RESTING during rest turns, discards
    // stale zp_disturb, ignores render-only turn_scene_dirty, and clears
    // PLF_RESTING + calls status_draw on recovery stop (TRN-014).
    lda #39
    sta test_case_id
    jsr reset_state
    lda #8
    sta zp_player_hp_lo
    lda #1
    sta zp_disturb              // stale
    sta test_turn_heal_hp
    sta test_scene_dirty
    lda #CMD_AUTOREST
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_turn_calls
    cmp #2
    beq *+5
    jmp test_fail
    lda test_render_full_calls
    cmp #2
    beq *+5
    jmp test_fail
    lda auto_rest_active
    beq *+5
    jmp test_fail
    lda test_turn_resting_flag
    cmp #PLF_RESTING
    beq *+5
    jmp test_fail
    lda player_data + PL_FLAGS
    and #PLF_RESTING
    beq *+5
    jmp test_fail
    lda test_status_calls
    cmp #3                      // 2 rest turns + 1 on !auto_rest_stop
    beq *+5
    jmp test_fail
    // Already recovered with PLF_SEARCHING active: clears search and repaints
    // Row 21 without consuming a turn.
    jsr reset_state
    lda #PLF_SEARCHING
    sta player_data + PL_FLAGS
    lda #CMD_AUTOREST
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_turn_calls
    beq *+5
    jmp test_fail
    lda auto_rest_active
    beq *+5
    jmp test_fail
    lda player_data + PL_FLAGS
    and #PLF_SEARCHING
    beq *+5
    jmp test_fail
    lda test_status_calls
    cmp #1
    beq *+5
    jmp test_fail

    // Test 40: C128 auto-rest stops on zp_disturb after one turn and on a held
    // cancel key before a turn, clearing PLF_RESTING + calling status_draw.
    lda #40
    sta test_case_id
    jsr reset_state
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
    beq *+5
    jmp test_fail
    lda auto_rest_active
    beq *+5
    jmp test_fail
    lda test_turn_resting_flag
    cmp #PLF_RESTING
    beq *+5
    jmp test_fail
    lda player_data + PL_FLAGS
    and #PLF_RESTING
    beq *+5
    jmp test_fail
    lda test_status_calls
    cmp #2
    beq *+5
    jmp test_fail
    // Cancel key path
    jsr reset_state
    lda #8
    sta zp_player_hp_lo
    lda #1
    sta auto_rest_active
    sta test_any_key_held_sample
    lda #PLF_RESTING
    sta player_data + PL_FLAGS
    jsr run_case
    lda test_turn_calls
    beq *+5
    jmp test_fail
    lda auto_rest_active
    beq *+5
    jmp test_fail
    lda player_data + PL_FLAGS
    and #PLF_RESTING
    beq *+5
    jmp test_fail
    lda test_status_calls
    cmp #1
    beq *+5
    jmp test_fail

    // Test 41: C128 game_new_start clears stale $40-$4f / zp_dirty_count /
    // zp_disturb / PLF_RESTING; load_resume_game clears zp_disturb /
    // PLF_RESTING while preserving saved turn counter and PLF_MALE.
    lda #41
    sta test_case_id
    jsr reset_state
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
    lda #$20
    sta test_key_script
    lda #1
    sta test_key_len
    jsr game_new_start
    lda zp_disturb
    ora zp_turn_lo
    ora zp_turn_hi
    ora zp_hunger_state
    ora zp_confuse_melee
    ora zp_dirty_count
    beq *+5
    jmp test_fail
    lda player_data + PL_FLAGS
    cmp #PLF_MALE
    beq *+5
    jmp test_fail
    jsr reset_state
    lda #7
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
    jsr load_resume_game
    lda zp_disturb
    beq *+5
    jmp test_fail
    lda zp_turn_lo
    cmp #$34
    beq *+5
    jmp test_fail
    lda zp_turn_hi
    cmp #$12
    beq *+5
    jmp test_fail
    lda player_data + PL_FLAGS
    cmp #PLF_MALE
    beq *+5
    jmp test_fail

    // Test 42: C128 first-time CMD_QUICKSAVE (dirty modal slot prompt) redraws
    // gameplay view, prints HSTR_SAVE_DONE, clears flags, consumes 0 turns,
    // and resumes gameplay.
    lda #42
    sta test_case_id
    jsr reset_state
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
    beq *+5
    jmp test_fail
    lda test_save_quick_flags_seen
    cmp #(SAVE_QFLAG_QUICK | SAVE_QFLAG_SCREEN_DIRTY)
    beq *+5
    jmp test_fail
    lda save_quick_flags
    beq *+5
    jmp test_fail
    lda test_viewport_calls
    cmp #2                      // 1 from quick-save redraw + 1 from CMD_MOVE_N
    beq *+5
    jmp test_fail
    lda test_huff_save_done_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_turn_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_game_over_prompt_calls
    cmp #1
    beq *+5
    jmp test_fail

    // Test 43: C128 repeat CMD_QUICKSAVE (SAVE_QFLAG_FAST, clean screen) skips
    // full gameplay redraw, refreshes status + HSTR_SAVE_DONE in place, and takes 0 turns.
    lda #43
    sta test_case_id
    jsr reset_state
    lda #1
    sta disk_setup_done
    sta test_save_success
    sta test_modal_quick_fast
    lda #CMD_QUICKSAVE
    sta test_cmd_script
    lda #1
    sta test_cmd_len
    jsr run_case
    lda test_save_quick_flags_seen
    cmp #(SAVE_QFLAG_QUICK | SAVE_QFLAG_FAST)
    beq *+5
    jmp test_fail
    lda save_quick_flags
    beq *+5
    jmp test_fail
    lda test_viewport_calls
    beq *+5
    jmp test_fail
    lda test_status_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_huff_save_done_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_turn_calls
    beq *+5
    jmp test_fail

    // Test 44: C128 failed CMD_QUICKSAVE resumes gameplay without HSTR_SAVE_DONE.
    lda #44
    sta test_case_id
    jsr reset_state
    lda #1
    sta disk_setup_done
    sta test_move_ok
    sta test_modal_quick_fast
    lda #CMD_QUICKSAVE
    sta test_cmd_script
    lda #CMD_MOVE_N
    sta test_cmd_script + 1
    lda #2
    sta test_cmd_len
    jsr run_case
    lda test_player_try_move_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_huff_save_done_calls
    beq *+5
    jmp test_fail
    lda save_quick_flags
    beq *+5
    jmp test_fail

    // Test 45: C128 CMD_QUICKSAVE with GAME_FLAG_WINNER is blocked cleanly.
    lda #45
    sta test_case_id
    jsr reset_state
    :PatchJump(winner_print_save_blocked, test_wpsb_spy)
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
    beq *+5
    jmp test_fail
    lda test_wpsb_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda save_quick_flags
    beq *+5
    jmp test_fail

    // Test 46: cancelling Disk Setup on C128 restores C128ResidentPlay before returning to gameplay.
    lda #46
    sta test_case_id
    jsr reset_state
    lda #1
    sta test_move_ok
    lda #CMD_QUICKSAVE
    sta test_cmd_script
    lda #CMD_MOVE_N
    sta test_cmd_script + 1
    lda #2
    sta test_cmd_len
    jsr run_case
    lda test_c128_modal_require_persist_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_tramp_disk_setup_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_c128_modal_require_play_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda test_save_game_calls
    beq *+5
    jmp test_fail
    lda test_player_try_move_calls
    cmp #1
    beq *+5
    jmp test_fail
    lda save_quick_flags
    beq *+5
    jmp test_fail

    jmp test_pass

test_fail:
    jmp test_fail

test_pass:
    brk

// As core/6502/ui_messages.s (not imported here): hal_screen_put_string with A/Y
// = pointer
screen_put_string_ay:
    sta zp_ptr0
    sty zp_ptr0_hi
    jmp hal_screen_put_string
