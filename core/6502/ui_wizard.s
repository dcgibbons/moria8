#importonce
// ui_wizard.s — Wizard Mode menu and command handlers in OVL.UI

#import "ui_restore.s"
#import "input_ui_helpers.s"

.const UWIZ_TITLE_COL  = hal_layout_wizard_title_col
.const UWIZ_MENU_COL   = hal_layout_wizard_menu_col
.const UWIZ_FOOTER_COL = hal_layout_wizard_footer_col

ui_wizard_msg_lo: .byte 0
ui_wizard_msg_hi: .byte 0

ui_wizard_display:
    lda zp_game_flags
    and #GAME_FLAG_WIZARD
    bne !wiz_menu+
    lda #<wiz_confirm_str
    ldy #>wiz_confirm_str
    jsr msg_print_ay
    jsr input_prepare_followup_key
    jsr hal_input_get_key
    cmp #$59                    // Y
    beq !wiz_enable+
    cmp #$D9                    // SHIFT+Y fallback
    beq !wiz_enable+
    rts
!wiz_enable:
    lda zp_game_flags
    ora #GAME_FLAG_WIZARD
    sta zp_game_flags
    lda #<wiz_enabled_str
    ldy #>wiz_enabled_str
    jmp msg_print_ay              // tail call
!wiz_menu:
    jsr ui_wizard_draw_menu
    jsr input_prepare_followup_key
    jsr hal_input_get_key
    cmp #$51                    // Q
    beq !wiz_cancel+
    jsr input_is_modal_escape_key
    beq !wiz_cancel+
    cmp #$48                    // H
    beq !wiz_heal+
    cmp #$41                    // A
    beq !wiz_reveal+
    cmp #$49                    // I
    beq !wiz_identify+
    cmp #$58                    // X
    beq !wiz_gain+
    cmp #$54                    // T
    beq !wiz_teleport+
    cmp #$57                    // W
    beq !wiz_wall+
    cmp #$53                    // S
    beq !wiz_summon+
    cmp #$47                    // G
    beq !wiz_item+
    cmp #$4c                    // L
    beq !wiz_jump+
!wiz_cancel:
    jmp ui_wizard_restore_gameplay_view
!wiz_heal:
    jmp ui_wizard_cmd_heal_cure
!wiz_reveal:
    jmp ui_wizard_cmd_reveal
!wiz_identify:
    jmp ui_wizard_cmd_identify
!wiz_gain:
    jmp ui_wizard_cmd_gain_level
!wiz_teleport:
    jmp ui_wizard_cmd_teleport
!wiz_wall:
    jmp ui_wizard_cmd_wall_walk
!wiz_summon:
    jmp ui_wizard_cmd_summon
!wiz_item:
    jmp ui_wizard_cmd_generate_item
!wiz_jump:
    jmp ui_wizard_cmd_level_jump

// wiz_put_menu_row — A/Y = a menu line, X = its row, at UWIZ_MENU_COL.
wiz_put_menu_row:
    stx zp_cursor_row
    ldx #UWIZ_MENU_COL
    stx zp_cursor_col
    jmp screen_put_string_ay

ui_wizard_draw_menu:
    lda #COL_WHITE
    sta zp_text_color
    jsr ui_help_clear_all
#if HAL_LAYOUT_WIZARD_40COL_MENU
    lda #0
    sta zp_cursor_row
    lda #UWIZ_TITLE_COL
    sta zp_cursor_col
    lda #<wiz_title_str
    ldy #>wiz_title_str
    jsr screen_put_string_ay

    lda #COL_LGREY
    sta zp_text_color

    ldx #2
    lda #<wiz_row1_str
    ldy #>wiz_row1_str
    jsr wiz_put_menu_row

    ldx #3
    lda #<wiz_row2_str
    ldy #>wiz_row2_str
    jsr wiz_put_menu_row

    ldx #4
    lda #<wiz_row3_str
    ldy #>wiz_row3_str
    jsr wiz_put_menu_row

    lda #5
    sta zp_cursor_row
    lda #4
    sta zp_cursor_col
    lda #<wiz_row4_str
    ldy #>wiz_row4_str
    jsr screen_put_string_ay

    lda #18
    sta zp_cursor_row
    lda #UWIZ_FOOTER_COL
    sta zp_cursor_col
    lda #<wiz_footer_str
    ldy #>wiz_footer_str
    jmp screen_put_string_ay              // tail call
