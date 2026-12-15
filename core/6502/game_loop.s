#importonce
// game_loop.s — Main game loop, command dispatch, and shared gameplay routines
//
// Platform-independent game logic extracted from main.s.
// Called by platform-specific main.s after hardware initialization.
// Forward-references trampoline labels defined in the platform's main.s
// (Kick Assembler resolves all labels globally within the compilation unit).

#import "turn_render_state.s"
#import "generation_busy_api.s"
#import "platform_services_api.s"
#import "input_ui_helpers.s"
#import "../../platforms/shared/item_catalog/item_ids.s"

#if !REPEAT_LOOP_SEGMENT_CUSTOM
.macro RepeatLoopSegment() {}
.macro RepeatLoopRestoreSegment() {}
#endif

// MsgPrintStr — Print a NUL-terminated message string through zp_ptr0.
// On Apple II the string may live in AUX (platform-externalized strings);
// the staging printer copies it to main RAM first.
#if HAL_PLATFORM_MSG_PRINT_INDIRECT_AUX
.macro MsgPrintStr(str) {
    lda #<str
    sta zp_ptr0
    lda #>str
    sta zp_ptr0_hi
    jsr hal_msg_print_indirect_aux
}
#else
.macro MsgPrintStr(str) {
    lda #<str
    ldy #>str
    jsr msg_print_ay
}
#endif

#if C128_TEST_SCRIPTED_SPELL || C128_TEST_SCRIPTED_SPELL_CANCEL || C128_TEST_SCRIPTED_BOOK_OVERLAY || C128_TEST_SCRIPTED_SPELL_LIST_OVERLAY
#if !C128_SCRIPTED_SPELL_SEED_EXTERNAL
c128_test_seed_scripted_spell_state:
    lda #0
    sta c128_test_spell_success_count
    sta c128_test_spell_return_pending
    sta c128_test_spell_return_count
    lda #CLASS_MAGE
    sta player_data + PL_CLASS
    lda #SPELL_MAGE
    sta player_data + PL_SPELL_TYPE
    lda #50
    sta zp_player_lvl
    sta player_data + PL_LEVEL
    lda #18
    sta player_data + PL_INT_CUR
    lda #20
    sta zp_player_mp
    sta player_data + PL_MANA
    sta zp_player_mmp
    sta player_data + PL_MAX_MANA
    lda #1
    sta player_data + PL_SPELLS_LEARNT_0
    lda #0
    sta player_data + PL_SPELLS_LEARNT_1
    sta player_data + PL_SPELLS_LEARNT_2
    sta player_data + PL_SPELLS_LEARNT_3
    sta player_data + PL_SPELLS_WORKED_0
    sta player_data + PL_SPELLS_WORKED_1
    sta player_data + PL_SPELLS_WORKED_2
    sta player_data + PL_SPELLS_WORKED_3
    sta player_data + PL_SPELLS_FORGOTTEN_0
    sta player_data + PL_SPELLS_FORGOTTEN_1
    sta player_data + PL_SPELLS_FORGOTTEN_2
    sta player_data + PL_SPELLS_FORGOTTEN_3
    lda #0
    sta player_data + PL_NEW_SPELLS
    lda #99
    ldx #31
!c128_test_spell_order_clear:
    sta player_data + PL_SPELL_ORDER,x
    dex
    bpl !c128_test_spell_order_clear-
    lda #0
    sta player_data + PL_SPELL_ORDER
    rts
#endif
#endif

#if C128_TEST_SCRIPTED_PRAYER
.segment Default
c128_test_seed_scripted_prayer_state:
    lda #0
    sta c128_test_spell_success_count
    sta c128_test_spell_return_pending
    sta c128_test_spell_return_count
    lda #CLASS_PRIEST
    sta player_data + PL_CLASS
    lda #SPELL_PRIEST
    sta player_data + PL_SPELL_TYPE
    lda #50
    sta zp_player_lvl
    sta player_data + PL_LEVEL
    lda #18
    sta player_data + PL_WIS_CUR
    lda #20
    sta zp_player_mp
    sta player_data + PL_MANA
    sta zp_player_mmp
    sta player_data + PL_MAX_MANA
    lda #%00000111
    sta player_data + PL_SPELLS_LEARNT_0
    lda #0
    sta player_data + PL_SPELLS_LEARNT_1
    sta player_data + PL_SPELLS_LEARNT_2
    sta player_data + PL_SPELLS_LEARNT_3
    sta player_data + PL_SPELLS_WORKED_0
    sta player_data + PL_SPELLS_WORKED_1
    sta player_data + PL_SPELLS_WORKED_2
    sta player_data + PL_SPELLS_WORKED_3
    sta player_data + PL_SPELLS_FORGOTTEN_0
    sta player_data + PL_SPELLS_FORGOTTEN_1
    sta player_data + PL_SPELLS_FORGOTTEN_2
    sta player_data + PL_SPELLS_FORGOTTEN_3
    sta player_data + PL_NEW_SPELLS
    lda #99
    ldx #31
!c128_test_prayer_order_clear:
    sta player_data + PL_SPELL_ORDER,x
    dex
    bpl !c128_test_prayer_order_clear-
    lda #0
    sta player_data + PL_SPELL_ORDER
    rts

:ResidentPlaySegment()
#endif

#if C64_TEST_SCRIPTED_SCROLL_SELECTOR
c64_test_scroll_selector_return_pending: .byte 0
c64_test_scroll_selector_return_count:   .byte 0
c64_test_seed_scroll_selector_state:
    lda #0
    sta c64_test_scroll_selector_return_pending
    sta c64_test_scroll_selector_return_count
    // Carried slot 3: the starting kit holds slots 0-2 (rations, book,
    // torches).
    lda #ITEM_SLOT_SCROLL_OF_ENCHANT_WEAPON_TO_HIT
    sta inv_item_id + 3
    .if (ITEM_PAGE_SCROLL_OF_ENCHANT_WEAPON_TO_HIT != 0) {
        lda #ITEM_PAGE_SCROLL_OF_ENCHANT_WEAPON_TO_HIT
        sta inv_ego + 3
    }
    lda #1
    sta inv_qty + 3
    lda #0
    sta inv_p1 + 3
    sta inv_flags + 3
    rts
#endif

#if C64_TEST_SCRIPTED_SPELL || C64_TEST_SCRIPTED_BOOK_OVERLAY || C64_TEST_SCRIPTED_SPELL_LIST_OVERLAY
c64_test_seed_scripted_spell_state:
    lda #0
    sta c64_test_spell_success_count
    sta c64_test_spell_return_pending
    sta c64_test_spell_return_count
    lda #CLASS_MAGE
    sta player_data + PL_CLASS
    lda #SPELL_MAGE
    sta player_data + PL_SPELL_TYPE
    lda #50
    sta zp_player_lvl
    sta player_data + PL_LEVEL
    lda #18
    sta player_data + PL_INT_CUR
    lda #20
    sta zp_player_mp
    sta player_data + PL_MANA
    sta zp_player_mmp
    sta player_data + PL_MAX_MANA
    lda #1
    sta player_data + PL_SPELLS_LEARNT_0
    lda #0
    sta player_data + PL_SPELLS_LEARNT_1
    sta player_data + PL_SPELLS_LEARNT_2
    sta player_data + PL_SPELLS_LEARNT_3
    sta player_data + PL_SPELLS_WORKED_0
    sta player_data + PL_SPELLS_WORKED_1
    sta player_data + PL_SPELLS_WORKED_2
    sta player_data + PL_SPELLS_WORKED_3
    sta player_data + PL_SPELLS_FORGOTTEN_0
    sta player_data + PL_SPELLS_FORGOTTEN_1
    sta player_data + PL_SPELLS_FORGOTTEN_2
    sta player_data + PL_SPELLS_FORGOTTEN_3
    sta player_data + PL_NEW_SPELLS
    lda #99
    ldx #31
!c64_test_spell_order_clear:
    sta player_data + PL_SPELL_ORDER,x
    dex
    bpl !c64_test_spell_order_clear-
    lda #0
    sta player_data + PL_SPELL_ORDER
    rts
#endif
#if C64_TEST_SCRIPTED_DUNGEON_SPELL
// The seed is VICE monitor writes, not 6502 code: the runner breaks at
// c64_test_seed_point and plays build/test/c64/dungeon_spell_seed.mon
// (run_scripted_dungeon_target_spell_smoke), so the hook costs the product
// image nothing (2026-11-13: 104 B of seed code took it past MAP_BASE).
// A level-50 Mage, Magic Missile learnt and first in the order, 200 mana
// (one Missile per active monster type), and a level-50 mage's 500 HP so the
// scripted rests among monsters cannot end the game before the script does
// (zero page only: nothing in this test reloads it from player_data).
.segmentdef C64TestDungeonSpellSeed [outBin=OVL_OUT + "/dungeon_spell_seed.mon"]
.segment C64TestDungeonSpellSeed
.encoding "ascii"
:C64TestMonPoke(c64_test_spell_success_count, 0)
:C64TestMonPoke(c64_test_spell_return_pending, 0)
:C64TestMonPoke(c64_test_spell_return_count, 0)
:C64TestMonPoke(player_data + PL_CLASS, CLASS_MAGE)
:C64TestMonPoke(player_data + PL_SPELL_TYPE, SPELL_MAGE)
:C64TestMonPoke(zp_player_lvl, 50)
:C64TestMonPoke(player_data + PL_LEVEL, 50)
:C64TestMonPoke(player_data + PL_INT_CUR, 18)
:C64TestMonPoke(zp_player_hp_lo, <500)
:C64TestMonPoke(zp_player_mhp_lo, <500)
:C64TestMonPoke(zp_player_hp_hi, >500)
:C64TestMonPoke(zp_player_mhp_hi, >500)
:C64TestMonPoke(zp_player_mp, 200)
:C64TestMonPoke(player_data + PL_MANA, 200)
:C64TestMonPoke(zp_player_mmp, 200)
:C64TestMonPoke(player_data + PL_MAX_MANA, 200)
:C64TestMonPoke(player_data + PL_SPELLS_LEARNT_0, 1)
:C64TestMonPoke(player_data + PL_SPELLS_LEARNT_1, 0)
:C64TestMonPoke(player_data + PL_SPELLS_LEARNT_2, 0)
:C64TestMonPoke(player_data + PL_SPELLS_LEARNT_3, 0)
:C64TestMonPoke(player_data + PL_SPELLS_WORKED_0, 0)
:C64TestMonPoke(player_data + PL_SPELLS_WORKED_1, 0)
:C64TestMonPoke(player_data + PL_SPELLS_WORKED_2, 0)
:C64TestMonPoke(player_data + PL_SPELLS_WORKED_3, 0)
:C64TestMonPoke(player_data + PL_NEW_SPELLS, 0)     // forgotten: player_init zeroed it
:C64TestMonFill(player_data + PL_SPELL_ORDER, player_data + PL_SPELL_ORDER + 31, 99)
:C64TestMonPoke(player_data + PL_SPELL_ORDER, 0)
.encoding "screencode_mixed"
.segment Default

c64_test_force_spell_target_monster:
    lda zp_player_dlvl
    bne !ctstm_have_dlvl+
    rts
!ctstm_have_dlvl:
    lda c64_test_spell_return_pending
    beq !ctstm_ready+
    rts
!ctstm_ready:
    jsr c64_test_dungeon_spell_goal
    cmp c64_test_spell_success_count
    beq !ctstm_goal_met+
    bcs !ctstm_have_type_load+
!ctstm_goal_met:
    rts
!ctstm_have_type_load:
    lda c64_test_spell_success_count
    sta c64_test_spell_target_type
    lda zp_player_y
    sta c64_test_spell_target_y
    lda #1
    sta c64_test_spell_path_offset
!ctstm_clear_path:
    lda zp_player_x
    clc
    adc c64_test_spell_path_offset
    sta c64_test_spell_target_x
    ldy c64_test_spell_target_y
    jsr monster_find_at
    bcc !ctstm_clear_tile+
    jsr monster_remove

!ctstm_clear_tile:
    ldx c64_test_spell_target_y
    jsr map_row_ptr0_x
    ldy c64_test_spell_target_x
    lda #TILE_FLOOR
    :MapWrite_ptr0_y()
    inc c64_test_spell_path_offset
    lda c64_test_spell_path_offset
    cmp #7
    bcc !ctstm_clear_path-

    lda c64_test_spell_target_x
    sta ms_spawn_x
    lda c64_test_spell_target_y
    sta ms_spawn_y
    lda c64_test_spell_target_type
    jsr monster_spawn_one
    bcs !ctstm_spawned+
    rts
!ctstm_spawned:
    jsr monster_get_ptr
    ldy #MX_HP_LO
    lda #1
    sta (zp_ptr0),y
    ldy #MX_HP_HI
    lda #0
    sta (zp_ptr0),y
    // Asleep: the missile kills it (1 HP) before it acts. Awake, a type that
    // casts teleport-level sent the player away first, and each new level
    // spawned it again, forever.
    ldy #MX_SLEEP_CUR
    lda #$ff
    sta (zp_ptr0),y
    ldy #MX_FLAGS
    lda #0
    sta (zp_ptr0),y

    // Force the next hit-message name lookup down the stale-tier reload path.
    // This matches the live C64 dungeon spell crash: current_tier is gone, but
    // spawned dungeon monsters still hold $E0xx name pointers that require
    // creature_get_name -> tier_load -> reu_fetch_tier to recover.
    lda #0
    sta current_tier
    sta tier_loaded
!ctstm_done:
    rts

// The pass needs one kill per monster type, up to the first 16 (54 types
// took about 70 s of warp time, past the 30 s gate rule). A = the goal.
c64_test_dungeon_spell_goal:
    lda active_dungeon_count
    cmp #16
    bcc !ctdsg_done+
    lda #16
!ctdsg_done:
    rts

c64_test_spell_target_x: .byte 0
c64_test_spell_target_y: .byte 0
c64_test_spell_target_type: .byte 0
c64_test_spell_path_offset: .byte 0
#endif
#if C64_TEST_SCRIPTED_DETECT_EVIL_PRODUCT
// The seed is VICE monitor writes (build/test/c64/detect_evil_seed.mon,
// played at c64_test_seed_point by run_scripted_detect_evil_smoke), and the
// detection checks are the runner's, from monster-table dumps at
// c64_test_detect_check_point and at the pass trap: no 6502 code for either
// (2026-11-13: they took the product image past MAP_BASE).
.segmentdef C64TestDetectEvilSeed [outBin=OVL_OUT + "/detect_evil_seed.mon"]
.segment C64TestDetectEvilSeed
.encoding "ascii"
:C64TestMonPoke(c64_test_spell_success_count, 0)
:C64TestMonPoke(c64_test_spell_return_pending, 0)
:C64TestMonPoke(zp_player_mp, 20)           // mana for prayers retried after a fizzle
:C64TestMonPoke(player_data + PL_MANA, 20)
.encoding "screencode_mixed"
.segment Default
// What the runner's detection check reads (labels only: no bytes).
.label c64_test_k_monster_entry_size = MONSTER_ENTRY_SIZE
.label c64_test_k_max_monsters = MAX_MONSTERS
.label c64_test_k_mx_type = MX_TYPE
.label c64_test_k_mx_flags = MX_FLAGS
.label c64_test_k_empty_slot = EMPTY_SLOT
.label c64_test_k_cf_evil = CF_EVIL
.label c64_test_k_mf_detected = MF_DETECTED

