.pc = $0801 "BASIC Stub"
:BasicUpstart2(test_bootstrap)

.pc = $080E "Test Code"
test_bootstrap:
    :BankOutBasic()
    jmp test_start
test_exit_trampoline:
    ldx #24
!copy:
    lda tc_results,x
    sta $0400,x
    dex
    bpl !copy-
    brk

.pc = $0828 "Main"

.encoding "screencode_mixed"

cmb_buf_idx:     .byte 0
combat_msg_buf:  .fill 42, 0

reu_present:     .byte 0
reu_loading_count: .byte 0

reu_fn_t1: .text "MONSTER.DB.1" ; .byte 0
reu_fn_t2: .text "MONSTER.DB.2" ; .byte 0
reu_fn_t3: .text "MONSTER.DB.3" ; .byte 0
reu_fn_t4: .text "MONSTER.DB.4" ; .byte 0
reu_fn_tier_lo:
    .byte <reu_fn_t1, <reu_fn_t2, <reu_fn_t3, <reu_fn_t4
reu_fn_tier_hi:
    .byte >reu_fn_t1, >reu_fn_t2, >reu_fn_t3, >reu_fn_t4

df_target_x: .byte 0
df_target_y: .byte 0
.label cmb_period = $00
cmb_type:   .byte 0
cmb_damage: .byte 0
eff_fear_timer: .byte 0
eff_detect_timer: .byte 0

reu_show_status:
reu_render_progress:
reu_load_all_tiers:
reu_stash_overlays:
reu_fetch_tier:
reu_show_file:
overlay_invalidate:
find_random_floor:
combat_append_decimal_16:
cmb_term_and_print:
viewport_update:
render_viewport:
player_update_hunger_state:
eff_heal:
eff_heal_full:
eff_detect_monsters:
eff_light_room:
eff_identify_prompt:
eff_identify_scroll_resident:
eff_teleport_self:
eff_phase_door:
eff_remove_curse:
eff_aggravate:
eff_bolt:
eff_directional_monster:
eff_cure_poison:
    rts

player_get_infra_range:
    lda #0
    rts
mm_los_clear_to_target:
    clc
    rts

current_overlay: .byte 0

combat_append_str:
    sta zp_ptr1
    sty zp_ptr1_hi
    ldx cmb_buf_idx
    ldy #0
!loop:
    lda (zp_ptr1),y
    beq !done+
    sta combat_msg_buf,x
    inx
    iny
    cpx #41
    bcc !loop-
!done:
    stx cmb_buf_idx
    rts

combat_append_char:
    ldx cmb_buf_idx
    sta combat_msg_buf,x
    inx
    stx cmb_buf_idx
    rts

combat_append_decimal:
    rts

magic_recalc_mana:
    rts

magic_check_new_spells:
    rts

combat_check_levelup:
combat_check_leveldown:
    rts

eff_heal_sync:
    rts

#import "../../../../core/6502/zeropage.s"
#import "../memory.s"
#import "../screen.s"
#import "../../../../core/6502/color.s"
#import "../config.s"
#import "../input.s"
#import "../../../../core/6502/rng.s"
#import "../../../../core/6502/math.s"
#import "../../../../core/6502/tables.s"
#import "../../../../core/6502/dungeon_data.s"
#import "../../../../core/6502/item_defs.s"
#import "../../../../core/6502/player.s"
#import "../../../../core/6502/ui_messages.s"
#import "../../../../core/6502/ui_status.s"
#import "../../../../core/6502/ui_help_clear.s"
#import "../../../../core/6502/ui_character.s"
combat_compute_level_threshold:
    lda #0
    sta ccl_adj_1
    sta ccl_adj_2
    lda #10
    sta ccl_adj_0
    rts
ccl_adj_0: .byte 0
ccl_adj_1: .byte 0
ccl_adj_2: .byte 0
#import "../../../../core/6502/stat_display.s"
.segmentdef TestCreateOverlay [start=$D000]
.segment TestCreateOverlay
#import "../../../../core/6502/background_data.s"
#import "../../../../core/6502/player_create.s"
.segment Default
#import "../../../../core/6502/sound.s"
#import "../../../../core/6502/huffman.s"
#import "../../../../core/6502/monster.s"
#import "../../../../core/6502/tier_manager.s"
#import "../../common/asset_load_retry.s"   // tier_load_disk's loader
#define HAL_PLATFORM_ITEM_CAT_CUSTOM
#import "../../../../core/6502/item.s"
#import "item_cat_resident_helper.s"
#import "../../../../core/6502/ego_items.s"
#define ITEM_ACTIONS_OVERLAY_EXTERNAL   // item_actions_overlay.s not exercised here; frees room below MAP_BASE
#import "../../../../core/6502/player_items.s"
#import "../../../../core/6502/spell_data.s"
#import "../../../../core/6502/ui_inventory.s"
#import "../../../../core/6502/ui_equipment.s"
#import "../../../../core/6502/ui_recall.s"
#import "../../../../core/6502/recall.s"
#import "../../../../core/6502/store_data.s"
#import "../../../../core/6502/store.s"
#import "../../../../core/6502/ui_store.s"
#import "../../../../core/6502/ui_home.s"
#import "../../../../core/6502/ui_home_text.s"
#import "../../../../core/6502/ui_help_data.s"
#import "../../../../core/6502/ui_help_page2_data.s"
#import "../../../../core/6502/ui_help_page3_data.s"
#import "../../../../core/6502/ui_help.s"
#define C64_TEST_FULL_ITEMDESC_STUB
#define C64_TEST_REAL_ITEMDESC
#import "../../../../core/6502/ui_trampoline_stubs.s"
#import "../../../../core/6502/item_desc_banked.s"

press_key_str:
    .text "PRESS ANY KEY" ; .byte 0

recall_found_type: .byte 0

assign_special_room:
vault_seal_entrance:
spawn_special_room_monsters:
spawn_nest_gold:
find_special_room:
    rts

tramp_assign_special_room:     jmp assign_special_room
tramp_vault_seal_entrance:     jmp vault_seal_entrance
tramp_spawn_special_room_monsters: jmp spawn_special_room_monsters
tramp_spawn_nest_gold:         jmp spawn_nest_gold
tramp_find_special_room:       jmp find_special_room
tramp_roll_ego_type:           jmp roll_ego_type
tramp_ego_apply_damage:        jmp ego_apply_damage
tramp_ego_get_ac_bonus:        jmp ego_get_ac_bonus

tramp_ego_append_suffix:
    cmp #0
    beq !done+
    jsr ego_get_suffix_ptr
    ldx cmb_buf_idx
    ldy #0
!loop:
    lda (zp_ptr0),y
    beq !end+
    sta combat_msg_buf,x
    inx
    iny
    cpx #41
    bcs !end+
    jmp !loop-
!end:
    stx cmb_buf_idx
!done:
    rts

tramp_ego_put_suffix:
    cmp #0
    beq !done+
    jsr ego_get_suffix_ptr
    ldy #0
!loop:
    lda (zp_ptr0),y
    beq !done+
    sty teps_save_y
    jsr screen_put_char
    ldy teps_save_y
    iny
    jmp !loop-
!done:
    rts
teps_save_y: .byte 0

tc_results: .fill 25, $ff

.macro PatchJump(target, replacement) {
    lda #$4c
    sta target
    lda #<replacement
    sta target + 1
    lda #>replacement
    sta target + 2
}

test_start:
    sei
    cld
    ldx #$ff
    txs

    lda #<help_pages
    sta help_pages_src_lo
    lda #>help_pages
    sta help_pages_src_hi

    ldx #24
    lda #$ff
