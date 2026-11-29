// input.s — Plus/4 keyboard input and command parsing

#import "../../../core/6502/input_contract.s"
#import "../../../core/6502/input_tables.s"
#import "../../../core/6502/input_run_cancel.s"

.const KERNAL_SCNKEY = $ff9f
.const KERNAL_GETIN  = $ffe4
.const TED_KEY_LATCH = $ff08
.const PLUS4_KEY_SELECT = $fd30
.const hal_input_kbdbuf_count = $c6
.const hal_input_modal_dismiss_uses_fast_key = false
.const hal_input_followup_uses_fast_key = false
.const hal_input_selectable_overlay_prepare_followup = false
.const hal_input_modal_escape_primary = $03
.const hal_input_modal_escape_secondary = $1b
.const hal_input_flush_run_cancel_buffer = true
#define HAL_INPUT_FLUSH_RUN_CANCEL_BUFFER
.const hal_input_help_footer_uses_esc_stop = false
.const hal_input_inventory_letter_normalize_shifted = false
.const hal_input_selectable_overlay_filter_help_key = false

input_lock_charset_switch:
    jmp plus4_display_resync

input_run_key_held:
    jmp plus4_any_nonmodifier_key_held

input_run_key_check:
    jmp input_run_key_held

input_run_cancel_check:
    jsr input_run_key_held
    jmp input_run_process_sample

.label hal_input_get_key = input_get_key
.label hal_input_get_text_char = input_get_key
.label hal_input_get_command = input_get_command
.label hal_input_wait_release = input_wait_release
.label hal_input_any_key_held = input_run_key_held
.label hal_input_run_cancel_check = input_run_cancel_check
.label hal_input_followup_prepare = input_noop
.label hal_input_modal_prepare = input_modal_prepare
.label hal_input_modal_finish = input_noop

input_modal_prepare:
    lda #0
    sta zp_kbdbuf_count
    jmp input_wait_release

input_noop:
    rts

input_get_key:
#if PLUS4_TEST_SCRIPTED_DISK_SETUP_PRODUCT || PLUS4_TEST_SCRIPTED_DISK_SETUP_SINGLE_DRIVE_RETURN_PRODUCT || PLUS4_TEST_SCRIPTED_LOAD_RESUME_PRODUCT || PLUS4_TEST_SCRIPTED_LOAD_MISSING_SAVE_PRODUCT || PLUS4_TEST_SCRIPTED_SAVE_WRITE_PRODUCT || PLUS4_TEST_SCRIPTED_SAVE_MEDIA_FAIL_PRODUCT || PLUS4_TEST_SCRIPTED_CHANGE_SAVE_DRIVE_PRODUCT || PLUS4_TEST_SCRIPTED_SINGLE_DRIVE_SAVE_RETURN_PRODUCT || PLUS4_TEST_SCRIPTED_SINGLE_DRIVE_SAVE_WRONG_MEDIA_PRODUCT || PLUS4_TEST_SCRIPTED_SINGLE_DRIVE_LOAD_WRONG_MEDIA_PRODUCT || PLUS4_TEST_SCRIPTED_SINGLE_DRIVE_FRESH_SAVE_PRODUCT || PLUS4_TEST_SCRIPTED_SINGLE_DRIVE_LOAD_RETURN_PRODUCT || PLUS4_TEST_SCRIPTED_LOAD_THEN_SAVE_NEW_EMPTY_PRODUCT || PLUS4_TEST_SCRIPTED_SINGLE_DRIVE_LOAD_CORRUPT_PRODUCT || PLUS4_TEST_SCRIPTED_LOAD_WRONG_MEDIA_PRODUCT || PLUS4_TEST_SCRIPTED_DEATH_RETURN_PRODUCT || PLUS4_TEST_SCRIPTED_NEW_GAME_PRODUCT || PLUS4_TEST_SCRIPTED_DUNGEON_ENTRY_PRODUCT || PLUS4_TEST_SCRIPTED_DUNGEON_ASCENT_PRODUCT || PLUS4_TEST_SCRIPTED_RETIREMENT_PRODUCT || PLUS4_TEST_SCRIPTED_WAND_SELECTOR_PRODUCT || PLUS4_TEST_SCRIPTED_DISARM_PRODUCT || PLUS4_TEST_SCRIPTED_CHEST_OPEN_PRODUCT || PLUS4_TEST_SCRIPTED_EXCHANGE_PRODUCT || PLUS4_TEST_SCRIPTED_BALROG_PRODUCT || PLUS4_TEST_SCRIPTED_HOT_RES_PRODUCT
    ldx plus4_test_key_index