c64_test_force_detect_evil_monster:
    // Five evil monsters on free floor near the player, wherever the level
    // put them: a fixed row offset found only wall in corridor starts.
    // A new game starts in town with no tier; this test starts on DL10.
    // Runs once per test, so the counters start from their load-time zeros.
    jsr tier_restore_after_overlay
#if HAL_PLATFORM_MONSTER_CATALOG
    // A catalog level may hold no evil species (5-9 monsters on 80x48):
    // load the Orc (catalog id 77, level 6, evil) for the scan below.
    lda #77
    sta cat_id_lo
    lda #0
    sta cat_id_hi
    jsr catalog_slot_for_id
#endif
    // Rows y-4..y+4, columns x-12..x+12; cells off the map (including a
    // wrapped start) are skipped.
    lda zp_player_y
    sec
    sbc #4
    sta c64_test_detect_row
!ctdem_row_loop:
    lda zp_player_x
    sec
    sbc #12
    sta c64_test_detect_col
    lda c64_test_detect_row
    cmp #MAP_ROWS
    bcs !ctdem_next_row+
!ctdem_col_loop:
    lda c64_test_detect_col
    cmp #MAP_COLS
    bcs !ctdem_next_col+
    jsr c64_test_detect_try_cell
    lda c64_test_detect_spawned
    cmp #5
    bcs !ctdem_done+
!ctdem_next_col:
    inc c64_test_detect_col
    lda zp_player_x
    clc
    adc #13
    cmp c64_test_detect_col
    bne !ctdem_col_loop-
!ctdem_next_row:
    inc c64_test_detect_row
    lda zp_player_y
    clc
    adc #5
    cmp c64_test_detect_row
    bne !ctdem_row_loop-
!ctdem_done:
    rts

c64_test_detect_try_cell:
    lda c64_test_detect_col
    cmp zp_player_x
    bne !ctdtc_not_player+
    lda c64_test_detect_row
    cmp zp_player_y
    beq !ctdtc_skip+
!ctdtc_not_player:
    lda c64_test_detect_col
    sta ms_spawn_x
    ldy c64_test_detect_row
    sty ms_spawn_y
    jsr monster_find_at         // clobbers zp_ptr0: before the row pointer
    bcs !ctdtc_skip+
    ldy c64_test_detect_row
    jsr map_row_ptr0_y
    ldy c64_test_detect_col
    :MapRead_ptr0_y()
    and #TILE_TYPE_MASK
    cmp #TILE_FLOOR
    bne !ctdtc_skip+
    // Next evil type in the active dungeon table.
    ldx c64_test_detect_type
!ctdtc_type_loop:
    cpx active_dungeon_count
    bcs !ctdtc_skip+
    lda cr_mflags,x
    and #CF_EVIL
    bne !ctdtc_type_found+
    inx
    bne !ctdtc_type_loop-
!ctdtc_type_found:
    :MapRead_ptr0_y()           // Y = column still; C64 map access keeps X and Y
    and #(TILE_TYPE_MASK | FLAG_LIT)
    :MapWrite_ptr0_y()
    txa
    inx
    stx c64_test_detect_type
    jsr monster_spawn_one
    bcc !ctdtc_skip+
    inc c64_test_detect_spawned
!ctdtc_skip:
    rts

// After every successful prayer: no evil monster marked fails the test here,
// so the countdown (armed only by a success) runs after a detection.
// Every main-loop pass: the test checks detection marks, not monster AI.
// Awake, a DL10 monster killed the level-1 priest during the scripted rests.
// Empty slots too: monster_spawn_one sets the sleep byte of a new monster.
c64_test_detect_evil_keep_asleep:
    ldx #MAX_MONSTERS - 1
!ctdeka_loop:
    jsr monster_get_ptr
    ldy #MX_SLEEP_CUR
    lda #$ff
    sta (zp_ptr0),y
    dex
    bpl !ctdeka_loop-
    rts


c64_test_detect_row: .byte 0
c64_test_detect_col: .byte 0
c64_test_detect_spawned: .byte 0
c64_test_detect_type: .byte 0
#endif

// ============================================================
// game_new_start — New game initialization
// Called from platform main.s after title menu selects "New Game".
// ============================================================
game_new_start:
    // Re-seed RNG after user input for better entropy
    jsr rng_seed

    // Play sound as acknowledgment
    lda #SFX_PICKUP
    jsr hal_sound_play

    // Initialize message system
    jsr msg_init


    // Clear turn/game state ($40–$4f) and status effect timers ($50–$5f) —
    // BASIC / ProDOS / MOS ZP may have residual values on cold boot.
.assert "Turn/game state and effect timers span contiguous $40-$5f (32 B)", zp_eff_poison - zp_turn_lo == 16 && zp_death_source - zp_turn_lo == 31, true
    ldx #0
    lda #0
!clear_effects:
    sta zp_turn_lo,x
    inx
    cpx #32                 // $40–$5f = 32 bytes
    bne !clear_effects-
    jsr wizard_reset_session_state
    jsr item_init_inventory

    // Clear effect timers outside the ZP $50-$5f range. eff_invuln_timer
    // is already cleared by wizard_reset_session_state above (shared with
    // load_resume_game, which needs it for the non-persisted timer).
    lda #0
    sta eff_fear_timer

    jsr tramp_player_create
#if HAL_PLATFORM_GAME_LOOP_RUNTIME_RESYNC
    jsr hal_platform_runtime_resync
#endif

    // Show the post-chargen summary sheet and wait for a fresh dismiss key.
    // The modal helper flushes the gender-selection key on C64 and waits for
    // key release on C128 so the summary is not dismissed immediately.
    jsr tramp_ui_char_display
#if !UI_CHAR_MODAL_EXTERNAL
    jsr input_get_modal_dismiss_key
#endif
    jsr hal_screen_clear
    inc generation_busy_active_api
    jsr generation_busy_tick_api

#if C128_TEST_SCRIPTED_SPELL || C128_TEST_SCRIPTED_SPELL_CANCEL || C128_TEST_SCRIPTED_BOOK_OVERLAY || C128_TEST_SCRIPTED_SPELL_LIST_OVERLAY
    jsr c128_test_seed_scripted_spell_state
#endif
#if C128_TEST_SCRIPTED_PRAYER
    jsr c128_test_seed_scripted_prayer_state
#endif
#if C64_TEST_SCRIPTED_SPELL || C64_TEST_SCRIPTED_BOOK_OVERLAY || C64_TEST_SCRIPTED_SPELL_LIST_OVERLAY
    jsr c64_test_seed_scripted_spell_state
#endif
#if C64_TEST_SCRIPTED_SCROLL_SELECTOR
    jsr c64_test_seed_scroll_selector_state
#endif
#if C64_TEST_SCRIPTED_DUNGEON_SPELL || C64_TEST_SCRIPTED_DETECT_EVIL_PRODUCT
c64_test_seed_point:                // the runner writes the seed here (*_seed.mon)
#endif

#if STARTING_KIT_EXTERNAL
    jsr tramp_init_starting_kit
#else
#import "starting_kit_cold.s"
#endif
#if CORE_ITEM_IMPORTED
    jsr inven_recalc_weight
#endif

    // Recalculate combat stats with equipped items
#if HAL_PLATFORM_CHARGEN_ITEM_RECALC_TRAMPOLINE
    jsr tramp_item_recalc
#else
    jsr player_recalc_equipment
#endif

    // Randomize item identification (shuffle potion/scroll/ring descriptors)
#if PLATFORM_PRODUCT_OVERLAY_RUNTIME || HAL_PLATFORM_ITEM_INIT_ID_ALWAYS_TRAMPOLINED
    jsr tramp_item_init_identification
#else
    jsr item_init_identification
#endif
#if C128_TEST_OVERLAY_STATE_CORRUPT
    lda #OVL_TOWN
    sta current_overlay
#endif
    jsr tramp_store_init_all
#if HAL_PLATFORM_GAME_LOOP_RUNTIME_RESYNC
    jsr hal_platform_runtime_resync
#endif

    // --- Main game loop ---
    // Initialize dungeon level and generate map (new game only)
#if C64_TEST_SCRIPTED_DETECT_EVIL_PRODUCT
    lda #10
#else
    lda #0
#endif
    sta zp_player_dlvl
    sta player_data + PL_DLEVEL
    sta player_data + PL_MAX_DLVL
    sta level_entry_dir
    lda #$ff
    sta zp_run_dir              // Not running
    sta repeat_dir_idx
    lda #1
    sta zp_input_count
    lda #0
    sta auto_rest_active
    sta auto_rest_turns
    sta repeat_cmd
    sta zp_disturb
    sta zp_dirty_count
    sta regen_frac_lo           // no HP regen fraction from a previous character
#if HAL_PLATFORM_LEVELUP_MAGIC_USES_TRAMPOLINE
    sta levelup_magic_pending   // none owed by a previous character
#endif
    sta zp_view_x
    sta zp_view_y
    sta old_view_x
    sta old_view_y
    lda player_data + PL_FLAGS
    and #($ff - PLF_RESTING)
    sta player_data + PL_FLAGS
    lda #OVL_DUNGEON_GEN
#if C128_REAL_BOOT_DIAG
    jsr c128_stack_guard_begin
    .byte $21
#endif
    jsr overlay_load
#if C128_REAL_BOOT_DIAG
    jsr c128_stack_guard_check
    .byte $22
#endif
    bcc !gns_ovl_ok+
game_loop_busy_abort_to_title:
    jsr generation_busy_end_api
    jmp entry_main
!gns_ovl_ok:
#if HAL_PLATFORM_GAME_LOOP_RUNTIME_RESYNC
    jsr hal_platform_runtime_resync
#endif
#if C128_REAL_BOOT_DIAG
    jsr c128_stack_guard_begin
    .byte $23
#endif
    jsr tramp_level_generate
#if C128_REAL_BOOT_DIAG
    jsr c128_stack_guard_check
    .byte $24
#endif
    jsr monster_spawn_level
    jsr item_spawn_level
#if HAL_PLATFORM_ITEM_PICKUP_CACHE
    jsr item_pickup_cache_prewarm
#endif
#if C128_REAL_BOOT_DIAG
    jsr c128_stack_guard_begin
    .byte $25
#endif
    jsr update_visibility       // Reveal starting area
#if C128_REAL_BOOT_DIAG
    jsr c128_stack_guard_check
    .byte $26
#endif
#if C64_TEST_SCRIPTED_DETECT_EVIL_PRODUCT
    jsr c64_test_force_detect_evil_monster
#endif
#if C64_TEST_SCRIPTED_DUNGEON_SPELL
    jsr c64_test_force_spell_target_monster
#endif

    // Re-init SID after lengthy init sequence (defensive — ensures volume is set)
    jsr hal_sound_init

	    // Clear screen and do initial render
    jsr generation_busy_end_api
#if HAL_PLATFORM_GENERATION_BUSY_NATIVE
	    jsr hal_screen_clear_native
#else
	    jsr hal_screen_clear
#endif
	    jsr viewport_update
	    jsr render_viewport
	    jsr hal_screen_unblank
#if C128_REAL_BOOT_DIAG
    jsr c128_stack_guard_begin
    .byte $91
#endif
    jsr status_draw
#if C128_REAL_BOOT_DIAG
    jsr c128_stack_guard_check
    .byte $92
#endif

    // Loading/tier messages are transient. The screen redraw removed them
    // visually; reset the message state before printing the real entry text.
    jsr msg_clear

    // Welcome message
    :MsgPrintStr(welcome_str)


#if C128_TEST_SCRIPTED_INPUT
c128_test_town_pass_sym:
    brk
#endif

    jmp main_loop

// main_loop_sp — The main loop's own stack level, kept each pass. A level
// change that abandons its caller's frames (Teleport Level, a Wizard jump)
// restores it, not $FF: the frames below the loop stay, and the command
// prompt keeps its stack level (2026-11-06: $FB against $F2 on the Plus/4
// and $ED on the CX16 after Teleport Level, the queue's stack findings).
main_loop_sp: .byte $ff

#if !HAL_PLATFORM_GAME_LOOP_MODAL_PERSIST
.const DPGR_GAME_ERROR_COL = (SCREEN_COLS - 22) / 2
.const DPGR_PROMPT_COL = (SCREEN_COLS - 19) / 2
.const DPGR_PRESS_ANY_KEY_COL = (SCREEN_COLS - 13) / 2
.const DPGR_PROMPT_ROW = 10
.const DPGR_PROMPT_KEY_ROW = 11

disk_prompt_game_required:
!prompt:
#if PLATFORM_REQUIRES_MEDIA_PROBE
    lda program_device
    sta disk_prompt_device
!probe:
    jsr hal_storage_require_program_media
#else
    jsr disk_prompt_game
#endif
    bcc !ready+
disk_prompt_game_required_error:
    // The screen is cleared: the next main_loop pass rebuilds the view, as
    // after asset_load_ask_for_disk. A Plus/4 look's program-media probe
    // failed, a key brought the disk back, and the game played on under the
    // prompt (build queue, 2026-11-06..09: 17 games to their step budgets).
    lda #1
    sta disk_prompt_redraw_pending
    jsr ui_clear_full_screen_safe
    jsr msg_init
    lda #COL_WHITE
    sta zp_text_color
    lda #DPGR_PROMPT_ROW
    sta zp_cursor_row
    lda #DPGR_PROMPT_COL
    sta zp_cursor_col
    lda #<ds_game_str
    ldy #>ds_game_str
    jsr screen_put_string_ay
    lda #DPGR_PROMPT_KEY_ROW + 1
    sta zp_cursor_row
    lda #DPGR_PRESS_ANY_KEY_COL
    sta zp_cursor_col
    lda #<press_key_str
    ldy #>press_key_str
    jsr screen_put_string_ay
disk_prompt_game_required_error_shown:
    jsr input_get_modal_dismiss_key
#if PLATFORM_REQUIRES_MEDIA_PROBE
    jsr hal_storage_init_selected_drive
    jmp !probe-
#else
    jmp !prompt-
#endif
!ready:
#if HAL_STORAGE_SWAP_PROMPT_LEGACY_SETUP_SKIP
    jsr disk_note_program_media_current
#endif
    rts
#endif

// ============================================================
// load_resume_game — Entry point after successful load
// ============================================================
load_resume_game:
    // Clear transient session state first while OVL_STORAGE is still resident
    // from load_game (0 extra disk loads on StorageOverlay ports).
#if LOAD_RESUME_RESET_EXTERNAL
    jsr tramp_load_resume_reset
#else
#import "load_resume_reset_cold.s"
#endif
#if CORE_ITEM_IMPORTED
    jsr inven_recalc_weight