#else
    lda #0
    sta zp_cursor_row
    lda #UWIZ_TITLE_COL
    sta zp_cursor_col
    lda #<wiz_title_str
    ldy #>wiz_title_str
    jsr screen_put_string_ay

    lda #COL_LGREY
    sta zp_text_color

    ldx #2
    lda #<wiz_l_str
    ldy #>wiz_l_str
    jsr wiz_put_menu_row

    ldx #3
    lda #<wiz_a_str
    ldy #>wiz_a_str
    jsr wiz_put_menu_row

    ldx #4
    lda #<wiz_h_str
    ldy #>wiz_h_str
    jsr wiz_put_menu_row

    ldx #5
    lda #<wiz_i_str
    ldy #>wiz_i_str
    jsr wiz_put_menu_row

    ldx #6
    lda #<wiz_x_str
    ldy #>wiz_x_str
    jsr wiz_put_menu_row

    ldx #7
    lda #<wiz_g_str
    ldy #>wiz_g_str
    jsr wiz_put_menu_row

    ldx #8
    lda #<wiz_s_str
    ldy #>wiz_s_str
    jsr wiz_put_menu_row

    ldx #9
    lda #<wiz_t_str
    ldy #>wiz_t_str
    jsr wiz_put_menu_row

    ldx #10
    lda #<wiz_w_str
    ldy #>wiz_w_str
    jsr wiz_put_menu_row

    lda #COL_WHITE
    sta zp_text_color
    lda #18
    sta zp_cursor_row
    lda #UWIZ_FOOTER_COL
    sta zp_cursor_col
    lda #<wiz_footer_str
    ldy #>wiz_footer_str
    jmp screen_put_string_ay              // tail call
#endif

ui_wizard_cmd_heal_cure:
    lda player_data + PL_MHP_LO
    sta player_data + PL_HP_LO
    sta zp_player_hp_lo
    sta zp_player_mhp_lo
    lda player_data + PL_MHP_HI
    sta player_data + PL_HP_HI
    sta zp_player_hp_hi
    sta zp_player_mhp_hi
    lda player_data + PL_MAX_MANA
    sta player_data + PL_MANA
    sta zp_player_mp
    sta zp_player_mmp
    lda #0
    sta zp_eff_poison
    sta zp_eff_blind
    sta zp_eff_confuse
    sta zp_eff_paralyze
    sta zp_eff_speed
    sta zp_eff_slow
    sta zp_eff_word_recall
    sta eff_fear_timer
    jmp ui_wizard_done_message

ui_wizard_cmd_reveal:
#if HAL_PLATFORM_WIZARD_REVEAL_TRAMPOLINE
    jsr wizard_reveal_level_from_overlay
#else
    jsr wizard_reveal_level
#endif
    jmp ui_wizard_done_message

ui_wizard_cmd_identify:
    ldx #TOTAL_INV_SLOTS - 1
!wiz_ident_loop:
    lda inv_item_id,x
    cmp #FI_EMPTY
    beq !wiz_ident_next+
    lda inv_flags,x
    and #~IF_SENSED & $ff
    ora #IF_IDENTIFIED
    sta inv_flags,x
    lda inv_ego,x
    and #ITEM_PAGE_BIT
    sta item_cur_page
    lda inv_item_id,x
    tay
    jsr id_known_set_y
!wiz_ident_next:
    dex
    bpl !wiz_ident_loop-
    jmp ui_wizard_done_message

ui_wizard_cmd_gain_level:
    lda zp_player_lvl
    cmp #40
    bcc !wiz_gain_ok+
    lda #<wiz_max_level_str
    sta zp_ptr0
    lda #>wiz_max_level_str
    sta zp_ptr0_hi
    jmp ui_wizard_restore_gameplay_with_message
!wiz_gain_ok:
    jsr combat_compute_level_threshold
    lda player_data + PL_XP_2
    cmp ccl_adj_2
    bcc !wiz_set_xp+
    bne !wiz_do_level+
    lda player_data + PL_XP_1
    cmp ccl_adj_1
    bcc !wiz_set_xp+
    bne !wiz_do_level+
    lda player_data + PL_XP_0
    cmp ccl_adj_0
    bcs !wiz_do_level+
!wiz_set_xp:
    lda ccl_adj_0
    sta player_data + PL_XP_0
    lda ccl_adj_1
    sta player_data + PL_XP_1
    lda ccl_adj_2
    sta player_data + PL_XP_2
    lda #0
    sta player_data + PL_XP_FRAC_LO
    sta player_data + PL_XP_FRAC_HI
    jsr player_sync_max_xp
!wiz_do_level:
    jsr ui_wizard_restore_gameplay_view
#if HAL_PLATFORM_WIZARD_LEVELUP_RESTORE_MODAL
    jsr tramp_combat_apply_levelup_modal
#else
    jsr combat_apply_levelup
#endif
#if HAL_PLATFORM_MONSTER_TURN_TRAMPOLINE
    jmp tramp_status_draw              // tail call
#else
    jmp status_draw              // tail call
#endif

ui_wizard_cmd_teleport:
    jsr eff_teleport_self
    jmp ui_wizard_restore_gameplay_with_visibility_message