#if PLUS4_TEST_SCRIPTED_HOT_RES_PRODUCT
    cpx #10
    bne !hot_res_chk_warm+
plus4_test_hot_res_wait_for_harness:
    jmp plus4_test_hot_res_wait_for_harness
!hot_res_chk_warm:
    cpx #13
    bne plus4_test_hot_res_continue
plus4_test_hot_res_warm_wait:
    jmp plus4_test_hot_res_warm_wait
plus4_test_hot_res_continue:
#endif
    lda plus4_test_key_script,x
    beq !wait+
    inc plus4_test_key_index
    rts
!wait:
plus4_test_script_exhausted_wait:
    jmp plus4_test_script_exhausted_wait
plus4_test_key_index: .byte 0
plus4_test_key_script:
#if PLUS4_TEST_SCRIPTED_LOAD_RESUME_PRODUCT
    .byte $4c, 0                                 // L
#elif PLUS4_TEST_SCRIPTED_DISK_SETUP_SINGLE_DRIVE_RETURN_PRODUCT
    .byte $44, $33, $20, $20, 0                  // D, Done, save prompt, program prompt
#elif PLUS4_TEST_SCRIPTED_LOAD_MISSING_SAVE_PRODUCT
    .byte $4c, $20, $20, 0                       // L, dismiss missing-save, dismiss program prompt
#elif PLUS4_TEST_SCRIPTED_SAVE_WRITE_PRODUCT
    .byte $4c, $d3, $59, $20, 0                  // L, SHIFT+S, Y overwrite, dismiss saved message
#elif PLUS4_TEST_SCRIPTED_SAVE_MEDIA_FAIL_PRODUCT
    .byte $20, 0                                  // Dismiss forced save-media failure
#elif PLUS4_TEST_SCRIPTED_CHANGE_SAVE_DRIVE_PRODUCT
    .byte $20, 0                                  // Dismiss saved message if shown
#elif PLUS4_TEST_SCRIPTED_SINGLE_DRIVE_SAVE_RETURN_PRODUCT
    .byte $59, $20, $20, $20, 0                   // Y overwrite, failed prompt, error, retry
#elif PLUS4_TEST_SCRIPTED_SINGLE_DRIVE_SAVE_WRONG_MEDIA_PRODUCT
    .byte $20, $20, $20, 0                        // Save prompt, setup insert prompt, program-disk warning
#elif PLUS4_TEST_SCRIPTED_SINGLE_DRIVE_LOAD_WRONG_MEDIA_PRODUCT
    .byte $20, $20, 0                              // Save prompt, setup insert prompt
#elif PLUS4_TEST_SCRIPTED_SINGLE_DRIVE_FRESH_SAVE_PRODUCT
#if PLUS4_TEST_SCRIPTED_SINGLE_DRIVE_FRESH_SAVE_NO_INIT
    .byte $20, $20, $4e, 0                         // Save prompt, setup insert, do not initialize
#else
    .byte $20, $20, $59, $20, 0                    // Save prompt, setup insert, initialize, program prompt
#endif
#elif PLUS4_TEST_SCRIPTED_SINGLE_DRIVE_LOAD_RETURN_PRODUCT
    .byte $20, 0                                  // Dismiss insert-program prompt
#elif PLUS4_TEST_SCRIPTED_LOAD_THEN_SAVE_NEW_EMPTY_PRODUCT
    .byte $20, $20, $20, $20, $59, $20, $20, 0         // Load save prompt, save prompt, program prompt, insert save prompt, initialize, saved, program prompt
#elif PLUS4_TEST_SCRIPTED_SINGLE_DRIVE_LOAD_CORRUPT_PRODUCT
    .byte $20, $20, $20, 0                        // Save prompt, corrupt prompt, program prompt