#endif

    // The weapon/ring/ego bonuses player_calc_combat adds (pcc_eq_*) are not
    // saved: collect them before player_calc_stats and tier restore, since
    // OVL.ITEMS shares the tier's window on some ports.
#if HAL_PLATFORM_CHARGEN_ITEM_RECALC_TRAMPOLINE
    jsr tramp_item_recalc
#else
    jsr player_recalc_equipment
#endif

    // Recalculate derived stats from loaded base values + pcc_eq_*
    jsr player_calc_stats
    jsr player_calc_hp
#if HAL_PLATFORM_GENERATION_BUSY_NATIVE
    jsr hal_screen_clear_native
#else
    jsr hal_screen_clear
#endif

    // Reset transient tier metadata from any prior runtime state, then
    // load the correct tier for the resumed dungeon level. The save-file
    // load already owns visible status text, so suppress tier_load's transient
    // fallback message here just like overlay restore and generation do.
    jsr tier_invalidate_state
    jsr tier_restore_after_overlay
#if HAL_PLATFORM_MONSTER_CATALOG
    jsr catalog_refetch_slots
#endif
#if HAL_PLATFORM_ITEM_PICKUP_CACHE
    jsr item_pickup_cache_prewarm
#endif

    // Render the loaded level onto the cleared screen
	    jsr update_visibility
	    jsr viewport_update
	    jsr render_viewport
	    jsr status_draw

    // Loading/tier messages are transient. The screen redraw removed them
    // visually; reset the message state before printing the real resume text.
    jsr msg_clear

    // Welcome back message
    ldx #HSTR_SAVE_WELCOME
    jsr huff_print_msg


#if C64_TEST_SCRIPTED_SLOT2_LOAD_PRODUCT
c64_test_after_load_resume_game:
#endif
main_loop:
    tsx
    stx main_loop_sp
#if PLAYTEST_FAULT_STACK_LEAK
    // Playtester self-test only (`make playtest-selftest`): once the first
    // turn has passed, leak one stack byte per main-loop pass so the auditor's
    // command-prompt SP check must fire. Never defined in shipping builds.
    lda zp_turn_lo
    beq !pt_leak_done+
    pha
!pt_leak_done:
#endif
#if HAL_PLATFORM_GAME_LOOP_MAIN_LOOP_BEGIN
c128_town_move_diag_loop_top:
    jsr hal_platform_main_loop_begin
#endif
#if HAL_PLATFORM_LEVELUP_MAGIC_USES_TRAMPOLINE
    // Deferred level-up mana/spell recalc (combat_apply_levelup): once,
    // however many levels were gained; then show the new maximum mana.
    lsr levelup_magic_pending
    bcc !no_levelup_magic+
    jsr tramp_magic_recalc_mana
    jsr tramp_magic_check_new_spells
    jsr status_draw
!no_levelup_magic:
#endif
    // A disk prompt cleared the screen since the last pass: in a turn's
    // load, a command that took no turn, or the level-up recalc above, all
    // after the last render. Rebuild the view before the next command (a
    // Plus/4 playtest level-up left "Insert program disk" over the map).
    lsr disk_prompt_redraw_pending
    bcc !no_prompt_redraw+
    jsr ui_view_redraw_gameplay_view
!no_prompt_redraw:
#if C128_TEST_FORCE_DEATH
    jsr c128_test_force_death_hook
#endif
#if C64_TEST_SCRIPTED_SPELL
    lda c64_test_spell_return_pending
    beq !c64_test_spell_return_done+
    dec c64_test_spell_return_pending
    inc c64_test_spell_return_count
    lda c64_test_spell_return_count
    cmp #8
    bcc !c64_test_spell_return_done+
    jmp c64_test_spell_pass_sym
!c64_test_spell_return_done:
#endif
#if C64_TEST_SCRIPTED_SCROLL_SELECTOR
    lda c64_test_scroll_selector_return_pending
    beq !c64_test_scroll_selector_return_done+
    dec c64_test_scroll_selector_return_pending
    inc c64_test_scroll_selector_return_count
    lda c64_test_scroll_selector_return_count
    cmp #8
    bcc !c64_test_scroll_selector_return_done+
    jmp c64_test_scroll_selector_pass_sym
!c64_test_scroll_selector_return_done:
#endif
#if C64_TEST_SCRIPTED_DUNGEON_SPELL
    lda c64_test_spell_return_pending
    beq !c64_test_dungeon_spell_return_done+
    dec c64_test_spell_return_pending
    lda c64_test_spell_return_pending
    bne !c64_test_dungeon_spell_return_done+
    jsr c64_test_dungeon_spell_goal
    cmp c64_test_spell_success_count
    beq !c64_test_dungeon_spell_goal_met+
    bcs !c64_test_dungeon_spell_return_done+
!c64_test_dungeon_spell_goal_met:
    jmp c64_test_spell_pass_sym
!c64_test_dungeon_spell_return_done:
#endif
#if C64_TEST_SCRIPTED_DETECT_EVIL_PRODUCT
    jsr c64_test_detect_evil_keep_asleep
    lda c64_test_spell_return_pending
    beq !c64_test_detect_return_done+
    dec c64_test_spell_return_pending
    bne !c64_test_detect_return_done+
    jmp c64_test_spell_pass_sym     // the runner checks the marks are cleared here
!c64_test_detect_return_done:
#endif

#if C64_TEST_SCRIPTED_DUNGEON_SPELL
    jsr c64_test_force_spell_target_monster
#endif

    // --- Running continuation ---
    lda zp_run_dir
    cmp #$ff
    beq !not_running+

    // Confusion cancels running
    lda zp_eff_confuse
    beq !not_conf_run+
    jsr run_stop_running
    jmp !not_running+
!not_conf_run:
    // Running cancel is edge-like: ignore the initiating held key(s) until
    // the keyboard returns to neutral once, then any new keypress cancels.
    lda run_input_armed
    bne !run_cancel_check+
    jsr hal_input_any_key_held
    beq !run_arm_cancel+
    jmp run_continue_step       // Still holding initiating key: keep running
!run_arm_cancel:
    lda #1
    sta run_input_armed
    jsr input_run_cancel_reset
    jmp run_continue_step
!run_cancel_check:
    jsr hal_input_run_cancel_check  // Returns nonzero on a new cancel key edge
    bne !run_cancel+
    jmp run_continue_step

!run_cancel:
    jsr input_flush_run_cancel_buffer
    jsr run_stop_running
    lda #0
    sta run_input_armed
!not_running:
    // --- Auto-rest continuation ---
    lda auto_rest_active
    beq !not_auto_rest+
    jsr auto_rest_step_check
    bcs !auto_rest_do+
    jmp !auto_rest_stop+
!auto_rest_do:
    jsr hal_input_any_key_held
    bne !auto_rest_cancel+
    jmp cmd_rest
!auto_rest_cancel:
    jsr input_flush_run_cancel_buffer
!auto_rest_stop:
    lda #0
    sta auto_rest_active
    sta auto_rest_turns
    lda player_data + PL_FLAGS
    and #($ff - PLF_RESTING)
    sta player_data + PL_FLAGS
    jsr status_draw
!not_auto_rest:
    // --- Numeric repeat continuation ---
    lda repeat_cmd
    beq !not_repeat+
    jsr repeat_continue_check
    bcc !not_repeat+
    jmp !dispatch_cmd+
!not_repeat:
    // Paralysis check — skip input, just tick the turn
    lda zp_eff_paralyze
    beq !not_paralyzed+
    cmp #1
    bne !paralyzed_tick+
    // Last paralyzed turn: the counter runs out at the start of the turn and
    // the player acts before the monsters (VMS/Umoria order, TRN-011).
    jsr msg_clear
    dec zp_eff_paralyze
    ldx #HSTR_EFF_PARALYZE_END
    jsr huff_print_msg
    jmp !not_paralyzed+
!paralyzed_tick:
    // A paralyzed turn ends as any turn does (visibility, viewport, redraw,
    // status): the monsters' turn can move the player (a Lich's Teleport To),
    // and with the status line alone the map kept the old view and '@'
    // until the next command's full redraw (TURN_RENDER_CONTRACT: teleport
    // invalidates the scene at once; C64 Balrog playtest,
    // 2026-11-07: view_mismatch on DL29).
    jsr main_loop_snapshot_view
    jsr turn_post_action
    lda zp_game_flags
    and #$01
    beq !not_dead+
    jmp !player_died+
!not_dead:
#if C128_REAL_BOOT_DIAG
    jsr c128_stack_guard_begin
    .byte $93
#endif
#if C128_REAL_BOOT_DIAG
    jsr c128_stack_guard_check
    .byte $94
#endif
    jmp post_turn_update_visibility_after_action   // draws the status line too
!not_paralyzed:
    // Snapshot the pre-command player/view state once per main-loop
    // iteration so any later stationary command can safely use the shared
    // post-turn redraw helpers.
    jsr main_loop_snapshot_view
    jsr hal_input_get_command
#if HAL_PLATFORM_GAME_LOOP_PLAYER_MOVE_DIAG_LABELS
c128_town_move_diag_after_input_get_command:
#endif
#if PLATFORM_RUN_PREFIX_PARSER
    cmp #CMD_RUN
    bne !c128_run_prefix_done+
    jsr input_prepare_followup_key
    jsr hal_input_get_key
    jsr petscii_to_command
    cmp #CMD_MOVE_N
    bcc !c128_run_prefix_restart+
    cmp #CMD_MOVE_SE + 1
    bcs !c128_run_prefix_restart+
    clc
    adc #(CMD_RUN_N - CMD_MOVE_N)
    sta zp_input_cmd
    jmp !c128_run_prefix_done+
!c128_run_prefix_restart:
    jmp main_loop
!c128_run_prefix_done:
#endif

    cmp #CMD_REPEAT
    bne !not_repeat_prefix+
    lda #CMD_NONE
    sta zp_input_cmd
#if REPEAT_PREFIX_INLINE
    jsr repeat_parse_prefix
#else
    jsr tramp_repeat_parse_prefix
#endif
    lda zp_input_cmd
    cmp #CMD_NONE
    bne !dispatch_cmd+
    jmp main_loop
!not_repeat_prefix:

!dispatch_cmd:
    // --- Dispatch command ---

    // Save and quit (CTRL+X) or Quick-Save (SHIFT+S)?
    cmp #CMD_SAVE
    beq !do_save_cmd+
    cmp #CMD_QUICKSAVE
    beq !do_quicksave_cmd+
    jmp !not_save+
!do_quicksave_cmd:
    lda #SAVE_QFLAG_QUICK
    .byte $2c               // BIT abs skips next 2 bytes (`lda #0`)
!do_save_cmd:
    lda #0
    sta save_quick_flags
    lda zp_game_flags
    and #GAME_FLAG_WINNER
    beq !save_not_winner+
    jsr winner_print_save_blocked
!save_abort_jmp:
    jmp !save_return_view+
!save_not_winner:
    lda disk_setup_done
    bne !save_setup_ready+
    jsr save_mark_screen_dirty
#if HAL_PLATFORM_GAME_LOOP_MODAL_PERSIST
    jsr c128_modal_require_persist
#endif
    jsr tramp_disk_setup
    lda disk_setup_done
    beq !save_abort_jmp-
!save_setup_ready:
#if HAL_PLATFORM_GAME_LOOP_MODAL_PERSIST
    jsr c128_modal_save_game
#else
#if !BYPASS_SLOT_PROMPT && !C64_UNIT_TEST
    jsr save_prepare_slot_prompt
    bcs !save_abort_jmp-
#endif
    lda save_slot_index
    pha                         // preserve prior active slot across prompt/save
    bit save_quick_flags        // preserves A
    bpl !save_check_swap+
    tax                         // sets N from prior save_slot_index
    bmi !save_check_swap+
    lda save_quick_flags
    ora #SAVE_QFLAG_FAST
    sta save_quick_flags
!save_check_swap:
    jsr disk_prompt_save        // Swap to save disk if dual
#if !HAL_STORAGE_PROGRAM_MEDIA_ALWAYS_AVAILABLE && !C64_UNIT_TEST
#if HAL_STORAGE_SWAP_DISK_MODE_IS_3
    lda disk_mode
    cmp #3
#else
    lda disk_mode
    cmp #1
#endif
    bne !save_no_swap_dirty+
    jsr save_mark_screen_dirty
!save_no_swap_dirty:
#endif
    bit save_quick_flags
    bvs !save_fast_in_place+
    jsr save_mark_screen_dirty
#if HAL_PLATFORM_GAME_LOOP_SAVE_CLEARS_SCREEN
#if HAL_PLATFORM_SAVE_SLOT_NATIVE_COLS
    jsr hal_screen_clear_native
#else
    jsr ui_clear_full_screen_safe
#endif
    jsr ui_reset_message_state
#endif
#if !BYPASS_SLOT_PROMPT && !C64_UNIT_TEST
    jsr save_select_slot_prompt
#endif
#if C64_TEST_SCRIPTED_SLOT2_SAVE_PRODUCT
    lda save_slot_index
    cmp #1
    beq !slot2_save_selected+
    jmp c64_test_save_write_fail_input_sym
!slot2_save_selected:
#endif
#if C64_TEST_SCRIPTED_SLOT2_SAVE_PRODUCT
    jsr save_product_seed_secondary
#endif
    jmp !save_invoke+
!save_fast_in_place:
    jsr msg_clear
!save_invoke:
    jsr save_game
#if C64_TEST_SCRIPTED_SLOT2_SAVE_PRODUCT
c64_test_after_save_game:
#endif
    pla                         // restore prior save_slot_index on fail/cancel (preserves C)
    bcs !save_keep_slot+
    sta save_slot_index
!save_keep_slot:
#endif
    lda #0
    adc #0
    pha
#if !HAL_PLATFORM_GAME_LOOP_MODAL_PERSIST
#if PLATFORM_REQUIRES_MEDIA_PROBE
    jsr disk_prompt_game
#endif
    jsr disk_prompt_game_required // Swap back to game disk if dual
#if HAL_PLATFORM_GAME_LOOP_RUNTIME_RESYNC
    jsr hal_platform_runtime_resync
#endif
#endif
    pla
    ldx #0
    ldy save_quick_flags
    stx save_quick_flags
    cmp #0
    beq !save_return_main+
    tya
    bpl !save_exit_quit+
#if HAL_PLATFORM_GAME_LOOP_SAVE_RETURN_VIEW
    pha
    jsr hal_platform_runtime_resync
    pla
#endif
    and #SAVE_QFLAG_SCREEN_DIRTY
    ora disk_prompt_redraw_pending
    beq !quicksave_in_place+
    lda #0
    sta disk_prompt_redraw_pending
    jsr ui_view_redraw_gameplay_view
    jmp !quicksave_done_msg+
!quicksave_in_place:
    jsr msg_clear
#if HAL_PLATFORM_MONSTER_TURN_TRAMPOLINE
    jsr tramp_status_draw
#else
    jsr status_draw
#endif
!quicksave_done_msg:
    ldx #HSTR_SAVE_DONE
    jsr huff_print_msg
    jsr hal_input_wait_release
    jmp main_loop