!clr_results:
    sta tc_results,x
    dex
    bpl !clr_results-

    jsr reset_shared_state

    jsr test_character_view
    jsr test_help_view
    jsr test_inventory_view
    jsr test_inventory_invalid_ego_view
    jsr test_inventory_select_view
    jsr test_inventory_identify_select_view
    jsr test_equipment_view
    jsr test_recall_view
    jsr test_store_view
    jsr test_ui_help_clear_forces_status_redraw
    jsr test_home_view
    jsr test_status_redraw_shrinks_numbers
    jsr test_screen_clear_forces_status_redraw
    jsr test_status_search_indicator_row21
    jsr test_inventory_identify_select_view_six_items
    jsr test_screen_put_string_clamps_to_row
    jsr test_equipment_select_view
    jsr test_equipment_wrap_long
    jsr test_equipment_wrap_longer
    jsr test_status_gold_24bit
    jsr test_character_gold_xp_24bit
    jsr test_status_poisoned_row21
    jsr test_store_slot_page1_names
    jsr test_store_slot_dwarven_tool_prefix
    jsr test_status_resting_indicator_row21

    jmp test_exit_trampoline

reset_shared_state:
    lda #COL_LGREY
    sta zp_text_color
    jsr screen_clear

    lda #0
    sta help_page_idx
    sta test_key_idx
    sta test_key_len
    sta piw_visible_count
    sta zp_cursor_row
    sta zp_cursor_col
    sta zp_store_idx
    sta recall_found_type
    sta player_data + PL_LEVEL
    sta player_data + PL_HP_LO
    sta player_data + PL_HP_HI
    sta player_data + PL_MHP_LO
    sta player_data + PL_MHP_HI
    sta player_data + PL_MANA
    sta player_data + PL_MAX_MANA
    sta player_data + PL_GOLD_0
    sta player_data + PL_GOLD_1
    sta player_data + PL_GOLD_2
    sta player_data + PL_XP_0
    sta player_data + PL_XP_1
    sta player_data + PL_XP_2
    sta player_data + PL_SPELL_TYPE
    sta player_data + PL_SPELLS_KNOWN
    sta player_data + PL_SPELLS_KNOWN_HI
    sta player_data + PL_HUNGER
    sta player_data + PL_MAX_DLVL
    sta player_data + PL_SOCIAL_CLASS
    sta player_data + PL_FLAGS
    sta player_data + PL_RACE
    sta player_data + PL_CLASS
    sta player_data + PL_AC
    sta player_data + PL_AGE
    sta player_data + PL_HEIGHT
    sta player_data + PL_WEIGHT
    sta player_data + PL_TOHIT
    sta player_data + PL_TODMG
    sta player_data + PL_BLOWS
    sta inven_weight_lo
    sta inven_weight_hi
    lda #$ff
    sta piw_filter

    ldx #STAT_COUNT - 1
    lda #10
!clr_stats:
    sta player_data + PL_STR_CUR,x
    dex
    bpl !clr_stats-

    ldx #TOTAL_INV_SLOTS - 1
    lda #FI_EMPTY
!clr_inv_id:
    sta inv_item_id,x
    dex
    bpl !clr_inv_id-
    ldx #TOTAL_INV_SLOTS - 1
    lda #0
!clr_inv_rest:
    sta inv_qty,x
    sta inv_p1,x
    sta inv_flags,x
    sta inv_ego,x
    dex
    bpl !clr_inv_rest-

    ldx #STORE_TOTAL_SLOTS - 1
    lda #FI_EMPTY
!clr_store_id:
    sta si_item_id,x
    dex
    bpl !clr_store_id-
    ldx #STORE_TOTAL_SLOTS - 1
    lda #0
!clr_store_rest:
    sta si_qty,x
    sta si_p1,x
    sta si_meta,x
    sta si_meta_hi,x
    dex
    bpl !clr_store_rest-

    ldx #159
    lda #0
!clr_bg:
    sta player_background,x
    dex
    bpl !clr_bg-

    ldx #39
!clr_name_buf:
    sta creature_name_buf,x
    dex
    bpl !clr_name_buf-

    ldx #MAX_CREATURES - 1
!clr_recall:
    sta recall_spells,x
    sta recall_kills,x
    sta recall_deaths,x
    dex
    bpl !clr_recall-
    rts

test_character_view:
    jsr reset_shared_state

    lda #7
    sta player_data + PL_LEVEL
    lda #12
    sta player_data + PL_HP_LO
    sta player_data + PL_MHP_LO
    lda #3
    sta player_data + PL_MANA
    lda #4
    sta player_data + PL_MAX_MANA
    lda #50
    sta player_data + PL_GOLD_0
    lda #9
    sta player_data + PL_XP_0
    lda #18
    sta player_data + PL_STR_CUR
    lda #17
    sta player_data + PL_STR_CUR + 1
    lda #16
    sta player_data + PL_STR_CUR + 2
    lda #15
    sta player_data + PL_STR_CUR + 3
    lda #14
    sta player_data + PL_STR_CUR + 4
    lda #13
    sta player_data + PL_STR_CUR + 5
    lda #1
    sta player_data + PL_FLAGS
    lda #42
    sta player_data + PL_SOCIAL_CLASS
    lda #15
    sta player_data + PL_AGE
    lda #68
    sta player_data + PL_HEIGHT
    lda #160
    sta player_data + PL_WEIGHT
    lda #3
    sta player_data + PL_TOHIT
    lda #2
    sta player_data + PL_TODMG
    sta player_data + PL_BLOWS

    lda #<test_player_name
    sta zp_ptr0
    lda #>test_player_name
    sta zp_ptr0_hi
    lda #<(player_data + PL_NAME)
    sta zp_ptr1
    lda #>(player_data + PL_NAME)
    sta zp_ptr1_hi
    jsr copy_string_zp

    jsr ui_char_display

    lda #<char_p1_checks
    sta zp_ptr1
    lda #>char_p1_checks
    sta zp_ptr1_hi
    jsr assert_screen_table
    bcc !fail+

    // Switch to Page 2/2 and verify abilities & hint
    lda #1
    sta uchar_page
    jsr ui_char_draw_current_page

    lda #<char_p2_checks
    sta zp_ptr1
    lda #>char_p2_checks
    sta zp_ptr1_hi
    jsr assert_screen_table
    bcc !fail+

    lda #$01
    bne !store+
!fail:
    lda #$00
!store:
    sta tc_results + 0
    rts

// Table-driven screen check: entries (row, col, <str, >str), terminated by $ff.
assert_screen_table:
    lda #0
!ast_loop:
    sta ast_idx
    tay
    lda (zp_ptr1),y
    cmp #$ff
    beq !ast_ok+
    pha
    iny
    lda (zp_ptr1),y
    tax
    iny
    lda (zp_ptr1),y
    sta zp_ptr0
    iny
    lda (zp_ptr1),y
    sta zp_ptr0_hi
    pla
    jsr assert_screen_string
    bcc !ast_fail+
    lda ast_idx
    clc
    adc #4
    bne !ast_loop-
!ast_ok:
    sec
!ast_fail:
    rts
ast_idx: .byte 0

char_p1_checks:
    .byte 0,  12, <char_title_str,           >char_title_str
    .byte 2,  7,  <test_player_name,         >test_player_name
    .byte 2,  25, <expected_char_sex_male,   >expected_char_sex_male
    .byte 4,  13, <expected_char_title_init, >expected_char_title_init
    .byte 12, 1,  <expected_char_age15,      >expected_char_age15
    .byte 12, 18, <expected_char_wt160,      >expected_char_wt160
    .byte 13, 9,  <expected_char_hit3,       >expected_char_hit3
    .byte 14, 1,  <expected_char_hunger_full,>expected_char_hunger_full
    .byte 18, 10, <press_key_str,            >press_key_str
    .byte 19, 10, <char_p1_hint_str,         >char_p1_hint_str
    .byte $ff

char_p2_checks:
    .byte 2,  1,  <char_abilities_hdr,       >char_abilities_hdr
    .byte 3,  1,  <char_fight_lbl,           >char_fight_lbl
    .byte 9,  1,  <char_infra_lbl,           >char_infra_lbl
    .byte 18, 10, <press_key_str,            >press_key_str
    .byte 19, 10, <char_p2_hint_str,         >char_p2_hint_str
    .byte $ff