ui_wizard_cmd_wall_walk:
    lda wizard_wall_walk_enabled
    eor #1
    sta wizard_wall_walk_enabled
    beq !wiz_wall_off+
    lda #<wiz_wall_on_str
    sta zp_ptr0
    lda #>wiz_wall_on_str
    sta zp_ptr0_hi
    jmp ui_wizard_restore_gameplay_with_message
!wiz_wall_off:
    lda #<wiz_wall_off_str
    sta zp_ptr0
    lda #>wiz_wall_off_str
    sta zp_ptr0_hi
    jmp ui_wizard_restore_gameplay_with_message

ui_wizard_cmd_summon:
    lda zp_player_x
    sta fae_cx
    lda zp_player_y
    sta fae_cy
    jsr find_adjacent_empty
    bcs !wiz_adj_ok+
    jmp ui_wizard_fail_message
!wiz_adj_ok:
    jsr tier_check_transition
    jsr pick_wizard_summon_creature_type
    jsr monster_spawn_one
    bcs !wiz_summon_ok+
    jmp ui_wizard_fail_message
!wiz_summon_ok:
    jmp ui_wizard_restore_gameplay_with_visibility_message

ui_wizard_cmd_generate_item:
    lda #<wiz_item_prompt_str
    sta zp_ptr0
    lda #>wiz_item_prompt_str
    sta zp_ptr0_hi
    lda #<WIZARD_MAX_ITEM
    ldy #>WIZARD_MAX_ITEM
    jsr ui_wizard_prompt_three_digit
    bcs !wiz_item_have+
    jsr ui_view_return_to_gameplay_view
    rts
!wiz_item_have:
    lda zp_player_x
    sta fi_add_x
    lda zp_player_y
    sta fi_add_y
    jsr fi_add_clear_plain_meta
    lda wizard_prompt_value
    ldy wizard_prompt_value_hi
    jsr item_unpack_id_ay
    sta fi_add_id
    jsr wizard_generate_item_execute
    bcs !wiz_item_ok+
    jmp ui_wizard_fail_message
!wiz_item_ok:
    jmp ui_wizard_restore_gameplay_with_visibility_message

ui_wizard_cmd_level_jump:
    lda #<wiz_jump_prompt_str
    sta zp_ptr0
    lda #>wiz_jump_prompt_str
    sta zp_ptr0_hi
    lda #WIZARD_MAX_DLVL
    jsr ui_wizard_prompt_two_digit
    bcs !wiz_jump_have+
    jsr ui_view_return_to_gameplay_view
    rts
!wiz_jump_have:
    lda wizard_prompt_value
    sta wizard_target_depth
    jmp wizard_execute_level_jump

ui_wizard_prompt_two_digit:
    ldy #0
ui_wizard_prompt_three_digit:
    sta wizard_prompt_max
    sty wizard_prompt_max_hi
    jsr ui_help_clear_all
    lda #COL_WHITE
    sta zp_text_color
    lda #5
    sta zp_cursor_row
    lda #(SCREEN_COLS - 24) / 2
    sta zp_cursor_col
    jsr hal_screen_put_string
    lda zp_cursor_col
    sta wizard_prompt_input_col
    lda #0
    sta wizard_num_digits
!wiz_num_loop:
    jsr input_prepare_followup_key
    jsr hal_input_get_key
    cmp #$0d
    bne !wiz_num_not_ret+
    lda wizard_num_digits
    beq !wiz_num_loop-
    jsr ui_wizard_parse_two_digit
    bcs !wiz_num_ok+
    jsr wizard_prompt_bad_value
    jmp !wiz_num_loop-
!wiz_num_ok:
    sec
    rts
!wiz_num_not_ret:
    cmp #$51
    beq !wiz_num_cancel+
    cmp #$20
    beq !wiz_num_cancel+
    jsr input_is_modal_escape_key
    beq !wiz_num_cancel+
    cmp #$14
    bne !wiz_num_not_del+
    lda wizard_num_digits
    beq !wiz_num_loop-
    dec wizard_num_digits
    dec zp_cursor_col
    lda #$20
    jsr hal_screen_put_char
    dec zp_cursor_col
    jmp !wiz_num_loop-
!wiz_num_not_del:
    cmp #$30
    bcc !wiz_num_loop-
    cmp #$3a
    bcs !wiz_num_loop-
    ldx wizard_num_digits
    cpx #3
    bcs !wiz_num_loop-
    sta wizard_num_buf0,x
    jsr hal_screen_put_char
    inc wizard_num_digits
    jmp !wiz_num_loop-
!wiz_num_cancel:
    clc
    rts

ui_wizard_parse_two_digit:
    lda #0
    sta wizard_prompt_value
    sta wizard_prompt_value_hi
    ldx #0