!save_exit_quit:
    jmp !quit+
!save_return_main:
#if HAL_PLATFORM_GAME_LOOP_SAVE_RETURN_VIEW
    jmp !save_return_view_resync+
#else
    jsr ui_view_redraw_gameplay_view
    jmp main_loop
#endif
!save_return_view:
    lda #0
    sta save_quick_flags
#if HAL_PLATFORM_GAME_LOOP_MODAL_PERSIST
    jsr c128_modal_require_play
#endif
!save_return_view_resync:
#if HAL_PLATFORM_GAME_LOOP_SAVE_RETURN_VIEW
    jsr hal_platform_runtime_resync
    jsr hal_input_wait_release
#endif
    jmp ui_view_return_to_gameplay_view
!not_save:

    // Quit?
    cmp #CMD_QUIT
    bne !not_quit+
    lda zp_game_flags
    and #GAME_FLAG_WINNER
    beq !quit_not_winner+
    jmp player_retired
!quit_not_winner:
    // Quit without saving asks first (Umoria "Do you really want to quit?").
    ldx #HSTR_QUIT_CONFIRM
    jsr huff_print_msg
    jsr input_prepare_modal_dismiss_key  // a typed-ahead y (a move) must not answer
    jsr hal_input_get_key
    cmp #$59                // Y quits; any other key is no, as Umoria's get_check
    bne !quit_confirm_no+
    jmp !quit+
!quit_confirm_no:
    jsr msg_clear           // the answered question goes
    jmp main_loop           // no turn taken
!not_quit:

    // Movement? (CMD_MOVE_N through CMD_MOVE_SE = $01-$08)
    cmp #CMD_MOVE_N
    bcs !mv_hi_check+
    jmp !not_move+
!mv_hi_check:
    cmp #CMD_MOVE_SE + 1
    bcc !mv_cmd_ok+
    jmp !not_move+
!mv_cmd_ok:


    // Clear message before move so combat messages survive
    pha                         // Save command ID (A) — msg_clear clobbers A
    jsr msg_clear
    pla                         // Restore command ID for player_try_move

    // Try to move
#if HAL_PLATFORM_GAME_LOOP_PLAYER_MOVE_DIAG_LABELS
c128_town_move_diag_before_player_try_move:
#endif
    jsr player_try_move
#if HAL_PLATFORM_GAME_LOOP_PLAYER_MOVE_DIAG_LABELS
c128_town_move_diag_after_player_try_move:
#endif
    bcs !move_ok+
    jmp !move_blocked+
!move_ok:

    // Move or attack succeeded — run AI before render so screen
    // reflects post-AI monster positions (BUG-17 fix)
    // Only a move onto the square springs its trap: a melee turn leaves the
    // player where they stand (VMS move_char, carry -> hit_trap).
    lda player_move_relocated
    bne !move_check_trap+
    jsr repeat_stop
    jmp !move_no_trap+
!move_check_trap:
#if HAL_PLATFORM_RENDER_MOVE_BEFORE_AI
    jsr game_loop_render_relocation
#endif
    jsr trap_check_at_player
#if HAL_PLATFORM_GAME_LOOP_PLAYER_MOVE_DIAG_LABELS
c128_town_move_diag_after_trap_check:
#endif
    bcc !move_no_trap+
    jsr repeat_stop
    jmp !move_trap_fired+
!move_no_trap:
    jsr player_move_maybe_passive_search
!move_trap_fired:
    jsr turn_post_action_searchable_or_die
#if HAL_PLATFORM_GAME_LOOP_PLAYER_MOVE_DIAG_LABELS
c128_town_move_diag_after_turn_post_action:
#endif
    bcc !not_dead+
    jmp !player_died+
!not_dead:
#if HAL_PLATFORM_RENDER_MOVE_BEFORE_AI
    lda player_move_relocated
    beq !post_ai_vis+
    lda vis_room_revealed
    ora turn_scene_dirty
    ora zp_msg_flags
    beq !post_move+
!post_ai_vis:
#endif
    jsr game_loop_update_visibility_preserve_reveal
    jsr viewport_update

    // Did viewport scroll?
    lda zp_view_x
    cmp old_view_x
    bne !full_redraw+
    lda zp_view_y
    cmp old_view_y
    bne !full_redraw+

	    // Did a room get revealed?
	    lda vis_room_revealed
    bne !full_redraw+

	    // Did monsters or other scene elements move this turn?
	    lda turn_scene_dirty
    bne !scene_dirty_redraw+

    // No scroll, no room reveal, no remote scene changes — render local area around old+new position
    jsr render_local_area
    jmp !post_move+

!scene_dirty_redraw:
#if HAL_PLATFORM_GAME_LOOP_MAT_SCENE_DIRTY_FASTPATH
    // Cheap path iff the turn's dirt is provably already rendered
    // (mat_scene_dirty set); else full fallback.
    lda mat_scene_dirty
    beq scene_full_fallback
    jsr render_local_area
    jmp scene_post_move
#else
    jmp scene_dirty_check
#endif

!full_redraw:
#if HAL_PLATFORM_GAME_LOOP_SCROLL_DELTA_RENDER
	    lda turn_scene_dirty
    beq !full_not_scene_dirty+
	    jmp !full_draw_fallback+
!full_not_scene_dirty:
    jsr render_viewport_scroll_delta
    bcc !full_draw_fallback+
    // Scroll-delta path handled viewport shift; refresh local dynamic area.
    jsr render_local_area
    jmp !post_move+
!full_draw_fallback:
#endif
scene_full_fallback:
	    jsr render_viewport

!post_move:
scene_post_move:
    jsr try_store_entry
#if HAL_PLATFORM_GAME_LOOP_PLAYER_MOVE_DIAG_LABELS
c128_town_move_diag_before_status_draw:
#endif
#if C128_REAL_BOOT_DIAG
    jsr c128_stack_guard_begin
    .byte $95
#endif
    jsr status_draw
#if C128_REAL_BOOT_DIAG
    jsr c128_stack_guard_check
    .byte $96
#endif
#if HAL_PLATFORM_GAME_LOOP_PLAYER_MOVE_DIAG_LABELS
c128_town_move_diag_after_status_draw:
#endif
    jmp main_loop

!move_blocked:
    // Bump sound already played by player_try_move
    jmp repeat_stop_main_loop
!not_move:

    // Running? (CMD_RUN_N through CMD_RUN_SE = $25-$2c)
    cmp #CMD_RUN_N
    bcc !dispatch_discrete+
    cmp #CMD_RUN_SE + 1
    bcs !dispatch_discrete+
    jmp cmd_run

!dispatch_discrete:
    cmp #CMD_STAIRS_DN
    bcc !unknown_command+
    cmp #CMD_MSG_HISTORY + 1
    bcs !unknown_command+
    sec
    sbc #CMD_STAIRS_DN
    tax
#if C64_TEST_SCRIPTED_CHEST_OPEN_PRODUCT || PLUS4_TEST_SCRIPTED_CHEST_OPEN_PRODUCT
    cpx #(CMD_OPEN - CMD_STAIRS_DN)
    bne !product_not_open+
    lda #0
    jsr chest_product_stage_inc
!product_not_open:
#endif
    lda command_dispatch_lo,x
    sta zp_ptr0
    lda command_dispatch_hi,x
    sta zp_ptr0_hi
    ldy command_dispatch_mode,x
    beq !dd_direct+
    lda dd_post_hi - 1,y
    pha
    lda dd_post_lo - 1,y
    pha
    lda zp_ptr0_hi
    pha
    lda zp_ptr0
    pha
    jmp msg_clear
!dd_direct:
    jmp (zp_ptr0)

!unknown_command:
    // Unknown command — ignore
    jmp main_loop

.const DD_MODE_DIRECT = 0
.const DD_MODE_ACTION = 1
.const DD_MODE_REDRAW = 2
.const DD_MODE_MAIN   = 3
.const DD_MODE_TURN   = 4

dd_post_lo:
    .byte <(command_result_main_or_update_visibility - 1)
    .byte <(command_result_main_or_redraw_full - 1)
    .byte <(main_loop - 1)
    .byte <(post_turn_update_visibility_or_die - 1)
dd_post_hi:
    .byte >(command_result_main_or_update_visibility - 1)
    .byte >(command_result_main_or_redraw_full - 1)
    .byte >(main_loop - 1)
    .byte >(post_turn_update_visibility_or_die - 1)

command_dispatch_lo:
command_dispatch_lo_stairs_dn:
    .byte <cmd_stairs_dn
command_dispatch_lo_stairs_up:
    .byte <cmd_stairs_up
command_dispatch_lo_rest:
    .byte <cmd_rest
command_dispatch_lo_search:
    .byte <(do_search - 1)
command_dispatch_lo_open:
    .byte <cmd_open
command_dispatch_lo_close:
    .byte <cmd_close
command_dispatch_lo_pickup:
#if HAL_PLATFORM_ITEM_PICKUP_OVERLAY && !HAL_PLATFORM_ITEM_PICKUP_IN_MAIN
    .byte <(tramp_item_pickup - 1)
#else
    .byte <(item_pickup - 1)
#endif
command_dispatch_lo_drop:
#if ITEM_DROP_EXTERNAL
    .byte <(tramp_item_drop - 1)
#else
    .byte <(item_drop - 1)
#endif
command_dispatch_lo_inventory:
    .byte <cmd_inventory
command_dispatch_lo_equipment:
    .byte <cmd_show_equipment_view
command_dispatch_lo_wear:
#if HAL_PLATFORM_GAME_LOOP_ITEM_ACTIONS_TRAMPOLINED
    .byte <(tramp_item_wear - 1)
#else
    .byte <(item_wear - 1)
#endif
command_dispatch_lo_takeoff:
#if HAL_PLATFORM_GAME_LOOP_ITEM_ACTIONS_TRAMPOLINED
    .byte <(tramp_item_takeoff - 1)
#else
    .byte <(item_takeoff - 1)
#endif
command_dispatch_lo_eat:
#if HAL_PLATFORM_GAME_LOOP_ITEM_ACTIONS_TRAMPOLINED
    .byte <(tramp_item_eat - 1)
#else
    .byte <(item_eat - 1)
#endif
command_dispatch_lo_quaff:
#if HAL_PLATFORM_GAME_LOOP_ITEM_ACTIONS_TRAMPOLINED
    .byte <(tramp_item_quaff - 1)
#else
    .byte <(item_quaff - 1)
#endif
command_dispatch_lo_read:
    .byte <(tramp_item_read_scroll - 1)
command_dispatch_lo_aim:
    .byte <(tramp_item_aim_wand - 1)
command_dispatch_lo_use:
    .byte <(tramp_item_use_staff - 1)
command_dispatch_lo_cast:
#if HAL_PLATFORM_PLAYER_MAGIC_HELPERS_EXTERNAL
    .byte <(tramp_player_cast_spell - 1)
#else
    .byte <(player_cast_spell - 1)
#endif
command_dispatch_lo_pray:
#if HAL_PLATFORM_PLAYER_MAGIC_HELPERS_EXTERNAL
    .byte <(tramp_player_pray - 1)
#else
    .byte <(player_pray - 1)
#endif
command_dispatch_lo_char_info:
    .byte <cmd_show_character_view
command_dispatch_lo_exchange:
#if C64_TEST_SCRIPTED_EXCHANGE_PRODUCT || PLUS4_TEST_SCRIPTED_EXCHANGE_PRODUCT || C128_TEST_SCRIPTED_EXCHANGE_PRODUCT
    .byte <cmd_exchange
#else
    .byte <(tramp_item_exchange - 1)
#endif
command_dispatch_lo_recall:
    .byte <cmd_recall_view
command_dispatch_lo_look:
#if PLAYER_LOOK_EXTERNAL
    .byte <(tramp_do_look - 1)
#else
    .byte <(do_look - 1)
#endif
command_dispatch_lo_run:
    .byte <cmd_dispatch_ignore    // CMD_RUN meta-command unused
command_dispatch_lo_save:
    .byte <cmd_dispatch_ignore    // CMD_SAVE handled above
command_dispatch_lo_quit:
    .byte <cmd_dispatch_ignore    // CMD_QUIT handled above
command_dispatch_lo_help:
    .byte <cmd_show_help_view
command_dispatch_lo_version:
#if HAL_PLATFORM_LEGAL_VIEWER
    .byte <cmd_show_version_view
#else
    .byte <cmd_dispatch_ignore
#endif
command_dispatch_lo_run_n:
    .byte <cmd_dispatch_ignore    // CMD_RUN_N handled above
command_dispatch_lo_run_s:
    .byte <cmd_dispatch_ignore    // CMD_RUN_S handled above
command_dispatch_lo_run_w:
    .byte <cmd_dispatch_ignore    // CMD_RUN_W handled above
command_dispatch_lo_run_e:
    .byte <cmd_dispatch_ignore    // CMD_RUN_E handled above
command_dispatch_lo_run_nw:
    .byte <cmd_dispatch_ignore    // CMD_RUN_NW handled above
command_dispatch_lo_run_ne:
    .byte <cmd_dispatch_ignore    // CMD_RUN_NE handled above
command_dispatch_lo_run_sw:
    .byte <cmd_dispatch_ignore    // CMD_RUN_SW handled above
command_dispatch_lo_run_se:
    .byte <cmd_dispatch_ignore    // CMD_RUN_SE handled above
command_dispatch_lo_gain:
    .byte <(tramp_item_gain_spell - 1)
command_dispatch_lo_fire:
    .byte <(tramp_ranged_fire - 1)
command_dispatch_lo_throw:
    .byte <(tramp_throw_item - 1)
command_dispatch_lo_refuel:
    .byte <(tramp_item_refuel - 1)
command_dispatch_lo_bash:
    .byte <(tramp_bash_command - 1)
command_dispatch_lo_tunnel:
    .byte <(tramp_player_tunnel - 1)
command_dispatch_lo_wizard:
    .byte <cmd_wizard_entry
command_dispatch_lo_search_mode:
    .byte <cmd_search_mode
command_dispatch_lo_disarm:
    .byte <cmd_disarm
command_dispatch_lo_autorest:
    .byte <cmd_autorest
command_dispatch_lo_jam:
#if CMD_JAM_WRAPPER_CUSTOM
    .byte <cmd_jam
#elif CMD_JAM_EXTERNAL
    .byte <(tramp_cmd_jam - 1)
#else
    .byte <(door_jam_command - 1)
#endif
command_dispatch_lo_msg_history:
    .byte <cmd_show_help_view
command_dispatch_lo_end:
command_dispatch_hi:
command_dispatch_hi_stairs_dn:
    .byte >cmd_stairs_dn
command_dispatch_hi_stairs_up:
    .byte >cmd_stairs_up
command_dispatch_hi_rest:
    .byte >cmd_rest
command_dispatch_hi_search:
    .byte >(do_search - 1)
command_dispatch_hi_open:
    .byte >cmd_open
command_dispatch_hi_close:
    .byte >cmd_close