test_help_view:
    jsr reset_shared_state
    jsr ui_help_display

    lda #<help_title_str
    sta zp_ptr0
    lda #>help_title_str
    sta zp_ptr0_hi
    lda #0
    ldx #11
    jsr assert_screen_string
    bcc !fail+

    lda #<expected_help_movement
    sta zp_ptr0
    lda #>expected_help_movement
    sta zp_ptr0_hi
    lda #1
    ldx #2
    jsr assert_screen_string
    bcc !fail+

    lda #<expected_help_actions
    sta zp_ptr0
    lda #>expected_help_actions
    sta zp_ptr0_hi
    lda #1
    ldx #20
    jsr assert_screen_string
    bcc !fail+

    lda #<uh_next_key_str
    sta zp_ptr0
    lda #>uh_next_key_str
    sta zp_ptr0_hi
    lda #24
    ldx #3
    jsr assert_screen_string
    bcc !fail+

    lda #1
    sta help_page_idx
    jsr ui_help_display

    lda #<expected_help_more_keys
    sta zp_ptr0
    lda #>expected_help_more_keys
    sta zp_ptr0_hi
    lda #1
    ldx #2
    jsr assert_screen_string
    bcc !fail+

    lda #<expected_help_notes
    sta zp_ptr0
    lda #>expected_help_notes
    sta zp_ptr0_hi
    lda #1
    ldx #20
    jsr assert_screen_string
    bcc !fail+

    lda #<uh_next_key_str
    sta zp_ptr0
    lda #>uh_next_key_str
    sta zp_ptr0_hi
    lda #24
    ldx #3
    jsr assert_screen_string
    bcc !fail+

    jsr test_help_page2_sub
    bcc !fail+

    jsr test_msg_history_sub
    bcc !fail+

    lda #$01
    bne !store+
!fail:
    lda #$00
!store:
    sta tc_results + 1
    rts

test_help_page2_sub:
    lda #2
    sta help_page_idx
    jsr ui_help_display

    lda #<expected_help_legend
    sta zp_ptr0
    lda #>expected_help_legend
    sta zp_ptr0_hi
    lda #1
    ldx #2
    jsr assert_screen_string
    bcc !hp2_fail+

    lda #<expected_help_legend_r12_armor
    sta zp_ptr0
    lda #>expected_help_legend_r12_armor
    sta zp_ptr0_hi
    lda #12
    ldx #2
    jsr assert_screen_string
    bcc !hp2_fail+

    lda #<expected_help_legend_r12_helm
    sta zp_ptr0
    lda #>expected_help_legend_r12_helm
    sta zp_ptr0_hi
    lda #12
    ldx #27
    jsr assert_screen_string
    bcc !hp2_fail+

    lda #<expected_help_legend_r13_ammo
    sta zp_ptr0
    lda #>expected_help_legend_r13_ammo
    sta zp_ptr0_hi
    lda #13
    ldx #2
    jsr assert_screen_string
    bcc !hp2_fail+

    lda #<expected_help_legend_r13_bow
    sta zp_ptr0
    lda #>expected_help_legend_r13_bow
    sta zp_ptr0_hi
    lda #13
    ldx #15
    jsr assert_screen_string
    bcc !hp2_fail+

    lda #<uh_press_key_str
    sta zp_ptr0
    lda #>uh_press_key_str
    sta zp_ptr0_hi
    lda #24
    ldx #5
    jmp assert_screen_string
!hp2_fail:
    clc
    rts

test_msg_history_sub:
    jsr msg_init
    jsr ui_msg_history_draw
    lda #<uh_msg_hist_title
    sta zp_ptr0
    lda #>uh_msg_hist_title
    sta zp_ptr0_hi
    lda #0
    ldx #MSG_HIST_TITLE_COL
    jsr assert_screen_string
    bcc !mh_fail+
    lda #<uh_msg_hist_none
    sta zp_ptr0
    lda #>uh_msg_hist_none
    sta zp_ptr0_hi
    lda #2
    ldx #2
    jsr assert_screen_string
    bcc !mh_fail+

    lda #<hist_msg_one
    ldy #>hist_msg_one
    jsr msg_print_ay
    lda #0
    sta zp_msg_flags
    lda #<hist_msg_two
    ldy #>hist_msg_two
    jsr msg_print_ay
    jsr ui_msg_history_draw
    lda #<hist_msg_one
    sta zp_ptr0
    lda #>hist_msg_one
    sta zp_ptr0_hi
    lda #2
    ldx #1
    jsr assert_screen_string
    bcc !mh_fail+
    lda #<hist_msg_two
    sta zp_ptr0
    lda #>hist_msg_two
    sta zp_ptr0_hi
    lda #3
    ldx #1
    jmp assert_screen_string
!mh_fail:
    clc
    rts

test_inventory_view:
    jsr reset_shared_state

    lda #ITEM_SLOT_LONG_SWORD
    sta inv_item_id + 0
    lda #1
    sta inv_qty + 0
    lda #(EGO_SLAY_EVIL | ITEM_PAGE_LONG_SWORD)
    sta inv_ego + 0
    lda #IF_SENSED
    sta inv_flags + 0
    lda #130
    sta inven_weight_lo

    jsr ui_inv_display

    lda #<uinv_title_str
    sta zp_ptr0
    lda #>uinv_title_str
    sta zp_ptr0_hi
    lda #0
    ldx #15
    jsr assert_screen_string
    bcc !fail+

    lda #<expected_burden_13_130
    sta zp_ptr0
    lda #>expected_burden_13_130
    sta zp_ptr0_hi
    lda #1
    ldx #9
    jsr assert_screen_string
    bcc !fail+

    lda #<expected_inventory_line
    sta zp_ptr0
    lda #>expected_inventory_line
    sta zp_ptr0_hi
    lda #2
    ldx #1
    jsr assert_screen_string
    bcc !fail+

    lda #<press_key_str
    sta zp_ptr0
    lda #>press_key_str
    sta zp_ptr0_hi
    lda #24
    ldx #12
    jsr assert_screen_string
    bcc !fail+

    lda #$01
    bne !store+
!fail:
    lda #$00
!store:
    sta tc_results + 2
    rts

test_inventory_invalid_ego_view:
    jsr reset_shared_state

    lda #ITEM_SLOT_LONG_SWORD
    sta inv_item_id + 0
    lda #1
    sta inv_qty + 0
    lda #(EGO_TYPE_COUNT | ITEM_PAGE_LONG_SWORD)
    sta inv_ego + 0

    jsr ui_inv_display

    lda #<expected_inventory_plain_line
    sta zp_ptr0
    lda #>expected_inventory_plain_line
    sta zp_ptr0_hi
    lda #2
    ldx #1
    jsr assert_screen_string
    bcc !fail+

    lda #2
    sta zp_cursor_row
    lda #14
    sta zp_cursor_col
    jsr screen_set_cursor
    ldy #0
    lda (zp_screen_lo),y
    cmp #$20
    bne !fail+

    lda #$01
    bne !store+
!fail:
    lda #$00
!store:
    sta tc_results + 3
    rts

test_inventory_select_view:
    jsr reset_shared_state

    lda #ITEM_SLOT_LONG_SWORD
    sta inv_item_id + 0
    .if (ITEM_PAGE_LONG_SWORD != 0) {
        lda #ITEM_PAGE_LONG_SWORD
        sta inv_ego + 0
    }
    lda #1
    sta inv_qty + 0
    lda #ITEM_SLOT_POTION_OF_CURE_LIGHT_WOUNDS
    sta inv_item_id + 1
    lda #1
    sta inv_qty + 1
    lda #$ff
    sta piw_filter

    jsr ui_inv_select_display

    lda #<expected_filtered_inv_line_a
    sta zp_ptr0
    lda #>expected_filtered_inv_line_a
    sta zp_ptr0_hi
    lda #2
    ldx #1
    jsr assert_screen_string
    bcc !fail+

    lda #<expected_filtered_inv_line_b
    sta zp_ptr0
    lda #>expected_filtered_inv_line_b
    sta zp_ptr0_hi
    lda #3
    ldx #1
    jsr assert_screen_string
    bcc !fail+

    lda #<uinv_select_str
    sta zp_ptr0
    lda #>uinv_select_str
    sta zp_ptr0_hi
    lda #24
    ldx #14
    jsr assert_screen_string
    bcc !fail+

    lda #$01
    bne !store+
!fail:
    lda #$00
!store:
    sta tc_results + 4
    rts