#elif PLUS4_TEST_SCRIPTED_LOAD_WRONG_MEDIA_PRODUCT
    .byte $4c, 0                                 // L
#elif PLUS4_TEST_SCRIPTED_DEATH_RETURN_PRODUCT
    .byte $20, 0                                  // Dismiss insert-save prompt
#elif PLUS4_TEST_SCRIPTED_NEW_GAME_PRODUCT
    .byte $4e, $41, $0d, $41, $41, $0d, $41, $20, $45, 0 // N, race A, accept stats, class A, name A, gender A, dismiss summary, equipment
#elif PLUS4_TEST_SCRIPTED_DUNGEON_ENTRY_PRODUCT
    .byte $4e, $41, $0d, $41, $41, $0d, $41, $20, $4c, $3e, 0 // New game, move east to stairs, descend
#elif PLUS4_TEST_SCRIPTED_DUNGEON_ASCENT_PRODUCT
    .byte $4e, $41, $0d, $41, $41, $0d, $41, $20, $4c, $3e, $3c, 0 // New game, descend, immediately ascend from up-stairs
#elif PLUS4_TEST_SCRIPTED_RETIREMENT_PRODUCT
    .byte $20, 0                                  // Dismiss royal screen
#elif PLUS4_TEST_SCRIPTED_WAND_SELECTOR_PRODUCT
    .byte $3f, $43, 0                         // ?, C
#elif PLUS4_TEST_SCRIPTED_DISARM_PRODUCT
    .byte $4e, $41, $0d, $41, $41, $0d, $41, $20, $4c, $3e, $20, $c4, $4c, $20, 0 // New game, descend, dismiss, SHIFT+D east, SPACE
#elif PLUS4_TEST_SCRIPTED_CHEST_OPEN_PRODUCT
    .byte $4e, $41, $0d, $41, $41, $0d, $41, $20, $4c, $3e, $4f, $4c, 0 // New game, descend, Open east
#elif PLUS4_TEST_SCRIPTED_EXCHANGE_PRODUCT
    .byte $4e, $41, $0d, $41, $41, $0d, $41, $20, $d8, $d8, 0 // New game, SHIFT+X refused (cursed), SHIFT+X swaps
#elif PLUS4_TEST_SCRIPTED_BALROG_PRODUCT
    // New game, descend (fixture places a 1-HP stunned Balrog east), attack
    // east until it dies, dismiss the winner message, try SHIFT+S save.
    .byte $4e, $41, $0d, $41, $41, $0d, $41, $20, $4c, $3e
    .byte $4c, $4c, $4c, $4c, $4c, $4c, $4c, $4c
    .byte $20, $d3, $20, 0
#elif PLUS4_TEST_SCRIPTED_HOT_RES_PRODUCT
    // Keys 0..9: New game -> Town -> East -> '>' descend to DL1 (prewarm runs).
    // Keys 10..12: Warm-up M A A cast loads 4.SPELL once before zero-disk watch.
    // Keys 13..: L/H moves, SHIFT+L corridor run, O/C/O plain door, step through,
    // O locked door (door_pick_roll), step through, L onto arrow trap, L onto
    // non-gold item, G pickup, M SPACE cancel, and M A A repeat spell cast.
    .byte $4e, $41, $0d, $41, $41, $0d, $41, $20, $4c, $3e
    .byte $4d, $41, $41
    .byte $4c, $48, $cc
    .byte $4f, $4c, $43, $4c, $4f, $4c, $4c, $4c
    .byte $4f, $4c, $20, $4c, $4c
    .byte $4c
    .byte $4c, $47
    .byte $4d, $20, $4d, $41, $41, 0
#else
    .byte $44, $32, $39, $0d, $33, $20, $59, 0 // D, 2, 9, RETURN, 3, SPACE, Y
#endif
#else
    php
    sei
input_get_key_poll:
!poll:
    inc zp_entropy
    jsr input_sound_update
    sta PLUS4_ROM_ENABLE
    jsr KERNAL_SCNKEY
    jsr KERNAL_GETIN
    sei
    pha
    sta PLUS4_RAM_ENABLE
    jsr plus4_display_resync
    pla
    beq !poll-
    sta igk_key
    lda #0
    sta zp_kbdbuf_count
    jsr input_wait_release
    plp
    lda igk_key