command_dispatch_hi_pickup:
#if HAL_PLATFORM_ITEM_PICKUP_OVERLAY && !HAL_PLATFORM_ITEM_PICKUP_IN_MAIN
    .byte >(tramp_item_pickup - 1)
#else
    .byte >(item_pickup - 1)
#endif
command_dispatch_hi_drop:
#if ITEM_DROP_EXTERNAL
    .byte >(tramp_item_drop - 1)
#else
    .byte >(item_drop - 1)
#endif
command_dispatch_hi_inventory:
    .byte >cmd_inventory
command_dispatch_hi_equipment:
    .byte >cmd_show_equipment_view
command_dispatch_hi_wear:
#if HAL_PLATFORM_GAME_LOOP_ITEM_ACTIONS_TRAMPOLINED
    .byte >(tramp_item_wear - 1)
#else
    .byte >(item_wear - 1)
#endif
command_dispatch_hi_takeoff:
#if HAL_PLATFORM_GAME_LOOP_ITEM_ACTIONS_TRAMPOLINED
    .byte >(tramp_item_takeoff - 1)
#else
    .byte >(item_takeoff - 1)
#endif
command_dispatch_hi_eat:
#if HAL_PLATFORM_GAME_LOOP_ITEM_ACTIONS_TRAMPOLINED
    .byte >(tramp_item_eat - 1)
#else
    .byte >(item_eat - 1)
#endif
command_dispatch_hi_quaff:
#if HAL_PLATFORM_GAME_LOOP_ITEM_ACTIONS_TRAMPOLINED
    .byte >(tramp_item_quaff - 1)
#else
    .byte >(item_quaff - 1)
#endif
command_dispatch_hi_read:
    .byte >(tramp_item_read_scroll - 1)
command_dispatch_hi_aim:
    .byte >(tramp_item_aim_wand - 1)
command_dispatch_hi_use:
    .byte >(tramp_item_use_staff - 1)
command_dispatch_hi_cast:
#if HAL_PLATFORM_PLAYER_MAGIC_HELPERS_EXTERNAL
    .byte >(tramp_player_cast_spell - 1)
#else
    .byte >(player_cast_spell - 1)
#endif
command_dispatch_hi_pray:
#if HAL_PLATFORM_PLAYER_MAGIC_HELPERS_EXTERNAL
    .byte >(tramp_player_pray - 1)
#else
    .byte >(player_pray - 1)
#endif
command_dispatch_hi_char_info:
    .byte >cmd_show_character_view
command_dispatch_hi_exchange:
#if C64_TEST_SCRIPTED_EXCHANGE_PRODUCT || PLUS4_TEST_SCRIPTED_EXCHANGE_PRODUCT || C128_TEST_SCRIPTED_EXCHANGE_PRODUCT
    .byte >cmd_exchange
#else
    .byte >(tramp_item_exchange - 1)
#endif
command_dispatch_hi_recall:
    .byte >cmd_recall_view
command_dispatch_hi_look:
#if PLAYER_LOOK_EXTERNAL
    .byte >(tramp_do_look - 1)
#else
    .byte >(do_look - 1)
#endif
command_dispatch_hi_run:
    .byte >cmd_dispatch_ignore
command_dispatch_hi_save:
    .byte >cmd_dispatch_ignore
command_dispatch_hi_quit:
    .byte >cmd_dispatch_ignore
command_dispatch_hi_help:
    .byte >cmd_show_help_view
command_dispatch_hi_version:
#if HAL_PLATFORM_LEGAL_VIEWER
    .byte >cmd_show_version_view
#else
    .byte >cmd_dispatch_ignore
#endif
command_dispatch_hi_run_n:
    .byte >cmd_dispatch_ignore
command_dispatch_hi_run_s:
    .byte >cmd_dispatch_ignore
command_dispatch_hi_run_w:
    .byte >cmd_dispatch_ignore
command_dispatch_hi_run_e:
    .byte >cmd_dispatch_ignore
command_dispatch_hi_run_nw:
    .byte >cmd_dispatch_ignore
command_dispatch_hi_run_ne:
    .byte >cmd_dispatch_ignore
command_dispatch_hi_run_sw:
    .byte >cmd_dispatch_ignore
command_dispatch_hi_run_se:
    .byte >cmd_dispatch_ignore
command_dispatch_hi_gain:
    .byte >(tramp_item_gain_spell - 1)
command_dispatch_hi_fire:
    .byte >(tramp_ranged_fire - 1)
command_dispatch_hi_throw:
    .byte >(tramp_throw_item - 1)
command_dispatch_hi_refuel:
    .byte >(tramp_item_refuel - 1)
command_dispatch_hi_bash:
    .byte >(tramp_bash_command - 1)
command_dispatch_hi_tunnel:
    .byte >(tramp_player_tunnel - 1)
command_dispatch_hi_wizard:
    .byte >cmd_wizard_entry
command_dispatch_hi_search_mode:
    .byte >cmd_search_mode
command_dispatch_hi_disarm:
    .byte >cmd_disarm
command_dispatch_hi_autorest:
    .byte >cmd_autorest
command_dispatch_hi_jam:
#if CMD_JAM_WRAPPER_CUSTOM
    .byte >cmd_jam
#elif CMD_JAM_EXTERNAL
    .byte >(tramp_cmd_jam - 1)
#else
    .byte >(door_jam_command - 1)
#endif
command_dispatch_hi_msg_history:
    .byte >cmd_show_help_view
command_dispatch_hi_end:

command_dispatch_mode:
    .byte DD_MODE_DIRECT        // CMD_STAIRS_DN
    .byte DD_MODE_DIRECT        // CMD_STAIRS_UP
    .byte DD_MODE_DIRECT        // CMD_REST
    .byte DD_MODE_TURN          // CMD_SEARCH
    .byte DD_MODE_DIRECT        // CMD_OPEN
    .byte DD_MODE_DIRECT        // CMD_CLOSE
    .byte DD_MODE_ACTION        // CMD_PICKUP
    .byte DD_MODE_REDRAW        // CMD_DROP
    .byte DD_MODE_DIRECT        // CMD_INVENTORY
    .byte DD_MODE_DIRECT        // CMD_EQUIPMENT
    .byte DD_MODE_REDRAW        // CMD_WEAR
    .byte DD_MODE_REDRAW        // CMD_TAKEOFF
    .byte DD_MODE_ACTION        // CMD_EAT
    .byte DD_MODE_ACTION        // CMD_QUAFF
    .byte DD_MODE_ACTION        // CMD_READ
    .byte DD_MODE_ACTION        // CMD_AIM
    .byte DD_MODE_ACTION        // CMD_USE
    .byte DD_MODE_ACTION        // CMD_CAST
    .byte DD_MODE_ACTION        // CMD_PRAY
    .byte DD_MODE_DIRECT        // CMD_CHAR_INFO
#if C64_TEST_SCRIPTED_EXCHANGE_PRODUCT || PLUS4_TEST_SCRIPTED_EXCHANGE_PRODUCT || C128_TEST_SCRIPTED_EXCHANGE_PRODUCT
    .byte DD_MODE_DIRECT        // CMD_EXCHANGE (fixture)
#else
    .byte DD_MODE_ACTION        // CMD_EXCHANGE
#endif
    .byte DD_MODE_DIRECT        // CMD_RECALL
    .byte DD_MODE_MAIN          // CMD_LOOK
    .byte DD_MODE_DIRECT        // CMD_RUN
    .byte DD_MODE_DIRECT        // CMD_SAVE
    .byte DD_MODE_DIRECT        // CMD_QUIT
    .byte DD_MODE_DIRECT        // CMD_HELP
    .byte DD_MODE_DIRECT        // CMD_VERSION
    .byte DD_MODE_DIRECT        // CMD_RUN_N
    .byte DD_MODE_DIRECT        // CMD_RUN_S
    .byte DD_MODE_DIRECT        // CMD_RUN_W
    .byte DD_MODE_DIRECT        // CMD_RUN_E
    .byte DD_MODE_DIRECT        // CMD_RUN_NW
    .byte DD_MODE_DIRECT        // CMD_RUN_NE
    .byte DD_MODE_DIRECT        // CMD_RUN_SW
    .byte DD_MODE_DIRECT        // CMD_RUN_SE
    .byte DD_MODE_ACTION        // CMD_GAIN
    .byte DD_MODE_ACTION        // CMD_FIRE
    .byte DD_MODE_ACTION        // CMD_THROW
    .byte DD_MODE_ACTION        // CMD_REFUEL
    .byte DD_MODE_ACTION        // CMD_BASH
    .byte DD_MODE_ACTION        // CMD_TUNNEL
    .byte DD_MODE_DIRECT        // CMD_WIZARD
    .byte DD_MODE_DIRECT        // CMD_SEARCH_MODE
    .byte DD_MODE_DIRECT        // CMD_DISARM
    .byte DD_MODE_DIRECT        // CMD_AUTOREST
#if CMD_JAM_WRAPPER_CUSTOM
    .byte DD_MODE_DIRECT        // CMD_JAM (custom wrapper)
#else
    .byte DD_MODE_ACTION        // CMD_JAM
#endif
    .byte DD_MODE_DIRECT        // CMD_MSG_HISTORY
command_dispatch_mode_end:

.assert "command dispatch lo count", command_dispatch_lo_end - command_dispatch_lo, CMD_MSG_HISTORY - CMD_STAIRS_DN + 1
.assert "command dispatch hi count", command_dispatch_hi_end - command_dispatch_hi, CMD_MSG_HISTORY - CMD_STAIRS_DN + 1
.assert "command dispatch mode count", command_dispatch_mode_end - command_dispatch_mode, CMD_MSG_HISTORY - CMD_STAIRS_DN + 1
.assert "CMD_STAIRS_DN dispatch index", command_dispatch_lo_stairs_dn - command_dispatch_lo, CMD_STAIRS_DN - CMD_STAIRS_DN
.assert "CMD_STAIRS_UP dispatch index", command_dispatch_lo_stairs_up - command_dispatch_lo, CMD_STAIRS_UP - CMD_STAIRS_DN
.assert "CMD_REST dispatch index", command_dispatch_lo_rest - command_dispatch_lo, CMD_REST - CMD_STAIRS_DN
.assert "CMD_SEARCH dispatch index", command_dispatch_lo_search - command_dispatch_lo, CMD_SEARCH - CMD_STAIRS_DN
.assert "CMD_OPEN dispatch index", command_dispatch_lo_open - command_dispatch_lo, CMD_OPEN - CMD_STAIRS_DN
.assert "CMD_CLOSE dispatch index", command_dispatch_lo_close - command_dispatch_lo, CMD_CLOSE - CMD_STAIRS_DN
.assert "CMD_PICKUP dispatch index", command_dispatch_lo_pickup - command_dispatch_lo, CMD_PICKUP - CMD_STAIRS_DN
.assert "CMD_DROP dispatch index", command_dispatch_lo_drop - command_dispatch_lo, CMD_DROP - CMD_STAIRS_DN
.assert "CMD_INVENTORY dispatch index", command_dispatch_lo_inventory - command_dispatch_lo, CMD_INVENTORY - CMD_STAIRS_DN
.assert "CMD_EQUIPMENT dispatch index", command_dispatch_lo_equipment - command_dispatch_lo, CMD_EQUIPMENT - CMD_STAIRS_DN
.assert "CMD_WEAR dispatch index", command_dispatch_lo_wear - command_dispatch_lo, CMD_WEAR - CMD_STAIRS_DN
.assert "CMD_TAKEOFF dispatch index", command_dispatch_lo_takeoff - command_dispatch_lo, CMD_TAKEOFF - CMD_STAIRS_DN
.assert "CMD_EAT dispatch index", command_dispatch_lo_eat - command_dispatch_lo, CMD_EAT - CMD_STAIRS_DN
.assert "CMD_QUAFF dispatch index", command_dispatch_lo_quaff - command_dispatch_lo, CMD_QUAFF - CMD_STAIRS_DN
.assert "CMD_READ dispatch index", command_dispatch_lo_read - command_dispatch_lo, CMD_READ - CMD_STAIRS_DN
.assert "CMD_AIM dispatch index", command_dispatch_lo_aim - command_dispatch_lo, CMD_AIM - CMD_STAIRS_DN
.assert "CMD_USE dispatch index", command_dispatch_lo_use - command_dispatch_lo, CMD_USE - CMD_STAIRS_DN
.assert "CMD_CAST dispatch index", command_dispatch_lo_cast - command_dispatch_lo, CMD_CAST - CMD_STAIRS_DN
.assert "CMD_PRAY dispatch index", command_dispatch_lo_pray - command_dispatch_lo, CMD_PRAY - CMD_STAIRS_DN
.assert "CMD_CHAR_INFO dispatch index", command_dispatch_lo_char_info - command_dispatch_lo, CMD_CHAR_INFO - CMD_STAIRS_DN
.assert "CMD_EXCHANGE dispatch index", command_dispatch_lo_exchange - command_dispatch_lo, CMD_EXCHANGE - CMD_STAIRS_DN
.assert "CMD_RECALL dispatch index", command_dispatch_lo_recall - command_dispatch_lo, CMD_RECALL - CMD_STAIRS_DN
.assert "CMD_LOOK dispatch index", command_dispatch_lo_look - command_dispatch_lo, CMD_LOOK - CMD_STAIRS_DN
.assert "CMD_RUN dispatch index", command_dispatch_lo_run - command_dispatch_lo, CMD_RUN - CMD_STAIRS_DN
.assert "CMD_SAVE dispatch index", command_dispatch_lo_save - command_dispatch_lo, CMD_SAVE - CMD_STAIRS_DN
.assert "CMD_QUIT dispatch index", command_dispatch_lo_quit - command_dispatch_lo, CMD_QUIT - CMD_STAIRS_DN
.assert "CMD_HELP dispatch index", command_dispatch_lo_help - command_dispatch_lo, CMD_HELP - CMD_STAIRS_DN
.assert "CMD_VERSION dispatch index", command_dispatch_lo_version - command_dispatch_lo, CMD_VERSION - CMD_STAIRS_DN
.assert "CMD_RUN_N dispatch index", command_dispatch_lo_run_n - command_dispatch_lo, CMD_RUN_N - CMD_STAIRS_DN
.assert "CMD_RUN_S dispatch index", command_dispatch_lo_run_s - command_dispatch_lo, CMD_RUN_S - CMD_STAIRS_DN
.assert "CMD_RUN_W dispatch index", command_dispatch_lo_run_w - command_dispatch_lo, CMD_RUN_W - CMD_STAIRS_DN
.assert "CMD_RUN_E dispatch index", command_dispatch_lo_run_e - command_dispatch_lo, CMD_RUN_E - CMD_STAIRS_DN
.assert "CMD_RUN_NW dispatch index", command_dispatch_lo_run_nw - command_dispatch_lo, CMD_RUN_NW - CMD_STAIRS_DN
.assert "CMD_RUN_NE dispatch index", command_dispatch_lo_run_ne - command_dispatch_lo, CMD_RUN_NE - CMD_STAIRS_DN
.assert "CMD_RUN_SW dispatch index", command_dispatch_lo_run_sw - command_dispatch_lo, CMD_RUN_SW - CMD_STAIRS_DN
.assert "CMD_RUN_SE dispatch index", command_dispatch_lo_run_se - command_dispatch_lo, CMD_RUN_SE - CMD_STAIRS_DN
.assert "CMD_GAIN dispatch index", command_dispatch_lo_gain - command_dispatch_lo, CMD_GAIN - CMD_STAIRS_DN
.assert "CMD_FIRE dispatch index", command_dispatch_lo_fire - command_dispatch_lo, CMD_FIRE - CMD_STAIRS_DN
.assert "CMD_THROW dispatch index", command_dispatch_lo_throw - command_dispatch_lo, CMD_THROW - CMD_STAIRS_DN
.assert "CMD_REFUEL dispatch index", command_dispatch_lo_refuel - command_dispatch_lo, CMD_REFUEL - CMD_STAIRS_DN
.assert "CMD_BASH dispatch index", command_dispatch_lo_bash - command_dispatch_lo, CMD_BASH - CMD_STAIRS_DN
.assert "CMD_TUNNEL dispatch index", command_dispatch_lo_tunnel - command_dispatch_lo, CMD_TUNNEL - CMD_STAIRS_DN
.assert "CMD_WIZARD dispatch index", command_dispatch_lo_wizard - command_dispatch_lo, CMD_WIZARD - CMD_STAIRS_DN
.assert "CMD_SEARCH_MODE dispatch index", command_dispatch_lo_search_mode - command_dispatch_lo, CMD_SEARCH_MODE - CMD_STAIRS_DN
.assert "CMD_DISARM dispatch index", command_dispatch_lo_disarm - command_dispatch_lo, CMD_DISARM - CMD_STAIRS_DN
.assert "CMD_AUTOREST dispatch index", command_dispatch_lo_autorest - command_dispatch_lo, CMD_AUTOREST - CMD_STAIRS_DN
.assert "CMD_JAM dispatch index", command_dispatch_lo_jam - command_dispatch_lo, CMD_JAM - CMD_STAIRS_DN
.assert "CMD_MSG_HISTORY dispatch index", command_dispatch_lo_msg_history - command_dispatch_lo, CMD_MSG_HISTORY - CMD_STAIRS_DN
.assert "CMD_STAIRS_DN hi dispatch index", command_dispatch_hi_stairs_dn - command_dispatch_hi, CMD_STAIRS_DN - CMD_STAIRS_DN
.assert "CMD_STAIRS_UP hi dispatch index", command_dispatch_hi_stairs_up - command_dispatch_hi, CMD_STAIRS_UP - CMD_STAIRS_DN
.assert "CMD_REST hi dispatch index", command_dispatch_hi_rest - command_dispatch_hi, CMD_REST - CMD_STAIRS_DN
.assert "CMD_SEARCH hi dispatch index", command_dispatch_hi_search - command_dispatch_hi, CMD_SEARCH - CMD_STAIRS_DN
.assert "CMD_OPEN hi dispatch index", command_dispatch_hi_open - command_dispatch_hi, CMD_OPEN - CMD_STAIRS_DN
.assert "CMD_CLOSE hi dispatch index", command_dispatch_hi_close - command_dispatch_hi, CMD_CLOSE - CMD_STAIRS_DN
.assert "CMD_PICKUP hi dispatch index", command_dispatch_hi_pickup - command_dispatch_hi, CMD_PICKUP - CMD_STAIRS_DN
.assert "CMD_DROP hi dispatch index", command_dispatch_hi_drop - command_dispatch_hi, CMD_DROP - CMD_STAIRS_DN
.assert "CMD_INVENTORY hi dispatch index", command_dispatch_hi_inventory - command_dispatch_hi, CMD_INVENTORY - CMD_STAIRS_DN
.assert "CMD_EQUIPMENT hi dispatch index", command_dispatch_hi_equipment - command_dispatch_hi, CMD_EQUIPMENT - CMD_STAIRS_DN
.assert "CMD_WEAR hi dispatch index", command_dispatch_hi_wear - command_dispatch_hi, CMD_WEAR - CMD_STAIRS_DN
.assert "CMD_TAKEOFF hi dispatch index", command_dispatch_hi_takeoff - command_dispatch_hi, CMD_TAKEOFF - CMD_STAIRS_DN
.assert "CMD_EAT hi dispatch index", command_dispatch_hi_eat - command_dispatch_hi, CMD_EAT - CMD_STAIRS_DN
.assert "CMD_QUAFF hi dispatch index", command_dispatch_hi_quaff - command_dispatch_hi, CMD_QUAFF - CMD_STAIRS_DN
.assert "CMD_READ hi dispatch index", command_dispatch_hi_read - command_dispatch_hi, CMD_READ - CMD_STAIRS_DN
.assert "CMD_AIM hi dispatch index", command_dispatch_hi_aim - command_dispatch_hi, CMD_AIM - CMD_STAIRS_DN
.assert "CMD_USE hi dispatch index", command_dispatch_hi_use - command_dispatch_hi, CMD_USE - CMD_STAIRS_DN
.assert "CMD_CAST hi dispatch index", command_dispatch_hi_cast - command_dispatch_hi, CMD_CAST - CMD_STAIRS_DN
.assert "CMD_PRAY hi dispatch index", command_dispatch_hi_pray - command_dispatch_hi, CMD_PRAY - CMD_STAIRS_DN
.assert "CMD_CHAR_INFO hi dispatch index", command_dispatch_hi_char_info - command_dispatch_hi, CMD_CHAR_INFO - CMD_STAIRS_DN
.assert "CMD_EXCHANGE hi dispatch index", command_dispatch_hi_exchange - command_dispatch_hi, CMD_EXCHANGE - CMD_STAIRS_DN
.assert "CMD_RECALL hi dispatch index", command_dispatch_hi_recall - command_dispatch_hi, CMD_RECALL - CMD_STAIRS_DN
.assert "CMD_LOOK hi dispatch index", command_dispatch_hi_look - command_dispatch_hi, CMD_LOOK - CMD_STAIRS_DN
.assert "CMD_RUN hi dispatch index", command_dispatch_hi_run - command_dispatch_hi, CMD_RUN - CMD_STAIRS_DN
.assert "CMD_SAVE hi dispatch index", command_dispatch_hi_save - command_dispatch_hi, CMD_SAVE - CMD_STAIRS_DN
.assert "CMD_QUIT hi dispatch index", command_dispatch_hi_quit - command_dispatch_hi, CMD_QUIT - CMD_STAIRS_DN
.assert "CMD_HELP hi dispatch index", command_dispatch_hi_help - command_dispatch_hi, CMD_HELP - CMD_STAIRS_DN
.assert "CMD_VERSION hi dispatch index", command_dispatch_hi_version - command_dispatch_hi, CMD_VERSION - CMD_STAIRS_DN
.assert "CMD_RUN_N hi dispatch index", command_dispatch_hi_run_n - command_dispatch_hi, CMD_RUN_N - CMD_STAIRS_DN
.assert "CMD_RUN_S hi dispatch index", command_dispatch_hi_run_s - command_dispatch_hi, CMD_RUN_S - CMD_STAIRS_DN
.assert "CMD_RUN_W hi dispatch index", command_dispatch_hi_run_w - command_dispatch_hi, CMD_RUN_W - CMD_STAIRS_DN
.assert "CMD_RUN_E hi dispatch index", command_dispatch_hi_run_e - command_dispatch_hi, CMD_RUN_E - CMD_STAIRS_DN
.assert "CMD_RUN_NW hi dispatch index", command_dispatch_hi_run_nw - command_dispatch_hi, CMD_RUN_NW - CMD_STAIRS_DN
.assert "CMD_RUN_NE hi dispatch index", command_dispatch_hi_run_ne - command_dispatch_hi, CMD_RUN_NE - CMD_STAIRS_DN
.assert "CMD_RUN_SW hi dispatch index", command_dispatch_hi_run_sw - command_dispatch_hi, CMD_RUN_SW - CMD_STAIRS_DN
.assert "CMD_RUN_SE hi dispatch index", command_dispatch_hi_run_se - command_dispatch_hi, CMD_RUN_SE - CMD_STAIRS_DN
.assert "CMD_GAIN hi dispatch index", command_dispatch_hi_gain - command_dispatch_hi, CMD_GAIN - CMD_STAIRS_DN
.assert "CMD_FIRE hi dispatch index", command_dispatch_hi_fire - command_dispatch_hi, CMD_FIRE - CMD_STAIRS_DN
.assert "CMD_THROW hi dispatch index", command_dispatch_hi_throw - command_dispatch_hi, CMD_THROW - CMD_STAIRS_DN
.assert "CMD_REFUEL hi dispatch index", command_dispatch_hi_refuel - command_dispatch_hi, CMD_REFUEL - CMD_STAIRS_DN
.assert "CMD_BASH hi dispatch index", command_dispatch_hi_bash - command_dispatch_hi, CMD_BASH - CMD_STAIRS_DN
.assert "CMD_TUNNEL hi dispatch index", command_dispatch_hi_tunnel - command_dispatch_hi, CMD_TUNNEL - CMD_STAIRS_DN
.assert "CMD_WIZARD hi dispatch index", command_dispatch_hi_wizard - command_dispatch_hi, CMD_WIZARD - CMD_STAIRS_DN
.assert "CMD_SEARCH_MODE hi dispatch index", command_dispatch_hi_search_mode - command_dispatch_hi, CMD_SEARCH_MODE - CMD_STAIRS_DN
.assert "CMD_DISARM hi dispatch index", command_dispatch_hi_disarm - command_dispatch_hi, CMD_DISARM - CMD_STAIRS_DN
.assert "CMD_AUTOREST hi dispatch index", command_dispatch_hi_autorest - command_dispatch_hi, CMD_AUTOREST - CMD_STAIRS_DN
.assert "CMD_JAM hi dispatch index", command_dispatch_hi_jam - command_dispatch_hi, CMD_JAM - CMD_STAIRS_DN
.assert "CMD_MSG_HISTORY hi dispatch index", command_dispatch_hi_msg_history - command_dispatch_hi, CMD_MSG_HISTORY - CMD_STAIRS_DN

cmd_dispatch_ignore:
    jmp main_loop

save_mark_screen_dirty:
    lda save_quick_flags
    ora #SAVE_QFLAG_SCREEN_DIRTY
    sta save_quick_flags
    rts

cmd_stairs_dn:
    jsr check_stairs_at_player
    cmp #9                  // Stairs down type
    bne !no_stairs+
!stairs_dn_ok:
    // Descend: increment dungeon level
    inc zp_player_dlvl
    lda zp_player_dlvl
    sta player_data + PL_DLEVEL
    // Update max depth if deeper than before
    cmp player_data + PL_MAX_DLVL
    bcc !dn_not_deeper+
    sta player_data + PL_MAX_DLVL
!dn_not_deeper:
    lda #0
    jsr stairs_generate_and_clear
    :MsgPrintStr(descend_str)
    jmp main_loop

cmd_stairs_up:
    jsr check_stairs_at_player
    cmp #10                 // Stairs up type
    bne !no_stairs+
!stairs_up_ok:
    // Ascend
    lda zp_player_dlvl
    beq !at_surface+
    dec zp_player_dlvl
    lda zp_player_dlvl
    sta player_data + PL_DLEVEL
    // Restock stores when returning to town
    bne !not_entering_town+
    jsr tramp_store_restock_all
!not_entering_town:
    lda #1
    jsr stairs_generate_and_clear
    :MsgPrintStr(ascend_str)
    jmp main_loop
!at_surface:
    :MsgPrintStr(at_surface_str)
    jmp main_loop
!no_stairs:
    :MsgPrintStr(no_stairs_str)
    jmp main_loop

stairs_generate_and_clear:
    sta level_entry_dir
    jmp level_change_generate_current

// level_change_generate_current — Shared tail after caller has already updated
// depth/max-depth/restock state and set level_entry_dir.
// Restores gameplay view and returns.
level_change_generate_current:
    jsr generation_busy_begin_if_dungeon_api
    jsr player_search_mode_off
    jsr repeat_stop
    lda #$ff
    sta zp_run_dir
    lda #0
    sta auto_rest_turns
    sta eff_detect_timer
    lda #OVL_DUNGEON_GEN
    jsr overlay_load
    jsr generation_busy_tick_api
    bcc !lcgc_ovl_ok+
    jmp game_loop_busy_abort_to_title
!lcgc_ovl_ok:
#if HAL_PLATFORM_GAME_LOOP_RUNTIME_RESYNC
    jsr hal_platform_runtime_resync
#endif
#if HAL_PLATFORM_TURBO_BURST_HOOKS
    jsr c64u_turbo_fast
#endif
    jsr tramp_level_generate
    jsr generation_busy_tick_api
    jsr tier_check_transition
#if HAL_PLATFORM_GAME_LOOP_RESTORE_GENERATION_OVERLAY
    jsr platform_restore_generation_overlay
#endif
    jsr monster_spawn_level
    jsr item_spawn_level
    jsr generation_busy_tick_api
#if C64_TEST_SCRIPTED_CHEST_OPEN_PRODUCT || PLUS4_TEST_SCRIPTED_CHEST_OPEN_PRODUCT
    lda #OVL_UI                   // Fixture parks in the UI overlay
    jsr overlay_load_no_kernal
    bcc !lcgc_product_gen_ready+
    lda #$ff
    sta chest_product_path_stage
    jmp !lcgc_product_setup_done+
!lcgc_product_gen_ready:
    jsr chest_product_setup
    jsr hal_platform_runtime_resync
!lcgc_product_setup_done:
#endif
#if C128_TEST_SCRIPTED_CHEST_OPEN_PRODUCT
    // C128 keeps the chest loot generator resident, so the deterministic
    // fixture needs no GEN window preload or runtime resync here.
    jsr chest_product_setup
#endif
#if PLUS4_TEST_SCRIPTED_BALROG_PRODUCT
    lda #OVL_UI                   // Balrog fixture parks in the UI overlay
    jsr overlay_load_no_kernal
    bcs !lcgc_balrog_done+
    jsr balrog_product_setup
    jsr hal_platform_runtime_resync
!lcgc_balrog_done:
#endif
#if C64_TEST_SCRIPTED_DUNGEON_SPELL
    jsr c64_test_force_spell_target_monster
#endif
#if C128_TEST_FORCE_DUNGEON_MELEE
    jsr c128_test_force_dungeon_melee
#endif
#if HAL_PLATFORM_ITEM_PICKUP_CACHE
    jsr item_pickup_cache_prewarm
#endif
#if !HAL_PLATFORM_WIZARD_JUMP_INLINE_PLAY
    lda wizard_level_jump_active
    beq !lcgc_keep_stack+
    ldx main_loop_sp
    txs
!lcgc_keep_stack:
#endif
    jsr update_visibility
    jsr generation_busy_end_api
#if HAL_PLATFORM_GENERATION_BUSY_NATIVE
    jsr hal_screen_clear_native
#else
    jsr hal_screen_clear