test_inventory_identify_select_view:
    jsr reset_shared_state

    lda #ITEM_SLOT_LONG_SWORD
    sta inv_item_id + 0
    .if (ITEM_PAGE_LONG_SWORD != 0) {
        lda #ITEM_PAGE_LONG_SWORD
        sta inv_ego + 0
    }
    lda #1
    sta inv_qty + 0
    lda #$fd
    sta piw_filter

    jsr ui_inv_select_display

    lda #<uinv_identify_footer_str
    sta zp_ptr0
    lda #>uinv_identify_footer_str
    sta zp_ptr0_hi
    lda #24
    ldx #7
    jsr assert_screen_string
    bcc !fail+

    lda #$01
    bne !store+
!fail:
    lda #$00
!store:
    sta tc_results + 5
    rts

test_equipment_view:
    jsr reset_shared_state

    lda #ITEM_SLOT_LONG_SWORD
    sta inv_item_id + EQUIP_WEAPON
    lda #1
    sta inv_qty + EQUIP_WEAPON
    lda #(EGO_SLAY_EVIL | ITEM_PAGE_LONG_SWORD)
    sta inv_ego + EQUIP_WEAPON
    lda #IF_SENSED
    sta inv_flags + EQUIP_WEAPON

    jsr ui_equip_display
    lda #<ueq_title_str
    sta zp_ptr0
    lda #>ueq_title_str
    sta zp_ptr0_hi
    lda #0
    ldx #15
    jsr assert_screen_string
    bcc !fail+

    lda #<expected_burden_0_130
    sta zp_ptr0
    lda #>expected_burden_0_130
    sta zp_ptr0_hi
    lda #1
    ldx #9
    jsr assert_screen_string
    bcc !fail+

    lda #<expected_equip_line
    sta zp_ptr0
    lda #>expected_equip_line
    sta zp_ptr0_hi
    lda #2
    ldx #1
    jsr assert_screen_string
    bcc !fail+

    lda #$01
    bne !store+
!fail:
    lda #$00
!store:
    sta tc_results + 6
    rts

// Regression: the reported "Mace (Holy Avenger) (+13,+25)" equipment line
// must wrap onto the slot's continuation row, not overrun the 40-column row.
test_equipment_wrap_long:
    jsr reset_shared_state

    lda #ITEM_SLOT_MACE                      // Mace
    sta inv_item_id + EQUIP_WEAPON
    lda #1
    sta inv_qty + EQUIP_WEAPON
    lda #(EGO_HOLY_AVENGER | ITEM_PAGE_MACE)
    sta inv_ego + EQUIP_WEAPON
    lda #IF_IDENTIFIED
    sta inv_flags + EQUIP_WEAPON
    lda #13
    sta inv_to_hit + EQUIP_WEAPON
    lda #25
    sta inv_to_dam + EQUIP_WEAPON

    jsr ui_equip_display

    // Row 2: base name + ego suffix only; bonus suffix wraps off
    lda #<expected_equip_wrap_name
    sta zp_ptr0
    lda #>expected_equip_wrap_name
    sta zp_ptr0_hi
    lda #2
    ldx #1
    jsr assert_screen_string
    bcc !fail+

    // Row 3: continuation row holds the bonus suffix at the description column
    lda #<expected_equip_wrap_bonus
    sta zp_ptr0
    lda #>expected_equip_wrap_bonus
    sta zp_ptr0_hi
    lda #3
    ldx #12
    jsr assert_screen_string
    bcc !fail+

    // Row 4: next slot begins on its own row, uncorrupted
    lda #<expected_equip_wrap_next
    sta zp_ptr0
    lda #>expected_equip_wrap_next
    sta zp_ptr0_hi
    lda #4
    ldx #4
    jsr assert_screen_string
    bcc !fail+

    lda #$01
    bne !store+
!fail:
    lda #$00
!store:
    sta tc_results + 17
    rts

// Longer regression: the ego parenthetical itself wraps as a unit when it
// starts near the right edge ("Two-Handed Sword (Holy Avenger) (+13,+25)").
test_equipment_wrap_longer:
    jsr reset_shared_state

    lda #ITEM_SLOT_TWO_HANDED_SWORD                     // Two-Handed Sword
    sta inv_item_id + EQUIP_WEAPON
    lda #1
    sta inv_qty + EQUIP_WEAPON
    lda #(EGO_HOLY_AVENGER | ITEM_PAGE_TWO_HANDED_SWORD)
    sta inv_ego + EQUIP_WEAPON
    lda #IF_IDENTIFIED
    sta inv_flags + EQUIP_WEAPON
    lda #13
    sta inv_to_hit + EQUIP_WEAPON
    lda #25
    sta inv_to_dam + EQUIP_WEAPON

    jsr ui_equip_display

    lda #<expected_equip_wrap2_name
    sta zp_ptr0
    lda #>expected_equip_wrap2_name
    sta zp_ptr0_hi
    lda #2
    ldx #1
    jsr assert_screen_string
    bcc !fail+

    lda #<expected_equip_wrap2_cont
    sta zp_ptr0
    lda #>expected_equip_wrap2_cont
    sta zp_ptr0_hi
    lda #3
    ldx #12
    jsr assert_screen_string
    bcc !fail+

    lda #$01
    bne !store2+
!fail:
    lda #$00
!store2:
    sta tc_results + 18
    rts

test_equipment_select_view:
    jsr reset_shared_state

    lda #ITEM_SLOT_LONG_SWORD
    sta inv_item_id + EQUIP_WEAPON
    .if (ITEM_PAGE_LONG_SWORD != 0) {
        lda #ITEM_PAGE_LONG_SWORD
        sta inv_ego + EQUIP_WEAPON
    }
    lda #1
    sta inv_qty + EQUIP_WEAPON

    jsr ui_equip_select_display

    lda #<ueq_select_str
    sta zp_ptr0
    lda #>ueq_select_str
    sta zp_ptr0_hi
    lda #24
    ldx #12
    jsr assert_screen_string
    bcc !fail+

    lda #$01
    bne !store+
!fail:
    lda #$00
!store:
    sta tc_results + 15
    rts

test_recall_view:
    jsr reset_shared_state

    lda #<test_creature_name
    sta zp_ptr0
    lda #>test_creature_name
    sta zp_ptr0_hi
    lda #<creature_name_buf
    sta zp_ptr1
    lda #>creature_name_buf
    sta zp_ptr1_hi
    jsr copy_string_zp

    lda #0
    sta recall_found_type
    sta cr_color
    lda #$0b                    // 'K'
    sta cr_display
    lda #7
    sta cr_level
    lda #12
    sta cr_ac
    lda #1
    sta cr_hd_num
    lda #8
    sta cr_hd_sides
    lda #1
    sta cr_atk0_type
    lda #2
    sta cr_atk0_dice
    lda #6
    sta cr_atk0_sides
    lda #0
    sta cr_atk1_type
    sta cr_atk1_dice
    sta cr_atk1_sides
    lda #1
    sta recall_spells
    lda #3
    sta recall_kills

    jsr ui_recall_display

    lda #<rcl_s_title
    sta zp_ptr0
    lda #>rcl_s_title
    sta zp_ptr0_hi
    lda #0
    ldx #13
    jsr assert_screen_string
    bcc !fail+

    lda #<test_creature_name
    sta zp_ptr0
    lda #>test_creature_name
    sta zp_ptr0_hi
    lda #2
    ldx #6
    jsr assert_screen_string
    bcc !fail+

    lda #<expected_recall_lv
    sta zp_ptr0
    lda #>expected_recall_lv
    sta zp_ptr0_hi
    lda #4
    ldx #2
    jsr assert_screen_string
    bcc !fail+

    lda #<expected_recall_hp
    sta zp_ptr0
    lda #>expected_recall_hp
    sta zp_ptr0_hi
    lda #4
    ldx #21
    jsr assert_screen_string
    bcc !fail+

    lda #<expected_recall_atk
    sta zp_ptr0
    lda #>expected_recall_atk
    sta zp_ptr0_hi
    lda #6
    ldx #7
    jsr assert_screen_string
    bcc !fail+

    // Zero-damage placeholder attacks should be suppressed.
    jsr reset_shared_state
    lda #0
    sta recall_found_type
    lda #1
    sta cr_atk0_type
    sta cr_atk1_type
    lda #0
    sta cr_atk0_dice
    sta cr_atk0_sides
    sta cr_atk1_dice
    sta cr_atk1_sides
    jsr ui_recall_display

    lda #<rcl_s_none
    sta zp_ptr0
    lda #>rcl_s_none
    sta zp_ptr0_hi
    lda #6
    ldx #7
    jsr assert_screen_string
    bcc !fail+

    lda #$01
    bne !store+