!wiz_pd_loop:
    cpx wizard_num_digits
    bcs !wiz_pd_done+
    asl wizard_prompt_value
    rol wizard_prompt_value_hi  // ×2
    lda wizard_prompt_value
    sta zp_temp0
    lda wizard_prompt_value_hi
    sta zp_temp1
    asl wizard_prompt_value
    rol wizard_prompt_value_hi  // ×4
    asl wizard_prompt_value
    rol wizard_prompt_value_hi  // ×8
    lda wizard_prompt_value
    clc
    adc zp_temp0
    sta wizard_prompt_value
    lda wizard_prompt_value_hi
    adc zp_temp1
    sta wizard_prompt_value_hi  // ×10
    lda wizard_num_buf0,x
    sec
    sbc #$30
    clc
    adc wizard_prompt_value
    sta wizard_prompt_value
    bcc !wiz_pd_no_c+
    inc wizard_prompt_value_hi
!wiz_pd_no_c:
    inx
    jmp !wiz_pd_loop-
!wiz_pd_done:
    lda wizard_prompt_value_hi
    cmp wizard_prompt_max_hi
    bcc !wiz_parse_ok+
    bne !wiz_parse_fail+
    lda wizard_prompt_value
    cmp wizard_prompt_max
    bcc !wiz_parse_ok+
    beq !wiz_parse_ok+
!wiz_parse_fail:
    clc
    rts
!wiz_parse_ok:
    sec
    rts

ui_wizard_restore_gameplay_with_visibility_message:
    jsr update_visibility
    lda #<wiz_done_str
    sta zp_ptr0
    lda #>wiz_done_str
    sta zp_ptr0_hi
    jmp ui_wizard_restore_gameplay_with_message

ui_wizard_fail_message:
    lda #<wiz_fail_str
    sta zp_ptr0
    lda #>wiz_fail_str
    sta zp_ptr0_hi
    jmp ui_wizard_restore_gameplay_with_message

ui_wizard_done_message:
    lda #<wiz_done_str
    sta zp_ptr0
    lda #>wiz_done_str
    sta zp_ptr0_hi

ui_wizard_restore_gameplay_with_message:
    lda zp_ptr0
    sta ui_wizard_msg_lo
    lda zp_ptr0_hi
    sta ui_wizard_msg_hi
    jsr ui_view_redraw_gameplay_view
#if C64_TEST_SCRIPTED_WIZARD_ITEM_PRODUCT
c64_test_wizard_item_redraw_done_sym:
#endif
    lda ui_wizard_msg_lo
    sta zp_ptr0
    lda ui_wizard_msg_hi
    sta zp_ptr0_hi
    jmp msg_print              // tail call

.label ui_wizard_restore_gameplay_view = ui_view_redraw_gameplay_view

#if HAL_LAYOUT_WIZARD_40COL_MENU
wiz_title_str:
    .text "WIZARD MODE" ; .byte 0
wiz_row1_str:
    .text "L jump    A reveal    H heal" ; .byte 0
wiz_row2_str:
    .text "I ident   X level     G item" ; .byte 0
wiz_row3_str:
    .text "S summon  T tele      W wall" ; .byte 0
wiz_row4_str:
wiz_footer_str:                 // one copy: the same words
    .text "Q to cancel" ; .byte 0
#else
wiz_title_str:
    .text "WIZARD" ; .byte 0
wiz_l_str:
    .text "L) Jump" ; .byte 0
wiz_a_str:
    .text "A) Reveal" ; .byte 0
wiz_h_str:
    .text "H) Heal" ; .byte 0
wiz_i_str:
    .text "I) Identify" ; .byte 0
wiz_x_str:
    .text "X) Gain lvl" ; .byte 0
wiz_g_str:
    .text "G) Item by id" ; .byte 0
wiz_s_str:
    .text "S) Summon" ; .byte 0
wiz_t_str:
    .text "T) Teleport" ; .byte 0
wiz_w_str:
    .text "W) Wall walk" ; .byte 0
wiz_footer_str:
    .text "Q to cancel" ; .byte 0
#endif
wiz_max_level_str:
    .text "MAX" ; .byte 0
wiz_confirm_str:
    .text "WIZARD? (Y/N)" ; .byte 0
wiz_enabled_str:
    .text "WIZARD ON" ; .byte 0
wiz_wall_on_str:
    .text "WALL ON" ; .byte 0
wiz_wall_off_str:
    .text "WALL OFF" ; .byte 0
wiz_done_str:
    .text "OK" ; .byte 0
wiz_fail_str:
    .text "FAIL" ; .byte 0
wiz_item_prompt_str:
    // The range follows the catalog (docs/WIZARD.md; tools/check_wizard_doc.py)
    .text "ITEM 0-" + toIntString(ITEM_TYPE_COUNT - 1) + ": " ; .byte 0
wiz_jump_prompt_str:
    .text "DLVL 0-99: " ; .byte 0