#endif
	    lda #0
	    sta zp_view_x
	    sta zp_view_y
	    sta zp_msg_flags
	    sta msg_row1_col
	    jsr viewport_update
	    jsr render_viewport
	    jsr hal_screen_unblank
#if C128_REAL_BOOT_DIAG
    jsr c128_stack_guard_begin
    .byte $97
#endif
    jsr status_draw
#if HAL_PLATFORM_TURBO_BURST_HOOKS
    jsr c64u_turbo_normal
#endif
#if C128_REAL_BOOT_DIAG
    jsr c128_stack_guard_check
    .byte $98
#endif
#if !HAL_PLATFORM_WIZARD_JUMP_INLINE_PLAY
    lda wizard_level_jump_active
    beq !lcgc_return+
    lda #0
    sta wizard_level_jump_active
    jmp main_loop
!lcgc_return:
#endif
    rts



#if HAL_PLATFORM_GAME_LOOP_RESTORE_GENERATION_OVERLAY
// tier_load reuses the $E000 overlay window for tier payloads. Restore the
// dungeon-generation overlay before any post-generation special-room helpers
// jump back into overlay-resident code.
platform_restore_generation_overlay:
    lda current_overlay
    cmp #OVL_DUNGEON_GEN
    beq !crgo_done+
    lda #OVL_DUNGEON_GEN
    jsr overlay_load
    bcc !crgo_loaded+
    jmp game_loop_busy_abort_to_title
!crgo_loaded:
    jsr hal_platform_runtime_resync
!crgo_done:
    rts
#endif

cmd_open:
    jsr msg_clear
    jsr get_direction_target
    bcc !open_no_turn+          // Invalid direction, no turn consumed
    jsr chest_open_route        // Chest at target -> chest overlay, else doors
    jsr chest_run_deferred      // Deferred chest summons + contents fulfillment
    bcc !open_no_turn+          // No door there, no turn consumed
    // Door opened or stuck — consume turn and re-render
    jmp post_turn_update_visibility_or_die
!open_no_turn:
    jmp repeat_stop_main_loop

// chest_open_route — Resident open-command pre-dispatch (docs/CHEST_DESIGN.md).
// A chest at the target tile routes to the chest overlay; anything else falls
// through to the existing door path. Placed via the platform ChestRouteSegment
// macros so tight ports can park it outside their full play payloads.
// Output: carry set = turn consumed, carry clear = no turn.
:ChestRouteSegment()
chest_open_route:
    jsr chest_find_at_df_target
    bcc !cor_door+
    jmp tramp_chest_open
!cor_door:
#if DOOR_OPEN_CLOSE_EXTERNAL
    jmp tramp_door_try_open
#else
    jmp door_try_open
#endif
:ChestRouteRestoreSegment()

cmd_close:
    jsr msg_clear
    jsr get_direction_target
    bcc !close_no_turn+
#if DOOR_OPEN_CLOSE_EXTERNAL
    jsr tramp_door_try_close
#else
    jsr door_try_close
#endif
    bcc !close_no_turn+
    // Door closed — consume turn and re-render
    jmp post_turn_update_visibility_or_die
!close_no_turn:
    jmp repeat_stop_main_loop

cmd_search_mode:
    jsr msg_clear
    lda player_data + PL_FLAGS
    and #PLF_SEARCHING
    beq !toggle_on+
    jsr player_search_mode_off
    :MsgPrintStr(search_mode_off_str)
    jmp !toggle_done+
!toggle_on:
    jsr player_search_mode_on
    :MsgPrintStr(search_mode_on_str)
!toggle_done:
    jsr status_draw
    jmp main_loop

cmd_rest:
    jsr msg_clear
    jmp post_turn_status_only_or_die

cmd_autorest:
    jsr msg_clear
    jsr player_search_mode_off
    jsr run_stop_running

    lda auto_rest_turns
    bne !autorest_timed+
    jsr auto_rest_check_recovered
    bcs !toggle_done-           // Already recovered: repaint Row 21 if Search* cleared.
    lda #1
    bne !autorest_arm+
!autorest_timed:
    lda #2
!autorest_arm:
    pha
    jsr hal_input_wait_release
    lda #0
    sta zp_disturb              // Discard stale disturbance from prior turns.
    pla
    sta auto_rest_active
    lda player_data + PL_FLAGS
    ora #PLF_RESTING
    sta player_data + PL_FLAGS
    jmp main_loop

cmd_inventory:
    lda #$ff
    sta piw_filter              // Show all items
    jmp cmd_show_inventory_view

// cmd_exchange — SHIFT+X: swap the primary and secondary weapons (VMS `x`).
// Carry set from item_exchange = a turn was taken; refusals are free.
#if C64_TEST_SCRIPTED_EXCHANGE_PRODUCT || PLUS4_TEST_SCRIPTED_EXCHANGE_PRODUCT || C128_TEST_SCRIPTED_EXCHANGE_PRODUCT
cmd_exchange:
    jsr exchange_product_stage
    jsr msg_clear
    jsr tramp_item_exchange
    jmp command_result_main_or_status_only
#endif

#if C64_TEST_SCRIPTED_SLOT2_SAVE_PRODUCT
// Save round-trip fixture (test builds only): the game is saved with a
// Dagger (+3,+4) (Defender) as the secondary weapon; slot 31 stays empty.
// tests/check_save_secondary.py finds it in the written file.
save_product_seed_secondary:
    ldx #0
    ldy #0
!spss_loop:
    lda spss_fields,y
    sta inv_item_id + EQUIP_SECONDARY,x
    txa
    clc
    adc #TOTAL_INV_SLOTS
    tax
    iny
    bcc !spss_loop-
    rts
spss_fields: .byte ITEM_SLOT_DAGGER, 1, 0, 3, 4, 0, IF_IDENTIFIED, ITEM_PAGE_DAGGER | EGO_DEFENDER
#endif
#if C64_TEST_SCRIPTED_SLOT2_LOAD_PRODUCT
// Inventory cells the load smokes read after a resume (no bytes).
.label save_product_secondary_id    = inv_item_id + EQUIP_SECONDARY
.label save_product_secondary_hit   = inv_to_hit + EQUIP_SECONDARY
.label save_product_secondary_dam   = inv_to_dam + EQUIP_SECONDARY
.label save_product_secondary_flags = inv_flags + EQUIP_SECONDARY
.label save_product_secondary_ego   = inv_ego + EQUIP_SECONDARY
.label save_product_ring2_id        = inv_item_id + EQUIP_RING2
#endif

#if C64_TEST_SCRIPTED_EXCHANGE_PRODUCT || PLUS4_TEST_SCRIPTED_EXCHANGE_PRODUCT || C128_TEST_SCRIPTED_EXCHANGE_PRODUCT
// Product-path fixture for SHIFT+X (test builds only). Press 1 wields a
// cursed Mace (+1,+0) with a Dagger (+3,+4) (Defender) as the secondary and
// zeroes the turn counter: VMS refuses it with no turn. Press 2 records that
// refusal, then lifts the curse: the swap takes one turn.
exchange_product_stage:
    ldx exchange_product_presses
    inc exchange_product_presses
    txa
    bne !xps_second+
    stx zp_turn_lo
    stx zp_turn_hi
    tay
!xps_seed:                              // the 8 fields of slots 22 and 32
    lda xps_primary,y
    sta inv_item_id + EQUIP_WEAPON,x
    lda xps_secondary,y
    sta inv_item_id + EQUIP_SECONDARY,x
    txa
    clc
    adc #TOTAL_INV_SLOTS
    tax
    iny
    bcc !xps_seed-
    rts
!xps_second:
    lda zp_turn_lo
    sta exchange_product_refused_turns
    lda inv_item_id + EQUIP_WEAPON
    sta exchange_product_refused_primary
    lda #IF_IDENTIFIED
    sta inv_flags + EQUIP_WEAPON
    rts
exchange_product_presses:         .byte 0
exchange_product_refused_turns:   .byte $ff
exchange_product_refused_primary: .byte $ff
// id, qty, p1, to_hit, to_dam, to_ac, flags, ego
xps_primary:   .byte ITEM_SLOT_MACE, 1, 0, 1, 0, 0, IF_IDENTIFIED | IF_CURSED, ITEM_PAGE_MACE
xps_secondary: .byte ITEM_SLOT_DAGGER, 1, 0, 3, 4, 0, IF_IDENTIFIED, ITEM_PAGE_DAGGER | EGO_DEFENDER
.label exchange_product_primary_id   = inv_item_id + EQUIP_WEAPON
.label exchange_product_primary_ego  = inv_ego + EQUIP_WEAPON
.label exchange_product_secondary_id = inv_item_id + EQUIP_SECONDARY
.label exchange_product_secondary_hit = inv_to_hit + EQUIP_SECONDARY
.label exchange_product_ring2_id     = inv_item_id + EQUIP_RING2
#if PLUS4_TEST_SCRIPTED_EXCHANGE_PRODUCT
// Screen cells the smoke reads (no bytes): "Primary: Dagger" on row 0,
// "Secondary: Mace" on row 1.
.label exchange_product_r0c0  = SCREEN_RAM + 0
.label exchange_product_r0c9  = SCREEN_RAM + 9
.label exchange_product_r1c0  = SCREEN_RAM + SCREEN_COLS
.label exchange_product_r1c11 = SCREEN_RAM + SCREEN_COLS + 11
#endif
#if C64_TEST_SCRIPTED_EXCHANGE_PRODUCT
// Hand-written expectations for the two report lines (VMS order: Primary,
// then Secondary; the ego suffix follows the name, then the bonuses).
exchange_product_expect_row0: .text "Primary: Dagger (Defender) (+3,+4)" ; .byte 0
exchange_product_expect_row1: .text "Secondary: Mace (+1,+0)" ; .byte 0
#endif
#endif

cmd_disarm:
    jsr msg_clear
#if DISARM_COMMAND_EXTERNAL
    jsr tramp_disarm_command
#else
    jsr disarm_command
#endif
    jsr chest_run_pending_summons  // Deferred chest summoning-trap spawns
    jmp command_result_main_or_update_visibility

#if CMD_JAM_WRAPPER_CUSTOM
:CmdJamWrapperSegment()
cmd_jam:
    jsr msg_clear
#if CMD_JAM_EXTERNAL
    jsr tramp_cmd_jam
#else
    jsr door_jam_command
#endif
    jmp command_result_main_or_update_visibility
:CmdJamWrapperRestoreSegment()
#endif

cmd_run:
    pha                         // Save command ID — msg_clear clobbers A
    jsr msg_clear
    pla
    sec
    sbc #CMD_RUN_N              // Direction index 0-7
    sta zp_run_dir
    lda #0
    sta run_input_armed
    jsr input_run_cancel_reset
    jsr run_initialize
    jmp run_step                // Take first step

run_stop_running:
    lda #0
    sta run_count
    lda #$ff
    sta zp_run_dir
#if HAL_PLATFORM_GAME_LOOP_RUN_STOP_RESET_INPUT
    jmp input_run_cancel_reset
#else
    rts
#endif

run_continue_step:
    jsr run_continue
    bcc run_step
run_stop_main_loop:
    jsr run_stop_running
    jmp main_loop

// ============================================================
// run_step — Execute one step of corridor running
// ============================================================
run_step:
    // Save positions before move for dirty render
    jsr main_loop_snapshot_view
    lda #0
    sta zp_disturb              // Discard stale disturbance before this run step.

    // Convert running direction to movement command
    ldx zp_run_dir
    inx
    txa

	    // Try to move
	    jsr player_try_move
	    bcs !run_move_ok+
    jmp !run_blocked+           // Wall → stop, no turn consumed
!run_move_ok:
    lda player_move_relocated
    beq !run_stop_move+         // Unseen-monster attack consumed the turn.

	    // Check trap
	    jsr msg_clear
#if HAL_PLATFORM_RENDER_MOVE_BEFORE_AI
    jsr game_loop_render_relocation
#endif
	    jsr trap_check_at_player
    bcs !run_trap_stop+         // Trap fired → stop, turn consumed

    // Town store doors are floor-position metadata, not tile types.
    lda zp_player_dlvl
    bne !run_not_store+
    jsr check_player_on_store_door
    bcs !run_stop_move+
!run_not_store:

	    // UMoria evaluates newly adjacent squares after each successful move.
	    jsr run_area_affect
	    bcc !run_keep_step+
!run_stop_move:
    jsr run_stop_running
!run_keep_step:
	    // Run AI before render (BUG-17 fix)
    jsr player_move_maybe_passive_search
    jsr turn_post_action_searchable_or_die
    bcc !not_dead+
    jmp !player_died+
!not_dead:
#if HAL_PLATFORM_RENDER_MOVE_BEFORE_AI
    lda player_move_relocated
    beq !run_post_ai_vis+
    lda vis_room_revealed
    ora turn_scene_dirty
    ora zp_msg_flags
    beq !run_post+
!run_post_ai_vis:
#endif
    jsr game_loop_update_visibility_preserve_reveal
    jsr viewport_update

    // Check for viewport scroll or room reveal
	    lda zp_view_x
	    cmp old_view_x
    bne !run_full_redraw+
	    lda zp_view_y
	    cmp old_view_y
    bne !run_full_redraw+
	    lda vis_room_revealed
    ora turn_scene_dirty
    bne !run_full_redraw+

!run_local:
	    jsr render_local_area
	    jmp !run_post+

!run_full_redraw:
#if HAL_PLATFORM_GAME_LOOP_SCROLL_DELTA_RENDER
	    lda turn_scene_dirty
    bne !run_full_fallback+
	    jsr render_viewport_scroll_delta
	    bcc !run_full_fallback+
	    jsr render_local_area
	    jmp !run_post+
!run_full_fallback:
#endif
	    jsr render_viewport

!run_post:
    lda zp_run_dir
    cmp #$ff
    bne !run_active_post+
    jmp scene_post_move
!run_active_post:
    jsr status_draw
    lda zp_msg_flags
    ora zp_disturb
    beq !run_keep_running+
    jsr run_stop_running
!run_keep_running:
    jmp main_loop

!run_blocked:
    jmp run_stop_main_loop

!run_trap_stop:
    jsr run_stop_running
    jsr turn_post_action_searchable_or_die
    bcc !not_dead+
    jmp !player_died+
!not_dead:
    jsr update_visibility
    jmp vp_render_status_loop

try_store_entry:
    lda zp_player_dlvl
    bne !no_store+
    jsr check_player_on_store_door
    bcc !no_store+
    sta zp_store_idx
    jsr repeat_stop
    jsr tramp_store_enter
    jsr viewport_update
    jmp render_viewport
!no_store:
    rts

#if !HAL_PLATFORM_GAME_LOOP_VISIBILITY_PRESERVE_REVEAL_EXTERNAL
.label game_loop_update_visibility_preserve_reveal = update_visibility
#endif

player_died:
!player_died:
    lda zp_death_source
    sta death_source_saved

    // Render current positions before showing death message (BUG-46 fix).
    // All death paths skip the normal post-AI render, leaving stale monster
	    // positions on screen. Render now so the killing blow is visible.
	    jsr viewport_update
	    jsr render_viewport

    // Show "YOU HAVE BEEN SLAIN." with -more- BEFORE disk I/O
    // so the player isn't staring at a frozen screen during file ops
    lda #<slain_str
    ldy #>slain_str
    jsr msg_print_ay
    jsr msg_show_more