!fail:
    lda #$00
!store:
    sta tc_results + 7
    rts

test_store_view:
    jsr reset_shared_state

    lda #0
    sta zp_store_idx
    lda #ITEM_SLOT_RATION_OF_FOOD
    sta si_item_id + 0
    lda #1
    sta si_qty + 0

    jsr store_draw_screen

    lda #<sn_general
    sta zp_ptr0
    lda #>sn_general
    sta zp_ptr0_hi
    lda #0
    ldx #1
    jsr assert_screen_string
    bcc !fail+

    lda #<so_0
    sta zp_ptr0
    lda #>so_0
    sta zp_ptr0_hi
    lda #1
    ldx #2
    jsr assert_screen_string
    bcc !fail+

    lda #<expected_store_line
    sta zp_ptr0
    lda #>expected_store_line
    sta zp_ptr0_hi
    lda #3
    ldx #1
    jsr assert_screen_string
    bcc !fail+

    lda #$01
    bne !store+
!fail:
    lda #$00
!store:
    sta tc_results + 8
    rts

test_ui_help_clear_forces_status_redraw:
    jsr reset_shared_state

    lda #0
    sta status_cache_valid
    sta zp_player_hp_hi
    sta zp_player_mhp_hi
    sta player_data + PL_HP_HI
    sta player_data + PL_MHP_HI
    sta zp_player_mp
    sta zp_player_mmp
    sta zp_player_ac
    sta zp_hunger_state
    lda #1
    sta zp_player_dlvl

    lda #21
    sta zp_player_hp_lo
    sta player_data + PL_HP_LO
    lda #34
    sta zp_player_mhp_lo
    sta player_data + PL_MHP_LO
    jsr status_draw

    jsr ui_help_clear_all
    jsr status_draw

    lda #<expected_status_hp_after_modal_clear
    sta zp_ptr0
    lda #>expected_status_hp_after_modal_clear
    sta zp_ptr0_hi
    lda #23
    ldx #0
    jsr assert_screen_string
    bcc !fail+

    lda #$01
    bne !store+
!fail:
    lda #$00
!store:
    sta tc_results + 9
    rts

test_home_view:
    jsr reset_shared_state
    jsr screen_clear

    // Pre-fill STORE_MENU_ROW with stale Store footer text (18 chars >
    // 15-char hm_menu_str) and a distinct non-Home Color RAM byte (COL_RED).
    ldx #0
!fill_stale:
    lda stale_store_footer,x
    beq !fill_done+
    sta SCREEN_RAM + STORE_MENU_ROW * 40 + 1,x
    lda #COL_RED
    sta COLOR_RAM + STORE_MENU_ROW * 40 + 1,x
    inx
    bne !fill_stale-
!fill_done:

    // Let home_draw_screen run ui_clear_full_screen_safe once, then skip
    // home_enter's exit clear so assertions can inspect the rendered screen.
    lda #1
    sta test_home_clear_countdown
    :PatchJump(ui_help_clear_all, test_home_clear_once)

    lda #1
    sta $c6
    lda #$51
    sta $0277

    lda #STORE_HOME
    sta zp_store_idx
    lda #ITEM_SLOT_DAGGER
    sta si_item_id + STORE_HOME * STORE_MAX_ITEMS
    .if (ITEM_PAGE_DAGGER != 0) {
        lda #ITEM_PAGE_DAGGER
        sta si_meta_hi + STORE_HOME * STORE_MAX_ITEMS
    }
    lda #1
    sta si_qty + STORE_HOME * STORE_MAX_ITEMS

    jsr home_enter
    :PatchJump(ui_help_clear_all, ui_clear_full_screen_safe)

    lda test_home_clear_countdown
    bne !fail+

    lda #<hm_title_str
    sta zp_ptr0
    lda #>hm_title_str
    sta zp_ptr0_hi
    lda #0
    ldx #1
    jsr assert_screen_string
    bcc !fail+

    lda #<expected_burden_0_130
    sta zp_ptr0
    lda #>expected_burden_0_130
    sta zp_ptr0_hi
    lda #1
    ldx #1
    jsr assert_screen_string
    bcc !fail+

    lda #<expected_home_line
    sta zp_ptr0
    lda #>expected_home_line
    sta zp_ptr0_hi
    lda #3
    ldx #1
    jsr assert_screen_string
    bcc !fail+

    lda #<hm_menu_str
    sta zp_ptr0
    lda #>hm_menu_str
    sta zp_ptr0_hi
    lda #STORE_MENU_ROW
    ldx #1
    jsr assert_screen_string
    bcc !fail+

    // Trailing columns past hm_menu_str (cols 16..20 before HOME_GOLD_COL)
    // must be cleared to $20 with COL_BLACK (no stale text or Color RAM residue).
    ldx #16
!chk_trailing:
    lda SCREEN_RAM + STORE_MENU_ROW * 40,x
    cmp #$20
    bne !fail+
    lda COLOR_RAM + STORE_MENU_ROW * 40,x
    and #$0f
    cmp #COL_BLACK
    bne !fail+
    inx
    cpx #HOME_GOLD_COL
    bcc !chk_trailing-

    lda #$01
    bne !store+
!fail:
    lda #$00
!store:
    sta tc_results + 10
    rts

test_status_redraw_shrinks_numbers:
    jsr reset_shared_state

    lda #0
    sta status_cache_valid
    sta zp_player_hp_hi
    sta zp_player_mhp_hi
    sta player_data + PL_HP_HI
    sta player_data + PL_MHP_HI
    sta zp_player_mp
    sta zp_player_mmp
    sta zp_player_ac
    sta zp_hunger_state
    lda #1
    sta zp_player_dlvl

    lda #211
    sta zp_player_hp_lo
    sta zp_player_mhp_lo
    sta player_data + PL_HP_LO
    sta player_data + PL_MHP_LO
    jsr status_draw

    lda #5
    sta zp_player_hp_lo
    sta player_data + PL_HP_LO
    lda #21
    sta zp_player_mhp_lo
    sta player_data + PL_MHP_LO
    jsr status_draw

    lda #<expected_status_hp_shrunk
    sta zp_ptr0
    lda #>expected_status_hp_shrunk
    sta zp_ptr0_hi
    lda #23
    ldx #0
    jsr assert_screen_string
    bcc !fail+

    lda #$01
    bne !store+
!fail:
    lda #$00
!store:
    sta tc_results + 11
    rts

test_screen_clear_forces_status_redraw:
    jsr reset_shared_state

    lda #0
    sta status_cache_valid
    sta zp_player_hp_hi
    sta zp_player_mhp_hi
    sta player_data + PL_HP_HI
    sta player_data + PL_MHP_HI
    sta zp_player_mp
    sta zp_player_mmp
    sta zp_player_ac
    sta zp_hunger_state
    lda #1
    sta zp_player_dlvl

    lda #21
    sta zp_player_hp_lo
    sta player_data + PL_HP_LO
    lda #34
    sta zp_player_mhp_lo
    sta player_data + PL_MHP_LO
    jsr status_draw

    jsr screen_clear
    jsr status_draw

    lda #<expected_status_hp_after_clear
    sta zp_ptr0
    lda #>expected_status_hp_after_clear
    sta zp_ptr0_hi
    lda #23
    ldx #0
    jsr assert_screen_string
    bcc !fail+

    lda #$01
    bne !store+
!fail:
    lda #$00
!store:
    sta tc_results + 12
    rts

