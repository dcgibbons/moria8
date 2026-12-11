#importonce
// ui_restore.s — Shared gameplay-view restore helpers for modal UI flows

ui_reset_message_state:
    lda #0
    sta zp_msg_flags
    sta msg_row1_col
    rts

// ui_view_restore_modal_overlay — dismiss a read-only overlay and redraw gameplay
// Used by help/inventory/spell-pick flows that return to the caller for more UI.
// Preserves: nothing
ui_view_restore_modal_overlay:
    jsr ui_reset_message_state
#if HAL_PLATFORM_RESTORE_TIER_AFTER_OVERLAY
    // C64 overlays overwrite the live tier window at $E000, so gameplay-view
    // restore must re-establish the current dungeon tier before redraw.
    jsr tier_restore_after_overlay
#endif
    lda #COL_BLACK
    sta zp_text_color
#if HAL_PLATFORM_GENERATION_BUSY_NATIVE
	    jsr hal_screen_clear_native
#else
	    jsr ui_help_clear_all
#endif
	    jsr viewport_update
	    jsr render_viewport
#if HAL_PLATFORM_MONSTER_TURN_TRAMPOLINE
	    jsr tramp_status_draw
#else
	    jsr status_draw
#endif
    rts

// ui_view_redraw_gameplay_view — rebuild the gameplay view after a full-screen modal
// Used by wizard/menu-style flows that replace the whole screen.
// Preserves: nothing
ui_view_redraw_gameplay_view:
    jsr ui_reset_message_state
#if HAL_PLATFORM_RESTORE_TIER_AFTER_OVERLAY
    // C64 overlays overwrite the live tier window at $E000, so gameplay-view
    // restore must re-establish the current dungeon tier before redraw.
    jsr tier_restore_after_overlay
#endif
#if HAL_PLATFORM_GENERATION_BUSY_NATIVE
	    jsr hal_screen_clear_native
#else
	    jsr ui_clear_full_screen_safe
#endif
	    jsr viewport_update
	    jsr render_viewport
#if HAL_PLATFORM_MONSTER_TURN_TRAMPOLINE
    jmp tramp_status_draw
#else
    jmp status_draw
#endif
    rts