#if HAL_INPUT_MORE_WAITS_RELEASE
    jsr hal_input_wait_release
#endif
    jsr hal_input_get_key

    // Now do disk I/O (player sees -more- prompt, knows they died)
game_over_finish:
    jsr game_over_prepare_for_disk_io
    bcs !pd_skip_disk_io+
    jsr game_over_save_and_show
    jmp !quit+
!pd_skip_disk_io:
    jsr tramp_game_over_disk_setup_failed
    lda death_source_saved
    sta zp_death_source
    jsr tramp_game_over
    jsr input_get_modal_dismiss_key
!quit:
    jmp game_over_prompt    // Platform hook returns to title/menu.

player_retired:
#if !HAL_PLATFORM_RETIREMENT_BONUS_IN_OVERLAY
    jsr winner_apply_retirement_bonus
#endif
    jsr tramp_winner_royal
    lda #DEATH_ALIVE
    sta death_source_saved
    sta zp_death_source
    jmp game_over_finish

game_over_prepare_for_disk_io:
    lda disk_setup_done
    bne !configured+
#if PLATFORM_GAME_OVER_DISK_SETUP_JUMP
    jmp tramp_game_over_disk_setup
#else
    jmp tramp_game_over_disk_setup
!configured:
    jsr tramp_game_over_prepare
    clc
    rts
#endif
#if PLATFORM_GAME_OVER_DISK_SETUP_JUMP
!configured:
    clc
    rts
#endif

game_over_save_and_show:
    jsr disk_prompt_save        // Swap to save disk if dual
    jsr player_sync_from_zp
#if PLATFORM_COPY_DEATH_SOURCE
    lda death_source_saved
    sta zp_death_source
#endif
    jsr tramp_game_over_run     // Score, hiscore load/insert/save, death screen
    jsr input_get_modal_dismiss_key
#if HAL_PLATFORM_GAME_OVER_SKIP_DISK_PROMPT_WHEN_CACHED
    jmp hal_storage_game_over_disk_prompt_game
#else
    jmp disk_prompt_game        // Swap back to game disk if dual
#endif

winner_print_save_blocked:
    lda #<winner_save_blocked_str
    ldy #>winner_save_blocked_str
    jmp msg_print_ay

#import "ui_restore.s"
#import "game_loop_helpers.s"

:RepeatLoopSegment()
repeat_stop_main_loop:
    jsr repeat_stop
    jmp main_loop

// auto_rest_check_recovered — Carry set if HP and mana are both full.
auto_rest_check_recovered:
    lda zp_player_hp_hi
    cmp zp_player_mhp_hi
    bne !not_recovered+
    lda zp_player_hp_lo
    cmp zp_player_mhp_lo
    bne !not_recovered+
    lda zp_player_mp
    cmp zp_player_mmp
    bne !not_recovered+
    sec
    rts
!not_recovered:
    clc
    rts

// auto_rest_should_stop — Carry set if auto-rest must stop: recovered, or
// its own rest turn printed a message or raised zp_disturb (TRN-014).
auto_rest_should_stop:
    jsr auto_rest_check_recovered
    bcs !done+                  // Recovered: carry set = stop

    lda zp_msg_flags
    ora zp_disturb
    cmp #1                      // Any stop event: carry set = stop
!done:
    rts

// auto_rest_step_check — Carry set if auto-rest should take another rest turn.
auto_rest_step_check:
    lda auto_rest_active
    cmp #2
    beq !arsc_timed+
    jsr auto_rest_should_stop
    bcs !arsc_stop+
    sec
    rts
!arsc_timed:
    lda zp_msg_flags
    ora zp_disturb
    bne !arsc_stop+
    lda auto_rest_turns
    beq !arsc_stop+
    dec auto_rest_turns
    sec
    rts
!arsc_stop:
    clc
    rts

repeat_stop:
    lda #0
    sta repeat_cmd
    sta repeat_flags
    lda #$ff
    sta repeat_dir_idx
    lda #1
    sta zp_input_count
    clc
    rts

repeat_continue_check:
    lda zp_eff_paralyze
    ora zp_eff_confuse
    ora zp_disturb
    bne !rcc_stop+
    dec zp_input_count
    beq !rcc_stop+

    bit repeat_flags
    bmi !rcc_dir_chk+
    lda zp_msg_flags
    bne !rcc_stop+
    beq !rcc_chk_cancel+
!rcc_dir_chk:
    lda zp_player_x
    cmp old_player_x
    bne !rcc_stop+
    lda zp_player_y
    cmp old_player_y
    bne !rcc_stop+
    bit repeat_flags
    bvs !rcc_chk_cancel+
    jsr df_target_row_ptr
    :MapRead_ptr0_y()
    cmp repeat_target_tile
    bne !rcc_stop+
!rcc_chk_cancel:
    lda run_input_armed
    bne !rcc_armed+
    jsr hal_input_any_key_held
    bne !rcc_go+
    lda #1
    sta run_input_armed
    jsr input_run_cancel_reset
    jmp !rcc_go+
!rcc_armed:
    jsr hal_input_run_cancel_check
    beq !rcc_go+
    jsr input_flush_run_cancel_buffer
!rcc_stop:
    jmp repeat_stop
!rcc_go:
    jsr main_loop_snapshot_view
    lda #0
    sta zp_disturb
    lda repeat_cmd
    sec
    rts
:RepeatLoopRestoreSegment()

#import "repeat_prefix_cold.s"

// ============================================================
// String data — gameplay strings (MUST stay below $C000)
// ============================================================

#if !PRESS_KEY_STR_EXTERNAL
press_key_str:
    .text "Press any key" ; .byte 0
#endif

#if !WELCOME_STR_EXTERNAL
welcome_str:
    .text "Welcome to Moria! ?=help. Shift+Q=quit." ; .byte 0
#endif
#if !GAME_LOOP_LOW_DATA_EXTERNAL
winner_save_blocked_str:
    .text "Winner: Shift+Q to claim victory." ; .byte 0
#endif

#if !GAME_LOOP_NAV_STRINGS_EXTERNAL
search_mode_on_str:
    .text "Search mode on." ; .byte 0

search_mode_off_str:
    .text "Search mode off." ; .byte 0

descend_str:
    .text "You descend the staircase." ; .byte 0

ascend_str:
    .text "You ascend the staircase." ; .byte 0

at_surface_str:
    .text "You are already at the surface." ; .byte 0
#endif

#if !GAME_LOOP_NO_STAIRS_STR_EXTERNAL
no_stairs_str:
    .text "You see no stairs here." ; .byte 0
#endif

#if !GAME_LOOP_LOW_DATA_EXTERNAL
slain_str:
    .text "You have been slain." ; .byte 0

death_source_saved:
    .byte 0

// Recall command variables
recall_prompt_str: .text "Recall which? " ; .byte 0
recall_query_sc:   .byte 0             // Screen code of typed letter
recall_found_type: .byte 0             // Creature type index found
recall_last_sc:    .byte 0             // Screen code of last recall shown (0 = none)
recall_last_idx:   .byte 0             // Creature index last shown (for cycling)
run_input_armed:   .byte 0             // Running cancel armed after first neutral scan
auto_rest_active:  .byte 0             // Auto-rest is repeating ordinary rest turns
#endif

#if C128_TEST_FORCE_DUNGEON_MELEE
.segment Default
c128_test_force_dungeon_melee_pending: .byte 1

c128_test_force_dungeon_melee:
    lda c128_test_force_dungeon_melee_pending
    beq !ctfdm_done+
    lda zp_player_dlvl
    beq !ctfdm_done+

    lda zp_player_y
    sta c128_test_force_melee_y
    lda zp_player_x
    clc
    adc #1
    sta c128_test_force_melee_x

    lda c128_test_force_melee_x
    ldy c128_test_force_melee_y
    jsr monster_find_at
    bcc !ctfdm_clear_tile+
    jsr monster_remove

!ctfdm_clear_tile:
    ldx c128_test_force_melee_y
    jsr map_row_ptr0_x
    ldy c128_test_force_melee_x
    :MapRead_ptr0_y()
    and #TILE_FLAG_MASK & (~FLAG_OCCUPIED & $ff)
    :MapWrite_ptr0_y()

    lda c128_test_force_melee_x
    sta ms_spawn_x
    lda c128_test_force_melee_y
    sta ms_spawn_y
    lda #0
    jsr monster_spawn_one
    bcc !ctfdm_done+

    lda #0
    sta c128_test_force_dungeon_melee_pending
    jsr monster_get_ptr
    ldy #MX_SLEEP_CUR
    lda #0
    sta (zp_ptr0),y
    ldy #MX_FLAGS
    lda #MF_AWAKE | MF_PROVOKED
    sta (zp_ptr0),y
    ldy #MX_HP_LO
    lda #$ff
    sta (zp_ptr0),y
    ldy #MX_HP_HI
    lda #0
    sta (zp_ptr0),y
!ctfdm_done:
    rts

c128_test_force_melee_x: .byte 0
c128_test_force_melee_y: .byte 0
:ResidentPlaySegment()
#endif

#if !CALC_DIG_EXTERNAL
#import "calc_dig_cold.s"
#endif

// ============================================================
// roll_tool_ego_check — Handle ego roll for digging tools
// Called from roll_ego_type ($F000) via JMP when category != ICAT_WEAPON.
// A = category value from it_category lookup
// Returns: A = ego type (0, 1, or 2)
// Clobbers: A, X
// ============================================================
#if ROLL_TOOL_EGO_SEGMENT_CUSTOM
:RollToolEgoSegment()
#endif
roll_tool_ego_check:
    // A has the category value. ICAT_DIGGING = 0.
    cmp #ICAT_DIGGING           // Re-test A (flags stale from prior CMP in roll_ego_type)
    bne !rtc_zero+              // category != 0 → not a digging tool
    // It IS a digging tool — roll ego based on dungeon level
    lda zp_player_dlvl
    cmp #10
    bcc !rtc_zero+              // DL < 10 → basic only (ego=0)
    lda #100
    jsr rng_range               // [0, 99]
    cmp #10
    bcc !rtc_ego2+              // 10% → check for Dwarven (ego=2)
    cmp #35
    bcc !rtc_ego1+              // 25% → Gnomish/Orcish (ego=1)
!rtc_zero:
    lda #0                      // 65% → basic
    rts
!rtc_ego2:
    lda zp_player_dlvl
    cmp #20
    bcc !rtc_ego1+              // DL 10-19 can't get ego=2, downgrade to ego=1
    lda #2
    rts
!rtc_ego1:
    lda #1
    rts
#if ROLL_TOOL_EGO_SEGMENT_CUSTOM
:RollToolEgoRestoreSegment()
#endif

// ============================================================
// put_tool_ego_prefix — Print ego prefix for digging tools
// Input: A = ego (1 or 2), X = ITEM_SLOT_PICK or ITEM_SLOT_SHOVEL
// Output: prefix string printed to screen (e.g., "Gnomish ")
// Clobbers: A, X, Y, zp_ptr0
// ============================================================
put_tool_ego_prefix:
    .assert "Pick precedes Shovel on Page 0", ITEM_SHOVEL == ITEM_PICK + 1 && ITEM_PAGE_PICK == 0 && ITEM_PAGE_SHOVEL == 0, true
    // Compute index = (type - ITEM_SLOT_PICK) * 2 + (ego - 1)
    and #EGO_ID_MASK
    sec
    sbc #1                      // ego - 1 (0 or 1)
    sta ptep_temp
    txa
    sec
    sbc #ITEM_SLOT_PICK         // type - Pick (0=Pick, 1=Shovel)
    asl                         // * 2
    clc
    adc ptep_temp               // + (ego - 1) → index 0-3
    tax
    lda tool_ego_prefix_lo,x
    sta zp_ptr0
    lda tool_ego_prefix_hi,x
    sta zp_ptr0_hi
    jmp hal_screen_put_string       // Print prefix (e.g., "Dwarven ")

#if !GAME_LOOP_LOW_DATA_EXTERNAL
ptep_temp: .byte 0

// Prefix strings (screen codes, null-terminated)
ego_tool_prefix_gnomish: .text "Gnomish " ; .byte 0
ego_tool_prefix_orcish:  .text "Orcish " ; .byte 0
ego_tool_prefix_dwarven: .text "Dwarven " ; .byte 0

// Prefix lookup table — indexed 0-3
// Index: (type - ITEM_SLOT_PICK)*2 + (ego-1)
//   0 = Pick ego=1   → Orcish
//   1 = Pick ego=2   → Dwarven
//   2 = Shovel ego=1 → Gnomish
//   3 = Shovel ego=2 → Dwarven
tool_ego_prefix_lo:
    .byte <ego_tool_prefix_orcish,  <ego_tool_prefix_dwarven
    .byte <ego_tool_prefix_gnomish, <ego_tool_prefix_dwarven
tool_ego_prefix_hi:
    .byte >ego_tool_prefix_orcish,  >ego_tool_prefix_dwarven
    .byte >ego_tool_prefix_gnomish, >ego_tool_prefix_dwarven
#endif

// ============================================================
// banked_ego_put_suffix — Write ego suffix to screen via ITEM.CAT
// Input: A = ego byte (page_bit | ego_id; 0 = no ego)
// Clobbers: A, X, Y, zp_ptr0
// ============================================================
banked_ego_put_suffix:
    and #EGO_ID_MASK
    beq !beps_done+
    cmp #EGO_TYPE_COUNT
    bcs !beps_done+
    jsr item_cat_decode_ego     // zp_ptr0/hi -> decoded ego suffix in item_name_decode_buf
    jmp hal_screen_put_string
!beps_done:
    rts

#if HAL_PLATFORM_RENDER_MOVE_BEFORE_AI
#if GAME_LOOP_RELOC_SEGMENT_CUSTOM
:GameLoopRelocSegment()
#endif
// game_loop_render_relocation — On 24-col / bank-swapped displays (VIC-20 280K),
// render the player's relocation (visibility, scroll, room reveal, @ move)
// before traps and monster_ai_tick can print combat messages or pause on -MORE-.
game_loop_render_relocation:
    jsr game_loop_update_visibility_preserve_reveal
    jsr viewport_update
    lda zp_view_x
    cmp old_view_x
    bne !glrr_full+
    lda zp_view_y
    cmp old_view_y
    bne !glrr_full+
    lda vis_room_revealed
    bne !glrr_full+
    jsr render_local_area
    jmp !glrr_snap+
!glrr_full:
    jsr render_viewport
    lda #0
    sta vis_room_revealed
!glrr_snap:
#if HAL_PLATFORM_INPUT_POLL_TICK
    jsr hal_input_poll_tick
#endif
    jmp main_loop_snapshot_view
#if GAME_LOOP_RELOC_SEGMENT_CUSTOM
:GameLoopRelocRestoreSegment()
#endif
#endif