test_status_search_indicator_row21:
    jsr reset_shared_state

    lda #0
    sta player_data + PL_NAME
    sta status_cache_valid
    sta player_data + PL_FLAGS
    sta zp_player_hp_hi
    sta zp_player_mhp_hi
    sta player_data + PL_HP_HI
    sta player_data + PL_MHP_HI
    sta zp_player_mp
    sta zp_player_mmp
    sta zp_player_ac
    sta zp_hunger_state
    lda #1
    sta zp_player_lvl
    sta zp_player_dlvl
    lda #21
    sta zp_player_hp_lo
    sta player_data + PL_HP_LO
    lda #34
    sta zp_player_mhp_lo
    sta player_data + PL_MHP_LO
    jsr status_draw

    lda player_data + PL_FLAGS
    ora #PLF_SEARCHING
    sta player_data + PL_FLAGS
    lda zp_ui_dirty
    ora #$01
    sta zp_ui_dirty
    sei
    jsr status_draw
    cli

    lda #<expected_status_search
    sta zp_ptr0
    lda #>expected_status_search
    sta zp_ptr0_hi
    lda #21
    ldx #1                          // after the (empty) name: the race left row 21
    sei
    jsr assert_screen_string
    bcc !string_fail+

    cli

    lda #$01
    bne !store+
!string_fail:
    cli
    lda #$02
!store:
    sta tc_results + 16
    rts

// Test 22: row 21's states after the name, most urgent first, each while it
// fits before LV: (maintainer, 2026-11-12: the race left the status line and
// hunger moved up from row 23): hunger, Poisoned (VMS prt_poisoned), Search*.
// The poison ending redraws the row; after a 12-character name Poisoned does
// not fit, and Search*, which would, is not shown in its place.
test_status_poisoned_row21:
    jsr reset_shared_state
    lda #0
    sta player_data + PL_NAME
    sta status_cache_valid
    sta zp_player_hp_hi
    sta zp_player_mhp_hi
    sta player_data + PL_HP_HI
    sta player_data + PL_MHP_HI
    sta zp_player_mp
    sta zp_player_mmp
    sta zp_player_ac
    lda #HUNGER_HUNGRY
    sta zp_hunger_state
    lda #1
    sta zp_player_lvl
    sta zp_player_dlvl
    lda #21
    sta zp_player_hp_lo
    sta player_data + PL_HP_LO
    lda #34
    sta zp_player_mhp_lo
    sta player_data + PL_MHP_LO
    lda #PLF_SEARCHING
    sta player_data + PL_FLAGS
    lda #5
    sta zp_eff_poison
    jsr status_draw
    lda #<expected_status_states
    ldx #>expected_status_states
    ldy #1
    jsr assert_row21_at
    bcc !tsp_fail+
    lda #0
    sta zp_eff_poison                // the poison ends: the state changed, row 21 redraws
    lda zp_ui_dirty
    ora #$01
    sta zp_ui_dirty
    sei
    jsr status_draw
    cli
    lda #<expected_status_states_cured
    ldx #>expected_status_states_cured
    ldy #1
    jsr assert_row21_at
    bcc !tsp_fail+
    ldx #12                          // a 12-character name, poisoned again
!tsp_name:
    lda test_name12,x
    sta player_data + PL_NAME,x
    dex
    bpl !tsp_name-
    lda #5
    sta zp_eff_poison
    lda #0
    sta status_cache_valid           // a cold draw: the name is not cached
    sei
    jsr status_draw
    cli
    lda #<expected_status_long_name
    ldx #>expected_status_long_name
    ldy #0
    jsr assert_row21_at
    bcc !tsp_fail+
    lda #$01
    .byte $2c
!tsp_fail:
    lda #$00
    sta tc_results + 21
    lda #0
    sta player_data + PL_FLAGS
    sta player_data + PL_NAME
    sta zp_eff_poison
    sta zp_hunger_state
    rts

// Test 25: Row 21 "Rest*" indicator via PLF_RESTING (status_state cache diff):
// draws "Rest*" in COL_YELLOW when PLF_RESTING is set, combines with hunger
// ("Hungry Rest*"), and immediately erases when PLF_RESTING is cleared.
test_status_resting_indicator_row21:
    jsr reset_shared_state
    lda #0
    sta player_data + PL_NAME
    sta status_cache_valid
    sta player_data + PL_FLAGS
    sta zp_player_hp_hi
    sta zp_player_mhp_hi
    sta player_data + PL_HP_HI
    sta player_data + PL_MHP_HI
    sta zp_player_mp
    sta zp_player_mmp
    sta zp_player_ac
    sta zp_hunger_state
    sta zp_eff_poison
    lda #1
    sta zp_player_lvl
    sta zp_player_dlvl
    lda #21
    sta zp_player_hp_lo
    sta player_data + PL_HP_LO
    lda #34
    sta zp_player_mhp_lo
    sta player_data + PL_MHP_LO
    sei
    jsr status_draw                 // Warm cache with neither search nor rest
    cli

    // Enable PLF_RESTING without invalidating cache: status_state diff must redraw row 21
    lda #PLF_RESTING
    sta player_data + PL_FLAGS
    sei
    jsr status_draw
    cli
    lda #<expected_status_rest
    ldx #>expected_status_rest
    ldy #1
    jsr assert_row21_at
    bcc !tsr_fail+
    // Check COL_YELLOW on row 21 col 1 ('R' of "Rest*")
    lda COLOR_RAM + 21 * 40 + 1
    and #$0f
    cmp #COL_YELLOW
    bne !tsr_fail+

    // Combine with HUNGER_HUNGRY -> "Hungry Rest*"
    lda #HUNGER_HUNGRY
    sta zp_hunger_state
    sei
    jsr status_draw
    cli
    lda #<expected_status_hungry_rest
    ldx #>expected_status_hungry_rest
    ldy #1
    jsr assert_row21_at
    bcc !tsr_fail+

    // Clear PLF_RESTING -> "Rest*" immediately erased via cache diff
    lda #0
    sta player_data + PL_FLAGS
    sta zp_hunger_state
    sei
    jsr status_draw
    cli
    lda #<expected_status_rest_cleared
    ldx #>expected_status_rest_cleared
    ldy #1
    jsr assert_row21_at
    bcc !tsr_fail+

    lda #$01
    .byte $2c
!tsr_fail:
    lda #$00
    sta tc_results + 24
    lda #0
    sta player_data + PL_FLAGS
    sta zp_hunger_state
    rts

// itemdesc_put_store_slot must keep si_meta_hi's page bit: Page-1 store
// stock (Magic Shop ring, Weaponsmith dagger) named from Page 0 instead
// when the formatter stripped it to the ego ID.
test_store_slot_page1_names:
    .assert "Store-slot page test items live on Page 1", ITEM_PAGE_RING_OF_PROTECTION == ITEM_PAGE_BIT && ITEM_PAGE_DAGGER == ITEM_PAGE_BIT, true
    jsr reset_shared_state
    lda #ITEM_PAGE_RING_OF_PROTECTION
    sta item_cur_page
    ldx #ITEM_SLOT_RING_OF_PROTECTION
    jsr id_known_set
    ldx #0
    lda #ITEM_SLOT_RING_OF_PROTECTION
    ldy #ITEM_PAGE_RING_OF_PROTECTION
    jsr seed_store_slot_x
    lda #IF_IDENTIFIED
    sta si_meta + 0
    ldx #1
    lda #ITEM_SLOT_DAGGER
    ldy #ITEM_PAGE_DAGGER
    jsr seed_store_slot_x
    lda #0
    sta item_cur_page               // The formatter must take the page from si_meta_hi.

    lda #3
    ldx #0
    jsr put_store_slot_row
    lda #4
    ldx #1
    jsr put_store_slot_row

    lda #<expected_store_ring_of_protection
    sta zp_ptr0
    lda #>expected_store_ring_of_protection
    sta zp_ptr0_hi
    lda #3
    ldx #1
    jsr assert_screen_string
    bcc !fail+
    lda #<expected_store_dagger
    sta zp_ptr0
    lda #>expected_store_dagger
    sta zp_ptr0_hi
    lda #4
    ldx #1
    jsr assert_screen_string
    bcc !fail+

    lda #$01
    bne !store+
!fail:
    lda #$00
