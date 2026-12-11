#importonce
// VIC-20 UltiMem lifecycle HAL policy constants.

.const hal_platform_reassert_before_message_render = 0
.const hal_platform_restore_tier_after_overlay = 1
.const hal_platform_string_bank_load_invalidates_tier = 1
.const hal_platform_character_sheet_begin_enabled = 0
.const hal_platform_character_background_resync = 0
.const hal_platform_player_magic_helpers_external = 1
#define HAL_PLATFORM_PLAYER_MAGIC_HELPERS_EXTERNAL
.const hal_platform_item_action_key_restores_bank = 0
.const hal_platform_ego_ac_bonus_external = 0
.const hal_platform_chargen_runtime_resync = 0
.const hal_platform_chargen_cutpoint = -1
.const hal_platform_wizard_entry_uses_overlay = 1
.const hal_platform_wizard_40col_resident_enabled = 0
.const hal_platform_wizard_reveal_uses_trampoline = 1
.const hal_platform_levelup_magic_uses_trampoline = 1
.const hal_platform_title_sysinfo_80col = 0
.const hal_platform_title_sysinfo_sx64_probe = 0
.const hal_platform_player_move_diag_labels = 0
.const hal_platform_describe_look_masks_irq = 0
.const hal_platform_game_loop_runtime_resync = 0
.const hal_platform_game_loop_main_loop_begin = 1
#define HAL_PLATFORM_GAME_LOOP_MAIN_LOOP_BEGIN
.const hal_platform_game_loop_restore_generation_overlay = 0
.const hal_platform_game_loop_save_clears_screen = 1
.const hal_platform_game_loop_save_return_view = 0
.const hal_platform_game_loop_run_stop_reset_input = 0
.const hal_platform_game_loop_scroll_delta_render = 0
.const hal_platform_game_loop_item_actions_trampolined = 1
#define HAL_PLATFORM_GAME_LOOP_ITEM_ACTIONS_TRAMPOLINED
.const hal_platform_overlay_count = 13
.const hal_platform_overlay_state_external = 0
.const hal_platform_overlay_force_reload = 1
.const hal_platform_overlay_tier_cache_guard = 0
.const hal_platform_overlay_cache_enabled = 0
#define HAL_PLATFORM_REU_DISABLED
.const hal_platform_overlay_reu_stash_enabled = 0
.const hal_platform_overlay_prompt_program_media = 0
.const hal_platform_overlay_cpu_port_dma_bank = 0
.const hal_platform_item_prompt_overlay_runtime = 1
.const hal_platform_item_prompt_reload_installs_irq = 0
.const hal_platform_item_prompt_reload_resync = 0
.const hal_platform_equip_prepare_key_before_display = 1
.const hal_platform_monster_bank1_tier_names = 0
.const hal_platform_monster_hidden_name_pool = 0
.const hal_platform_monster_cpu_port_bank = 0
.const hal_platform_monster_overlay_stale_name = 1
.const hal_platform_monster_stale_tier_reload = 0

#define HAL_PLATFORM_WIZARD_ENTRY_OVERLAY
#define HAL_PLATFORM_WIZARD_REVEAL_TRAMPOLINE
#define HAL_PLATFORM_EGO_AC_BONUS_LOCAL
#define HAL_PLATFORM_RESTORE_TIER_AFTER_OVERLAY
#define HAL_PLATFORM_STRING_BANK_LOAD_INVALIDATES_TIER
#define HAL_PLATFORM_MONSTER_OVERLAY_STALE_NAME
#define HAL_PLATFORM_CHARGEN_ITEM_RECALC_TRAMPOLINE
#define HAL_PLATFORM_INV_ADD_CARRIED_EXTERNAL
#define HAL_PLATFORM_MSG_PRINT_INDIRECT_AUX
#define HAL_PLATFORM_GAME_LOOP_SAVE_CLEARS_SCREEN
#define HAL_PLATFORM_CHEST_LOOT_LOAD_NO_KERNAL
#define HAL_PLATFORM_MONSTER_VISIBILITY_DIRECT
#define HAL_PLATFORM_RETIREMENT_BONUS_IN_OVERLAY
#define HAL_PLATFORM_ITEM_ACTIONS_RESTORE_BEFORE_RETURN
#define HAL_PLATFORM_PLAYER_MAGIC_RESTORE_BEFORE_RETURN
#define HAL_PLATFORM_PICK_ITEM_IN_GEN_OVERLAY
#define HAL_PLATFORM_OVERLAY_STATE_LOCAL
#define HAL_PLATFORM_OVERLAY_FORCE_RELOAD
#define HAL_PLATFORM_LEVELUP_MAGIC_USES_TRAMPOLINE
#define HAL_PLATFORM_ADJUST_EQUIPMENT_STAT_EXTERNAL
#define HAL_PLATFORM_HUFFMAN_DATA_AUX
#define HAL_PLATFORM_AUX_PERSISTENT_DATA
#if !VIC20_P3DCR
#define HAL_PLATFORM_PLAYER_MOVE_LOOK_SEGMENTED
#endif