igk_rts:
    rts

igk_key: .byte 0
#endif

input_wait_release:
    php
    sei
!drain:
    inc zp_entropy
    lda #0
    sta zp_kbdbuf_count
    sta PLUS4_ROM_ENABLE
    jsr KERNAL_GETIN
    sei
    sta PLUS4_RAM_ENABLE
    bne !drain-
!wait_up:
    jsr input_sound_update
    jsr plus4_any_key_held  // C= and CTRL count here (hal_input.s)
    bne !wait_up-
    jsr plus4_input_settle
    jsr plus4_any_key_held
    bne !wait_up-
    jsr plus4_display_resync
    plp
    rts

input_sound_update:
#if PLUS4_PRODUCT_SOUND_UPDATE_FROM_INPUT
    jmp hal_sound_update
#else
    rts
#endif

// plus4_any_key_held — as below, but C= and CTRL count (release waits).
// Not SHIFT: SHIFT LOCK latches its contact, and the waits have no bound.
plus4_any_key_held:
    lda #$80                // SHIFT's bit in plus4_modifier_mask
    bne !mask+
plus4_any_nonmodifier_key_held:
    lda #$ff
!mask:
    sta pakh_mask
    ldx #0
!scan:
    lda plus4_key_select,x
    sta PLUS4_KEY_SELECT
    lda #$ff
    sta TED_KEY_LATCH
    lda plus4_modifier_mask,x
    and pakh_mask           // $ff: skip modifiers, $80: skip SHIFT only
    ora TED_KEY_LATCH
    cmp #$ff
    bne !held+
    inx
    cpx #8
    bcc !scan-
    lda #$ff
    sta PLUS4_KEY_SELECT
    sta TED_KEY_LATCH
    lda #0
    rts
!held:
    lda #$ff
    sta PLUS4_KEY_SELECT
    sta TED_KEY_LATCH
    lda #1
    rts

plus4_input_settle:
    ldx #$08
!outer:
    ldy #0
!inner:
    dey
    bne !inner-
    dex
    bne !outer-
    rts

plus4_key_select:
    .byte $fe,$fd,$fb,$f7,$ef,$df,$bf,$7f

plus4_modifier_mask:                // KERNAL key table ($E026): row 1 bit 7
    .byte $00,$80,$00,$00,$00,$00,$00,$24  // SHIFT, row 7 bit 2 CTRL, bit 5 C=
pakh_mask: .byte 0

// input_get_command — Wait for a keypress, return command ID
// Output: A = command ID (CMD_* constant)
//         zp_input_cmd = same
//         zp_input_count = repeat count (currently always 1; numeric prefixes are deferred)
// Preserves: nothing
input_get_command:
    lda #1
    sta zp_input_count
!get_key:
    jsr input_get_key
    jsr petscii_to_command
    cmp #CMD_RUN
    beq !run_prefix+
    cmp #CMD_NONE
    beq !get_key-
    sta zp_input_cmd
    rts

!run_prefix:
    jsr input_wait_release
    jsr input_get_key
    jsr petscii_to_command
    cmp #CMD_MOVE_N
    bcc !get_key-
    cmp #CMD_MOVE_SE + 1
    bcs !get_key-
    clc
    adc #(CMD_RUN_N - CMD_MOVE_N)
    sta zp_input_cmd
    rts

// petscii_to_command — Convert PETSCII key code to command ID
// Input:  A = PETSCII code
// Output: A = command ID
// Preserves: X, Y
petscii_to_command:
    ldx #0
!loop:
    cmp key_map_petscii,x
    beq !found+
    inx
    cpx #key_map_count
    bcc !loop-
    lda #CMD_NONE
    rts
!found:
    lda key_map_cmd,x
    rts

key_map_petscii:
    :EmitBasePetsciiKeyMap()

key_map_cmd:
    :EmitBaseCommandKeyMap()

key_map_end:
.label key_map_count = key_map_cmd - key_map_petscii
.assert "Key map tables same size", key_map_count, key_map_end - key_map_cmd