!store:
    sta tc_results + 22
    lda #0
    sta item_cur_page
    rts

// A digging tool with tool ego 2 prints "Dwarven " through put_tool_ego_prefix
// (tool_ego_pfx_lo/hi index 1 = Pick, index 3 = Shovel).
test_store_slot_dwarven_tool_prefix:
    .assert "Digging tools live on Page 0", ITEM_PAGE_PICK == 0 && ITEM_PAGE_SHOVEL == 0, true
    jsr reset_shared_state
    lda #0
    sta item_cur_page
    ldx #0
    lda #ITEM_SLOT_PICK
    ldy #(ITEM_PAGE_PICK | 2)       // tool ego 2 = Dwarven
    jsr seed_store_slot_x
    ldx #1
    lda #ITEM_SLOT_SHOVEL
    ldy #(ITEM_PAGE_SHOVEL | 2)
    jsr seed_store_slot_x

    lda #5
    ldx #0
    jsr put_store_slot_row
    lda #6
    ldx #1
    jsr put_store_slot_row

    lda #<expected_store_dwarven_pick
    sta zp_ptr0
    lda #>expected_store_dwarven_pick
    sta zp_ptr0_hi
    lda #5
    ldx #1
    jsr assert_screen_string
    bcc !fail+
    lda #<expected_store_dwarven_shovel
    sta zp_ptr0
    lda #>expected_store_dwarven_shovel
    sta zp_ptr0_hi
    lda #6
    ldx #1
    jsr assert_screen_string
    bcc !fail+

    lda #$01
    bne !store+
!fail:
    lda #$00
!store:
    sta tc_results + 23
    rts

// Seed store slot X with item slot_lo A, si_meta_hi Y, qty 1, no bonuses.
seed_store_slot_x:
    sta si_item_id,x
    tya
    sta si_meta_hi,x
    lda #1
    sta si_qty,x
    lda #0
    sta si_p1,x
    sta si_to_hit,x
    sta si_to_dam,x
    sta si_to_ac,x
    sta si_meta,x
    rts

// Format store slot X at row A, column 1.
put_store_slot_row:
    sta zp_cursor_row
    stx pssr_slot
    lda #1
    sta zp_cursor_col
    jsr screen_set_cursor
    ldx pssr_slot
    jmp itemdesc_put_store_slot
pssr_slot: .byte 0

expected_store_ring_of_protection: .text "Ring of Protection" ; .byte 0
expected_store_dagger:             .text "Dagger" ; .byte 0
expected_store_dwarven_pick:       .text "Dwarven Pick" ; .byte 0
expected_store_dwarven_shovel:     .text "Dwarven Shovel" ; .byte 0

// A/X = expected text at row 21, column Y; C set on a match.
assert_row21_at:
    sta zp_ptr0
    stx zp_ptr0_hi
    tya
    tax
    lda #21
    sei
    jsr assert_screen_string
    cli
    rts

test_inventory_identify_select_view_six_items:
    jsr reset_shared_state

    lda #$fd
    sta piw_filter
    ldx #0
!fill_loop:
    lda #ITEM_SLOT_LONG_SWORD
    sta inv_item_id,x
    .if (ITEM_PAGE_LONG_SWORD != 0) {
        lda #ITEM_PAGE_LONG_SWORD
        sta inv_ego,x
    }
    lda #1
    sta inv_qty,x
    inx
    cpx #6
    bcc !fill_loop-

    jsr ui_inv_select_display

    lda #<expected_identify_prompt_af
    sta zp_ptr0
    lda #>expected_identify_prompt_af
    sta zp_ptr0_hi
    lda #24
    ldx #7
    jsr assert_screen_string
    bcc !fail+

    lda #$01
    bne !store+
!fail:
    lda #$00
!store:
    sta tc_results + 13
    rts

test_screen_put_string_clamps_to_row:
    jsr reset_shared_state

    lda #<long_row_string
    sta zp_ptr0
    lda #>long_row_string
    sta zp_ptr0_hi
    lda #2
    sta zp_cursor_row
    lda #1
    sta zp_cursor_col
    jsr screen_put_string
    lda zp_cursor_col
    cmp #40
    bne !fail+

    lda #2
    sta zp_cursor_row
    lda #39
    sta zp_cursor_col
    jsr screen_set_cursor
    ldy #0
    lda (zp_screen_lo),y
    cmp #$39
    bne !fail+

    lda #3
    sta zp_cursor_row
    lda #0
    sta zp_cursor_col
    jsr screen_set_cursor
    ldy #0
    lda (zp_screen_lo),y
    cmp #$20
    bne !fail+

    lda #$01
    bne !store+
!fail:
    lda #$00
!store:
    sta tc_results + 14
    rts

// Gold is 24-bit (PL_GOLD_0-2): the status line printed the low 16 bits,
// so 65,547 gold showed as 11 (C128 Balrog queue, 2026-11-05). Production
// status_draw: exact up to the 40-column field's seven digits (hunger left the
// row, 2026-11-12), thousands with a "K" beyond, and a change in the top byte alone redraws the row.
test_status_gold_24bit:
    jsr reset_shared_state
    lda #0
    sta status_cache_valid
    sta zp_player_hp_hi
    sta zp_player_mhp_hi
    sta zp_player_mp
    sta zp_player_mmp
    sta zp_player_ac
    sta zp_hunger_state
    lda #1
    sta zp_player_dlvl

    lda #$0b                    // 65,547 = $01000B
    ldx #$00
    ldy #$01
    jsr set_gold_and_draw
    lda #<expected_gold_65547
    ldx #>expected_gold_65547
    jsr assert_gold_field
    bcc !fail+

    lda #$9f                    // 99,999 = $01869F: the widest exact value
    ldx #$86
    ldy #$01
    jsr set_gold_and_draw
    lda #<expected_gold_99999
    ldx #>expected_gold_99999
    jsr assert_gold_field
    bcc !fail+

    lda #$a0                    // 100,000 = $0186A0: exact, hunger gone from the row
    ldx #$86
    ldy #$01
    jsr set_gold_and_draw
    lda #<expected_gold_100000
    ldx #>expected_gold_100000
    jsr assert_gold_field
    bcc !fail+

    lda #$7f                    // 9,999,999 = $98967F: the widest exact value
    ldx #$96
    ldy #$98
    jsr set_gold_and_draw
    lda #<expected_gold_9999999
    ldx #>expected_gold_9999999
    jsr assert_gold_field
    bcc !fail+

    lda #$80                    // 10,000,000 = $989680: thousands and a K
    ldx #$96
    ldy #$98
    jsr set_gold_and_draw
    lda #<expected_gold_10000k
    ldx #>expected_gold_10000k
    jsr assert_gold_field
    bcc !fail+

    lda #$00                    // 4,096 = $001000, then 69,632 = $011000:
    ldx #$10                    // only the top byte changes
    ldy #$00
    jsr set_gold_and_draw
    lda #$00
    ldx #$10
    ldy #$01
    jsr set_gold_and_draw
    lda #<expected_gold_69632
    ldx #>expected_gold_69632
    jsr assert_gold_field
    bcc !fail+

    lda #$01
    bne !store+
!fail:
    lda #$00
!store:
    sta tc_results + 19
    rts

// A = lo, X = mid, Y = top byte of the gold; then status_draw.
set_gold_and_draw:
    sta player_data + PL_GOLD_0
    stx player_data + PL_GOLD_1
    sty player_data + PL_GOLD_2
    jmp status_draw

// A/X = expected text at the status row's "AU:" column; C set on a match.
assert_gold_field:
    sta zp_ptr0
    stx zp_ptr0_hi
    lda #23
    ldx #hal_layout_status_row23_au_col
    jmp assert_screen_string

// The character sheet prints 24-bit gold and experience in full.
test_character_gold_xp_24bit:
    jsr reset_shared_state
    lda #<test_player_name
    sta zp_ptr0
    lda #>test_player_name
    sta zp_ptr0_hi
    lda #<(player_data + PL_NAME)
    sta zp_ptr1
    lda #>(player_data + PL_NAME)
    sta zp_ptr1_hi
    jsr copy_string_zp
    lda #$0b                    // gold 65,547 = $01000B
    sta player_data + PL_GOLD_0
    lda #$00
    sta player_data + PL_GOLD_1
    lda #$01
    sta player_data + PL_GOLD_2
    lda #$70                    // experience 70,000 = $011170
    sta player_data + PL_XP_0
    lda #$11
    sta player_data + PL_XP_1
    lda #$01
    sta player_data + PL_XP_2
    jsr ui_char_display

    lda #<expected_char_gold_65547
    sta zp_ptr0
    lda #>expected_char_gold_65547
    sta zp_ptr0_hi
    lda #10
    ldx #hal_layout_character_col_l
    jsr assert_screen_string
    bcc !fail+
    lda #<expected_char_exp_70000
    sta zp_ptr0
    lda #>expected_char_exp_70000
    sta zp_ptr0_hi
    lda #10
    ldx #hal_layout_character_col_mid
    jsr assert_screen_string
    bcc !fail+

    lda #$01
    bne !store+
!fail:
    lda #$00
!store:
    sta tc_results + 20
    rts

assert_screen_string:
    sta zp_cursor_row
    stx zp_cursor_col
    jsr screen_set_cursor
    ldy #0
!loop:
    lda (zp_ptr0),y
    beq !ok+
    sta zp_temp0
    lda (zp_screen_lo),y
    cmp zp_temp0
    bne !bad+
    iny
    cpy #40
    bcc !loop-
!bad:
    clc
    rts

hist_msg_a: .text "A" ; .byte 0
hist_msg_b: .text "B" ; .byte 0
hist_msg_c: .text "C" ; .byte 0
hist_msg_d: .text "D" ; .byte 0
hist_msg_e: .text "E" ; .byte 0
hist_msg_f: .text "F" ; .byte 0
hist_msg_g: .text "G" ; .byte 0
hist_msg_h: .text "H" ; .byte 0
hist_msg_i: .text "I" ; .byte 0
hist_msg_one: .text "ONE" ; .byte 0
hist_msg_two: .text "TWO" ; .byte 0
hist_msg_three: .text "THREE" ; .byte 0
expected_more_resume_row0: .text "THREE" ; .byte 0
!ok:
    sec
    rts

copy_string_zp:
    ldy #0
!loop:
    lda (zp_ptr0),y
    sta (zp_ptr1),y
    beq !done+
    iny
    cpy #40
    bcc !loop-
!done:
    rts

test_input_get_key:
    ldx test_key_idx
    cpx test_key_len
    bcs !default+
    lda test_key_script,x
    inx
    stx test_key_idx
    rts
!default:
    lda #$51
    rts

test_key_script: .fill 4, 0
test_key_len:    .byte 0
test_key_idx:    .byte 0

test_home_clear_once:
    lda test_home_clear_countdown
    beq !skip+
    dec test_home_clear_countdown
    jmp ui_clear_full_screen_safe
!skip:
    rts
test_home_clear_countdown: .byte 0
stale_store_footer:
    .text "B)uy  S)ell  Q)uit" ; .byte 0

test_player_name:
    .text "TESTER" ; .byte 0
test_creature_name:
    .text "KOBOLD" ; .byte 0
expected_help_movement:
    .text "Movement" ; .byte 0
expected_help_actions:
    .text "Actions" ; .byte 0
expected_help_more_keys:
    .text "Keypad" ; .byte 0
expected_help_notes:
    .text "Letters" ; .byte 0
expected_help_legend:
    .text "Map Terrain" ; .byte 0
expected_help_legend_r12_armor:
    .byte $5b, $20, 0
expected_help_legend_r12_helm:
    .byte $5d, $20, 0
expected_help_legend_r13_ammo:
    .byte $1b, $20, 0
expected_help_legend_r13_bow:
    .byte $1c, $20, 0
expected_inventory_line:
    .byte $01
    .text ") Long Sword (Slay Evil) (magik)" ; .byte 0
expected_inventory_plain_line:
    .byte $01
    .text ") Long Sword" ; .byte 0
expected_filtered_inv_line_a:
    .byte $01
    .text ") " ; .byte 0
expected_filtered_inv_line_b:
    .byte $02
    .text ") " ; .byte 0
expected_filtered_book_line_a:
    .byte $01
    .text ") Holy Book of Prayers Beginners Handb" ; .byte 0
expected_filtered_book_line_b:
    .byte $02
    .text ") Holy Book of Prayers Words of Wisdom" ; .byte 0
expected_store_line:
    .byte $01
    .text ") Ration of Food" ; .byte 0
expected_filtered_eq_weapon:
    .byte $01
    .text ") Weapon: " ; .byte 0
expected_filtered_eq_light:
    .byte $02
    .text ") Light: " ; .byte 0
expected_quaff_prompt_ab:
    .text "Quaff which potion (a-b)?" ; .byte 0
expected_identify_prompt_af:
    .text "Identify which item (a-" ; .byte $06 ; .text ")?" ; .byte 0
expected_equip_line:
    .byte $01
    .text ") Weapon: Long Sword (Slay Evil)" ; .byte 0
expected_equip_wrap_name:
    .byte $01
    .text ") Weapon: Mace (Holy Avenger)" ; .byte 0
expected_equip_wrap_bonus:
    .text "(+13,+25)" ; .byte 0
expected_equip_wrap_next:
    .text "Body:   (none)" ; .byte 0
expected_equip_wrap2_name:
    .byte $01
    .text ") Weapon: Two-Handed Sword" ; .byte 0
expected_equip_wrap2_cont:
    .text "(Holy Avenger) (+13,+25)" ; .byte 0
expected_recall_lv:
    .text "LV 7" ; .byte 0
expected_recall_hp:
    .byte $31, $44, $38, 0
expected_recall_atk:
    .byte $48, $49, $54, $20, $32, $44, $36, 0
expected_home_line:
    .byte $01
    .text ") Dagger" ; .byte 0
expected_status_hp_shrunk:
    .text "HP:5/21   " ; .byte 0
expected_status_hp_after_clear:
    .text "HP:21/34" ; .byte 0
expected_status_hp_after_modal_clear:
    .text "HP:21/34" ; .byte 0
expected_status_search:
    .text "Search*" ; .byte 0
expected_status_rest:
    .text "Rest*" ; .byte 0
expected_status_hungry_rest:
    .text "Hungry Rest*" ; .byte 0
expected_status_rest_cleared:
    .text "     " ; .byte 0
expected_status_states:
    .text "Hungry Poisoned Search*" ; .byte 0
expected_status_states_cured:
    .text "Hungry Search*  " ; .byte 0
expected_status_long_name:
    .text "ABCDEFGHIJKL Hungry         LV:" ; .byte 0
test_name12:
    .text "ABCDEFGHIJKL" ; .byte 0
expected_gold_65547:
    .text "AU:65547 " ; .byte 0
expected_gold_99999:
    .text "AU:99999 " ; .byte 0
expected_gold_100000:
    .text "AU:100000 " ; .byte 0
expected_gold_9999999:
    .text "AU:9999999" ; .byte 0
expected_gold_10000k:
    .text "AU:10000K " ; .byte 0
expected_gold_69632:
    .text "AU:69632 " ; .byte 0
expected_char_gold_65547:
    .text "Gold: 65547 " ; .byte 0
expected_char_exp_70000:
    .text "EXP:70000" ; .byte 0
expected_char_sex_male:
    .text "Sex: Male" ; .byte 0
expected_char_title_init:
    .text "Title: Initiate" ; .byte 0
expected_char_age15:
    .text "Age:15" ; .byte 0
expected_char_wt160:
    .text "Wt:160lb" ; .byte 0
expected_char_hit3:
    .text "Hit:+3" ; .byte 0
expected_char_hunger_full:
    .text "Hunger: Full" ; .byte 0
expected_burden_13_130:
    .text "Burden: 13.0/130.0 lb" ; .byte 0
expected_burden_0_130:
    .text "Burden: 0.0/130.0 lb" ; .byte 0
long_row_string:
    .text "1234567890123456789012345678901234567890" ; .byte 0

ui_views_part1_end:
.assert "UI views part 1 stays below MAP_BASE", ui_views_part1_end <= MAP_BASE, true
