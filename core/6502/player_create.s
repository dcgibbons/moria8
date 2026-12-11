#importonce
// player_create.s — Character creation flow
//
// 1. Race selection
// 2. Class selection (filtered by race)
// 3. Stat rolling (umoria: d3+d4+d5 per stat, constrained total, increment/decrement modifiers)
// 4. Name entry (max 16 chars, uppercase only)
// 5. Gender selection
// 6. Background generation (social class + flavor text)
// 7. Initialize starting HP, mana, gold, food, position

#import "platform_services_api.s"

// Starting values
.const START_FOOD_LO  = <2000  // 2000 turns of food (lo = $D0)
.const START_FOOD_HI  = >2000  // (hi = $07)
.const START_LIGHT    = 1    // Starting light radius (torch)

// ============================================================
// Subroutines
// ============================================================

// player_create — Full character creation flow
// Output: player_data struct fully initialized
// Preserves: nothing
//
// Incident-scoped cutpoints are kept here for chargen bisection because they
// were high-signal during the overlay/payload failure investigation. The normal
// build uses hal_platform_chargen_cutpoint=-1, so none of these early returns fire.

player_create:
    // C128: save_slot_index lives in the persist payload, which is not resident
    // during chargen (play is). Writing it here stomps live play-payload code.
#if !C64_UNIT_TEST && !HAL_PLATFORM_GAME_LOOP_MODAL_PERSIST
    lda #$ff
    sta save_slot_index
#endif
    .if (hal_platform_chargen_cutpoint == -2) { rts }
    jsr player_init
    .if (hal_platform_chargen_cutpoint == 0) { rts }

    jsr create_select_race
    .if (hal_platform_chargen_cutpoint == 1) { rts }
    jsr create_roll_stats
    .if (hal_platform_chargen_cutpoint == 2) { rts }
    jsr create_select_class
    .if (hal_platform_chargen_cutpoint == 3) { rts }
    jsr create_enter_name
    .if (hal_platform_chargen_cutpoint == 4) { rts }
    jsr create_select_gender
    .if (hal_platform_chargen_cutpoint == 5) { rts }
    inc generation_busy_active_api
    jsr generation_busy_tick_api
#if HAL_PLATFORM_CHARGEN_RUNTIME_RESYNC
    jsr hal_platform_runtime_resync
#endif
    .if (hal_platform_chargen_cutpoint == 6) { rts }
    jsr create_gen_background
#if HAL_PLATFORM_CHARGEN_RUNTIME_RESYNC
    jsr hal_platform_runtime_resync
#endif
    .if (hal_platform_chargen_cutpoint == 7) { rts }
    jsr generation_busy_tick_api
    jsr create_init_character
#if HAL_PLATFORM_CHARGEN_RUNTIME_RESYNC
    jsr hal_platform_runtime_resync
#endif
    .if (hal_platform_chargen_cutpoint == 8) { jmp player_create_epilogue }

player_create_epilogue:
    jmp generation_busy_end_api

// ============================================================
// Race selection
// ============================================================
create_select_race:
    // Use the platform-safe full-screen clear helper:
    // C64 keeps row-by-row, C128 takes the bulk-clear fast path.
    lda #COL_BLACK
    sta zp_text_color
    jsr ui_clear_full_screen_safe

    lda #COL_WHITE
    sta zp_text_color
    lda #0
    sta zp_cursor_row
    lda #11
    sta zp_cursor_col
    lda #<create_race_title
    ldy #>create_race_title
    jsr screen_put_string_ay

    lda #0
    sta create_race_cur
.if (SCREEN_COLS >= 80) {
    lda #COL_LGREY
    sta zp_text_color
    lda #1
    sta zp_cursor_row
    lda #22
    sta zp_cursor_col
    lda #<create_race_hdr_or_hint
    ldy #>create_race_hdr_or_hint
    jsr screen_put_string_ay
}

    // List races with letter keys a-h
    ldx #0                  // Race index
!race_loop:
    txa
    pha

    // Row = index + 2
    clc
    adc #2
    sta zp_cursor_row
    lda #3
    sta zp_cursor_col

    // Print letter (A-H) — screen code $01-$08
    lda #COL_LGREY
    sta zp_text_color
    pla
    pha
    clc
    adc #$01                // A=01, B=02, etc.
    jsr hal_screen_put_char

    // ") "
    lda #$29                // ')'
    jsr hal_screen_put_char
    lda #$20                // space
    jsr hal_screen_put_char

    // Race name
    lda #COL_WHITE
    sta zp_text_color
    pla
    pha
    tax
    lda race_name_ptrs_lo,x
    sta zp_ptr0
    lda race_name_ptrs_hi,x
    sta zp_ptr0_hi
    jsr hal_screen_put_string

.if (SCREEN_COLS >= 80) {
    pla
    pha
    sta create_race_cur
    lda #22
    sta zp_cursor_col
    jsr create_draw_race_cols
}

    pla
    tax
    inx
    cpx #RACE_COUNT
    bcc !race_loop-

    // Prompt: "CHOOSE (A-H)"
    lda #COL_LGREY
    sta zp_text_color
    lda #12
    sta zp_cursor_row
    lda #3
    sta zp_cursor_col
    lda #<create_choose_str
    ldy #>create_choose_str
    jsr screen_put_string_ay
    // Append final letter and closing paren
    lda #RACE_COUNT         // 8 options → last letter = 'H'
    jsr put_choose_suffix

.if (SCREEN_COLS < 80) {
    lda #12
    sta zp_cursor_row
    lda #17
    sta zp_cursor_col
    lda #<create_race_hdr_or_hint
    ldy #>create_race_hdr_or_hint
    jsr screen_put_string_ay
    jsr create_draw_race_cols
}

    // Wait for valid key (A-H = PETSCII $41-$48, or preview cycling on 40-col)
create_race_key:
    jsr hal_input_get_key
.if (SCREEN_COLS < 80) {
    cmp #$0d                // RETURN — accept highlighted race
    bne !not_race_ret+
    lda create_race_cur
    jmp create_race_selected
!not_race_ret:
    cmp #$11                // CRSR-DN
    beq !race_next+
    cmp #$4a                // 'J'
    bne !not_race_next+
!race_next:
    inc create_race_cur
    lda create_race_cur
    cmp #RACE_COUNT
    bcc !race_upd+
    lda #0
    sta create_race_cur
!race_upd:
    jsr create_draw_race_cols
    jmp create_race_key
!not_race_next:
    cmp #$91                // CRSR-UP
    beq !race_prev+
    cmp #$4b                // 'K'
    bne !not_race_prev+
!race_prev:
    dec create_race_cur
    bpl !race_upd-
    lda #RACE_COUNT - 1
    sta create_race_cur
    bpl !race_upd-
!not_race_prev:
}
    sec
    sbc #$41                // Convert PETSCII 'A' to index 0
    bmi create_race_key     // < 'A'
    cmp #RACE_COUNT
    bcs create_race_key     // >= RACE_COUNT
create_race_selected:
    sta player_data + PL_RACE
    rts

// ============================================================
// Class selection (filtered by race)
// ============================================================
create_select_class:
    jsr hal_screen_clear

    lda #COL_WHITE
    sta zp_text_color
    lda #0
    sta zp_cursor_row
    lda #10
    sta zp_cursor_col
    lda #<create_class_title
    ldy #>create_class_title
    jsr screen_put_string_ay

    // Get race class restriction bitmask
    ldx player_data + PL_RACE
    lda race_class_flags,x
    sta zp_temp2            // Allowed class bitmask

    // List allowed classes
    // Use ZP variables instead of X/Y — screen routines clobber both
    lda #0
    sta zp_temp3            // Class index (0..CLASS_COUNT-1)
    sta zp_temp4            // Display row counter / valid class count

!class_loop:
    // Check if this class is allowed
    ldx zp_temp3
    lda #1
!shift:
    cpx #0
    beq !check+
    asl
    dex
    jmp !shift-
!check:
    and zp_temp2            // Test bit
    beq !class_next+        // Not allowed, skip

    // Display this class
    lda zp_temp4
    clc
    adc #2                  // Row = display_row + 2
    sta zp_cursor_row
    lda #3
    sta zp_cursor_col

    // Store mapping: display position → class index
    ldx zp_temp4
    lda zp_temp3
    sta create_class_map,x

    // Letter
    lda #COL_LGREY
    sta zp_text_color
    lda zp_temp4
    clc
    adc #$01                // A, B, C...
    jsr hal_screen_put_char
    lda #$29                // ')'
    jsr hal_screen_put_char
    lda #$20
    jsr hal_screen_put_char

    // Class name
    lda #COL_WHITE
    sta zp_text_color
    ldx zp_temp3
    lda class_name_ptrs_lo,x
    sta zp_ptr0
    lda class_name_ptrs_hi,x
    sta zp_ptr0_hi
    jsr hal_screen_put_string

    inc zp_temp4            // Next display row

!class_next:
    inc zp_temp3
    lda zp_temp3
    cmp #CLASS_COUNT
    bcc !class_loop-

    // zp_temp4 = number of valid classes displayed
    // Prompt: "CHOOSE (A-X)" where X = last valid letter
    lda #COL_LGREY
    sta zp_text_color
    lda zp_temp4
    clc
    adc #3
    sta zp_cursor_row
    lda #3
    sta zp_cursor_col
    lda #<create_choose_str
    ldy #>create_choose_str
    jsr screen_put_string_ay
    lda zp_temp4            // Number of valid classes
    jsr put_choose_suffix

    // Wait for valid key
!class_key:
    jsr hal_input_get_key
    sec
    sbc #$41                // Convert to index
    bmi !class_key-
    cmp zp_temp4            // Compare to count of displayed classes
    bcs !class_key-

    // Look up actual class index from display map
    tax
    lda create_class_map,x
    sta player_data + PL_CLASS
    rts

// Mapping table: display position → class index
create_class_map:
    .fill CLASS_COUNT, 0

// ============================================================
// Stat rolling
// ============================================================
create_roll_stats:
!reroll:
    jsr hal_screen_clear

    lda #COL_WHITE
    sta zp_text_color
    lda #0
    sta zp_cursor_row
    lda #12
    sta zp_cursor_col
    lda #<create_stats_title
    ldy #>create_stats_title
    jsr screen_put_string_ay

    // Roll stats using umoria algorithm:
    // Per stat: d3 + d4 + d5 + 5 (range 8-17)
    // Constraint: sum of all 6 stats must be 73-84
    // zp_temp0 = running stat total (safe across math_dice)
!reroll_all:
    lda #0
    sta zp_temp0            // Stat total accumulator
    ldx #0                  // Stat index
!roll_loop:
    txa
    pha                     // Save stat index on stack

    // Roll d3
    lda #1
    ldx #3
    ldy #0
    jsr math_dice
    lda zp_math_a
    pha                     // Push d3 result

    // Roll d4
    lda #1
    ldx #4
    ldy #0
    jsr math_dice
    lda zp_math_a
    pha                     // Push d4 result

    // Roll d5
    lda #1
    ldx #5
    ldy #0
    jsr math_dice

    // Sum: d3 + d4 + d5 + 5
    pla                     // d4
    clc
    adc zp_math_a           // d4 + d5
    sta zp_math_a
    pla                     // d3
    clc
    adc zp_math_a           // d3 + d4 + d5
    clc
    adc #5                  // + 5 = stat value (range 8-17)
    sta zp_temp1            // Save stat value (safe across math_dice)

    // Store base stat
    pla                     // stat index
    tax
    pha                     // re-save stat index
    lda zp_temp1            // Retrieve stat value
    sta player_data + PL_STR_BASE,x

    // Accumulate total
    clc
    adc zp_temp0
    sta zp_temp0

    pla
    tax
    inx
    cpx #STAT_COUNT
    bcc !roll_loop-

    // Check constraint: stat total must be 73-84
    lda zp_temp0
    cmp #73
    bcc !reroll_all-        // Total < 73, re-roll
    cmp #85
    bcs !reroll_all-        // Total > 84, re-roll

    // Display each stat
    ldx #0
!display_loop:
    txa
    pha

    // Row = stat_index + 2, col 3
    txa
    clc
    adc #2
    sta zp_cursor_row
    lda #3
    sta zp_cursor_col

    // Stat name
    pla
    tax
    pha
    lda #COL_LGREY
    sta zp_text_color
    lda stat_name_ptrs_lo,x
    sta zp_ptr0
    lda stat_name_ptrs_hi,x
    sta zp_ptr0_hi
    jsr hal_screen_put_string

    // ":"
    lda #$3a
    jsr hal_screen_put_char

    // Base value (right-justified, always 8-17)
    lda #COL_WHITE
    sta zp_text_color
    pla
    tax
    pha
    lda player_data + PL_STR_BASE,x
    jsr put_stat_val

    // Show race-modified value in parens
    pla
    tax
    pha
    jsr create_calc_modified_stat  // A = modified stat (single-byte encoding)
    pha                     // Save modified stat

    lda #$20                // space
    jsr hal_screen_put_char
    lda #$28                // '('
    jsr hal_screen_put_char

    lda #COL_CYAN
    sta zp_text_color
    pla                     // Modified stat value
    jsr put_stat_val

    lda #COL_LGREY
    sta zp_text_color
    lda #$29                // ')'
    jsr hal_screen_put_char

    pla
    tax
    inx
    cpx #STAT_COUNT
    bcc !display_loop-

    // Prompt: R to reroll, ENTER to accept
    lda #COL_LGREY
    sta zp_text_color
    lda #10
    sta zp_cursor_row
    lda #3
    sta zp_cursor_col
    lda #<create_reroll_str
    ldy #>create_reroll_str
    jsr screen_put_string_ay

!stat_key:
    jsr hal_input_get_key
    cmp #$52                // 'R' — reroll
    bne !not_reroll+
    jmp !reroll-            // Too far for beq, use JMP
!not_reroll:
    cmp #$0d                // RETURN — accept
    bne !stat_key-
    rts

// create_calc_modified_stat — Calculate stat with race modifiers only
// Called during stat rolling (before class selection).
// Uses umoria incrementStat/decrementStat for each +1/-1 of the modifier.
// Input: X = stat index (0–5)
// Output: A = modified stat (single-byte encoding, 3–118)
// Preserves: X
create_calc_modified_stat:
    stx zp_temp1            // Save stat index (safe across math_dice)

    // Start with base stat
    lda player_data + PL_STR_BASE,x
    sta stat_work

    // Race adj offset = race * 6 + stat_index
    lda player_data + PL_RACE
    asl
    sta zp_temp2
    asl
    clc
    adc zp_temp2            // race * 6
    clc
    adc zp_temp1            // + stat_index
    tax
    lda race_stat_adj,x     // Signed modifier
    jsr apply_modifier

    lda stat_work
    ldx zp_temp1            // Restore X
    rts

// ============================================================
// Name entry
// ============================================================
create_enter_name:
    jsr hal_screen_clear

    lda #COL_WHITE
    sta zp_text_color
    lda #0
    sta zp_cursor_row
    lda #10
    sta zp_cursor_col
    lda #<create_name_title
    ldy #>create_name_title
    jsr screen_put_string_ay

    lda #COL_LGREY
    sta zp_text_color
    lda #2
    sta zp_cursor_row
    lda #3
    sta zp_cursor_col
    lda #<create_name_prompt
    ldy #>create_name_prompt
    jsr screen_put_string_ay

    // Input cursor on row 4
    lda #4
    sta zp_cursor_row
    lda #3
    sta zp_cursor_col

    lda #COL_WHITE
    sta zp_text_color

    lda #0
    sta cen_count           // Character count (X clobbered by GETIN)
!name_loop:
    jsr hal_input_get_key
    ldx cen_count           // Restore count after GETIN

    // RETURN = accept (if at least 1 char)
    cmp #$0d
    bne !not_return+
    cpx #0
    beq !name_loop-         // Empty name, keep waiting
    jmp !name_done+
!not_return:

    // DEL/backspace = $14 (PETSCII DELETE)
    cmp #$14
    bne !not_del+
    cpx #0
    beq !name_loop-         // Nothing to delete
    dex
    stx cen_count
    // Erase char on screen
    dec zp_cursor_col
    lda #$20                // Space
    jsr hal_screen_put_char
    dec zp_cursor_col        // Move back again
    jmp !name_loop-
!not_del:

    // Check if it's a letter
    // Unshifted (PETSCII $41-$5A) → lowercase screen codes ($01-$1A)
    cmp #$41
    bcc !check_shifted+
    cmp #$5b
    bcs !check_shifted+
    sec
    sbc #$40                // $41→$01 (lowercase a)
    jmp !store_char+
!check_shifted:
    // Shifted (PETSCII $C1-$DA) → uppercase screen codes ($41-$5A)
    cmp #$c1
    bcc !check_other+
    cmp #$db
    bcs !check_other+
    and #$3f                // $C1→$01
    ora #$40                // $01→$41 (uppercase A)
    jmp !store_char+

!check_other:
    // Allow space ($20) and hyphen ($2D) and digits ($30-$39)
    cmp #$20                // Space
    beq !store_sc+
    cmp #$2d                // Hyphen '-'
    beq !store_sc+
    cmp #$30
    bcc !name_loop-
    cmp #$3a
    bcs !name_loop-
    // Digit — screen code same as PETSCII for $30-$39
!store_sc:
    // Screen code = same for these characters
    jmp !store_char+

!store_char:
    // Check max length
    cpx #16
    bcs !name_loop-         // Name full

    // Store screen code in player name
    sta player_data + PL_NAME,x
    // Display it
    jsr hal_screen_put_char
    inx
    stx cen_count
    jmp !name_loop-

!name_done:
    // Null-terminate
    lda #0
    sta player_data + PL_NAME,x
    rts

cen_count: .byte 0          // Name char count (survives GETIN clobber)

// ============================================================
// Initialize character
// ============================================================
create_init_character:
    // Level 1
    lda #1
    sta player_data + PL_LEVEL

    // Dungeon level 0 (town)
    lda #0
    sta player_data + PL_DLEVEL

    // Roll race/class modifiers into the base stats once (randomized
    // exceptional stepping lives only here), making the result permanent.
    jsr player_bake_creation_stats

    // Calculate max HP
    jsr player_calc_hp
    // Set current HP = max HP
    lda player_data + PL_MHP_LO
    sta player_data + PL_HP_LO
    lda player_data + PL_MHP_HI
    sta player_data + PL_HP_HI

    // Roll VMS age and assign race height/weight (used by player_weight_limit)
    ldx player_data + PL_RACE
    lda race_age_var,x
    jsr rng_range               // A = 0..(age_var - 1)
    clc
    adc #1
    ldx player_data + PL_RACE
    adc race_age_base,x
    sta player_data + PL_AGE
    lda race_height_table,x
    sta player_data + PL_HEIGHT
    lda race_weight_table,x
    sta player_data + PL_WEIGHT

    // Calculate mana (for spell-casting classes)
    lda player_data + PL_CLASS
    tax
    lda #CLASS_PROP_SIZE
    jsr mul_x_by_a
    tax
    lda class_properties + 1,x  // Spell type
    sta player_data + PL_SPELL_TYPE
    beq !no_mana+           // No spells = no mana

    ldx player_data + PL_CLASS
    :AuxReadX(class_spell_min_level)
    cmp player_data + PL_LEVEL
    beq !can_cast_start+
    bcc !can_cast_start+
    jmp !no_mana+

    // Starting mana: Umoria newMana + 1 at level 1 (magic_recalc_mana's
    // formula), from INT for mage-type classes, WIS for priest-type ones.
!can_cast_start:
    lda player_data + PL_SPELL_TYPE
    cmp #SPELL_MAGE
    bne !priest_mana+
    lda player_data + PL_INT_CUR
    jmp !calc_mana+
!priest_mana:
    lda player_data + PL_WIS_CUR
!calc_mana:
    ldx #0
!mana_adj:
    cmp create_level1_mana_min,x
    bcc !mana_band+
    inx
    cpx #create_level1_mana_end - create_level1_mana_min
    bne !mana_adj-
!mana_band:
    txa                     // band 0: no mana; band n: n + 1
    beq !mana_ok+
    inx
    txa
!mana_ok:
    sta player_data + PL_MAX_MANA
    sta player_data + PL_MANA
    jmp !mana_done+
!no_mana:
    lda #0
    sta player_data + PL_MAX_MANA
    sta player_data + PL_MANA
!mana_done:

    // Starting gold — umoria formula based on social class, stats, gender
#if C128_REAL_BOOT_DIAG
    jsr c128_stack_guard_begin
    .byte $75
#endif
    jsr create_calc_gold
#if C128_REAL_BOOT_DIAG
    jsr c128_stack_guard_check
    .byte $76
#endif

    // Experience factor = race_xp% + class_xp% (range 100-165)
    ldx player_data + PL_RACE
    lda #RACE_PROP_SIZE
    jsr mul_x_by_a
    tax
    lda race_properties + 2,x      // Race XP%
    sta player_data + PL_EXPFACT
    ldx player_data + PL_CLASS
    lda #CLASS_PROP_SIZE
    jsr mul_x_by_a
    tax
    lda class_properties + 2,x     // Class XP%
    clc
    adc player_data + PL_EXPFACT
    sta player_data + PL_EXPFACT

    // Starting XP = 0
    lda #0
    sta player_data + PL_XP_0
    sta player_data + PL_XP_1
    sta player_data + PL_XP_2

    // Food
    lda #START_FOOD_LO
    sta player_data + PL_FOOD_LO
    lda #START_FOOD_HI
    sta player_data + PL_FOOD_HI
    lda #HUNGER_FULL
    sta player_data + PL_HUNGER

    // Light
    lda #START_LIGHT
    sta player_data + PL_LIGHT_RAD

    // Starting position is set by town_generate (called after player_create)

    // Flags: gender already set by create_select_gender

    // Sync to ZP
#if C128_REAL_BOOT_DIAG
    jsr c128_stack_guard_begin
    .byte $77
#endif
    jsr player_sync_to_zp
#if C128_REAL_BOOT_DIAG
    jsr c128_stack_guard_check
    .byte $78
#endif

    // player_init already zeroes the widened spell-state and sets spell order to 99.
    ldx player_data + PL_CLASS
    lda #$07                    // Priest/paladin start with prayers 0-2
    ldy #2
    cpx #CLASS_MAGE
    bne !not_start_mage+
    lda #$0f                    // Mage starts with spells 0-3
    ldy #3
    bne !store_start_spells+
!not_start_mage:
    cpx #CLASS_PRIEST
    beq !store_start_spells+
    cpx #CLASS_PALADIN
    bne !no_start_spells+
!store_start_spells:
    sta player_data + PL_SPELLS_LEARNT_0
!spell_order_loop:
    tya
    sta player_data + PL_SPELL_ORDER,y
    dey
    bpl !spell_order_loop-
!no_start_spells:

    // Start with no HP regeneration fraction (main loop clears regen_frac_lo)
    lda #0
    sta zp_regen_frac

    // Pseudo-ID rate based on class
    ldx player_data + PL_CLASS
    lda pid_class_rate,x
    sta player_data + PL_RESERVED

    rts

// Pseudo-ID class rates (turns between pseudo-ID attempts)
// Warrior=50, Mage=150, Priest=100, Rogue=75, Ranger=75, Paladin=100
pid_class_rate:
    .byte 50, 150, 100, 75, 75, 100

// Level-1 mana by INT/WIS (Umoria newMana + 1 at level 1 over
// playerStatAdjustmentWisdomIntelligence's stat_adj 0..7: 0, 2, 2, 2, 3, 3,
// 4, 5): the lowest stat of each band past the first (3..18, then 19..118 for
// 18/01..18/100); band n gives n + 1, band 0 none.
create_level1_mana_min:
    .byte 8, 68, 108, 118
create_level1_mana_end:

// put_stat_val — extracted to stat_display.s (main RAM, always accessible)

// put_choose_suffix — Append final letter and ")" to "CHOOSE (A-" prompt
// Input: A = count of options (e.g., 8 → prints "H)")
// Cursor must be positioned after the "A-" part of the string.
// Preserves: nothing
put_choose_suffix:
    // Convert count to last letter screen code: count-1 + $01 (A=$01)
    sec
    sbc #1
    clc
    adc #$01                // A=$01, B=$02, ..., H=$08
    jsr hal_screen_put_char
    lda #$29                // ')'
    jmp hal_screen_put_char              // tail call

// ============================================================
// Race stat / property helpers (80-col table & 40-col preview)
// ============================================================
create_race_cur:      .byte 0
create_race_stat_idx: .byte 0
create_race_stat_base:.byte 0
create_race_prop_off: .byte 0

race_age_base:     .byte  14,  24,  75,  21,  50,  35,  11,  20
race_age_var:      .byte   6,  16,  75,  12,  40,  15,   4,  10
race_height_table: .byte  72,  66,  60,  36,  42,  48,  66,  96
race_weight_table: .byte 180, 130, 100,  60,  90, 150, 150, 250

create_race_compute_bases:
    lda create_race_cur
    asl                     // 2r
    sta create_race_stat_base
    sta create_race_prop_off
    asl                     // 4r
    clc
    adc create_race_stat_base
    sta create_race_stat_base // 6r
    lda create_race_prop_off
    asl
    asl                     // 8r
    clc
    adc create_race_prop_off
    sta create_race_prop_off // 10r
    rts

// create_race_put_signed2 — Print signed single-digit delta as 2 chars ("+1", "-2", " 0")
create_race_put_signed2:
    cmp #0
    bne !nonzero+
    lda #$20                // ' '
    jsr hal_screen_put_char
    lda #$30                // '0'
    jmp hal_screen_put_char
!nonzero:
    bpl !pos+
    eor #$ff
    clc
    adc #1
    pha
    lda #$2d                // '-'
    bne !emit_sign+
!pos:
    pha
    lda #$2b                // '+'
!emit_sign:
    jsr hal_screen_put_char
    pla
    ora #$30
    jmp hal_screen_put_char

create_draw_race_infra:
    ldx create_race_prop_off
    lda race_properties + 1,x
    beq !no_infra+
    ora #$30                // 2..5 -> '2'..'5'
    jsr hal_screen_put_char
    lda #<create_race_infra_unit
    ldy #>create_race_infra_unit
    jmp screen_put_string_ay
!no_infra:
    lda #<create_race_none_str
    ldy #>create_race_none_str
    jmp screen_put_string_ay

create_race_hdr_or_hint:
.if (SCREEN_COLS >= 80) {
    .text "ST IN WI DX CO CH  HD XP%  Infra" ; .byte $00
} else {
    .text "(CRSR/jk, RET)" ; .byte $00
}

create_draw_race_cols:
.if (SCREEN_COLS >= 80) {
    jsr create_race_compute_bases
    lda #COL_LGREY
    sta zp_text_color
    lda #0
    sta create_race_stat_idx
!stat_lp:
    lda create_race_stat_base
    clc
    adc create_race_stat_idx
    tax
    lda race_stat_adj,x
    jsr create_race_put_signed2
    lda #$20
    jsr hal_screen_put_char
    inc create_race_stat_idx
    lda create_race_stat_idx
    cmp #STAT_COUNT
    bcc !stat_lp-
    lda #$20
    jsr hal_screen_put_char
    ldx create_race_prop_off
    lda race_properties + 0,x   // HD
    jsr screen_put_decimal_rj2
    lda #$20
    jsr hal_screen_put_char
    ldx create_race_prop_off
    lda race_properties + 2,x   // XP%
    jsr screen_put_decimal
    lda #$25                    // '%'
    jsr hal_screen_put_char
    lda #$20
    jsr hal_screen_put_char
    lda #$20
    jsr hal_screen_put_char
    jmp create_draw_race_infra
} else {
    // Update '>' selection marker in col 2 across rows 2..9
    lda #COL_WHITE
    sta zp_text_color
    ldx #0
!cur_lp:
    txa
    clc
    adc #2
    sta zp_cursor_row
    lda #2
    sta zp_cursor_col
    lda #$20
    cpx create_race_cur
    bne !put_cur+
    lda #$3e                // '>'
!put_cur:
    stx create_race_stat_idx
    jsr hal_screen_put_char
    ldx create_race_stat_idx
    inx
    cpx #RACE_COUNT
    bcc !cur_lp-

    // Clear preview rows 14..16
    ldx #14
!clr_p:
    txa
    jsr hal_screen_clear_row
    inx
    cpx #17
    bcc !clr_p-

    jsr create_race_compute_bases

    // Row 14: "> <Race>:"
    lda #14
    jsr !p40_row_col2+
    lda #COL_CYAN
    sta zp_text_color
    lda #$3e
    jsr hal_screen_put_char
    lda #$20
    jsr hal_screen_put_char
    lda #COL_WHITE
    sta zp_text_color
    ldx create_race_cur
    lda race_name_ptrs_lo,x
    sta zp_ptr0
    lda race_name_ptrs_hi,x
    sta zp_ptr0_hi
    jsr hal_screen_put_string
    lda #$3a                // ':'
    jsr hal_screen_put_char

    // Row 15: "ST:XX IN:XX WI:XX DX:XX CO:XX CH:XX"
    lda #15
    jsr !p40_row_col2+
    lda #0
    sta create_race_stat_idx
!p40_stat:
    lda #COL_LGREY
    sta zp_text_color
    lda create_race_stat_idx
    asl
    tax
    lda create_race_stat_abbr,x
    jsr hal_screen_put_char
    lda create_race_stat_idx
    asl
    tax
    lda create_race_stat_abbr + 1,x
    jsr hal_screen_put_char
    lda #$3a                // ':'
    jsr hal_screen_put_char
    lda #COL_WHITE
    sta zp_text_color
    lda create_race_stat_base
    clc
    adc create_race_stat_idx
    tax
    lda race_stat_adj,x
    jsr create_race_put_signed2
    inc create_race_stat_idx
    lda create_race_stat_idx
    cmp #STAT_COUNT
    bcs !p40_stats_done+
    lda #$20
    jsr hal_screen_put_char
    jmp !p40_stat-
!p40_stats_done:

    // Row 16: "HD:NN  XP:NNN%  Inf:None/NNft"
    lda #16
    jsr !p40_row_col2+
    lda #COL_LGREY
    sta zp_text_color
    lda #<create_race_lbl_hd
    ldy #>create_race_lbl_hd
    jsr screen_put_string_ay
    lda #COL_WHITE
    sta zp_text_color
    ldx create_race_prop_off
    lda race_properties + 0,x
    jsr screen_put_decimal_rj2
    lda #COL_LGREY
    sta zp_text_color
    lda #<create_race_lbl_xp
    ldy #>create_race_lbl_xp
    jsr screen_put_string_ay
    lda #COL_WHITE
    sta zp_text_color
    ldx create_race_prop_off
    lda race_properties + 2,x
    jsr screen_put_decimal
    lda #$25
    jsr hal_screen_put_char
    lda #COL_LGREY
    sta zp_text_color
    lda #<create_race_lbl_inf
    ldy #>create_race_lbl_inf
    jsr screen_put_string_ay
    lda #COL_WHITE
    sta zp_text_color
    jmp create_draw_race_infra
!p40_row_col2:
    sta zp_cursor_row
    lda #2
    sta zp_cursor_col
    rts

create_race_stat_abbr:
    .text "STINWIDXCOCH"
create_race_lbl_hd:
    .text "HD:" ; .byte $00
create_race_lbl_xp:
    .text "  XP:" ; .byte $00
create_race_lbl_inf:
    .text "  Inf:" ; .byte $00
}
create_race_infra_unit:
    .text "0ft" ; .byte $00
create_race_none_str:
    .text "None" ; .byte $00

// ============================================================
// String data (screen codes)
// ============================================================
create_race_title:
    .text "Choose your race" ; .byte $00
create_class_title:
    .text "Choose your class" ; .byte $00
create_stats_title:
    .text "Roll Statistics" ; .byte $00
create_name_title:
    .text "Enter your name" ; .byte $00
create_choose_str:
    .text "Choose (a-" ; .byte $00
create_reroll_str:
    .text "r) Reroll  RETURN) Accept" ; .byte $00
create_name_prompt:
    .text "Name (16 chars max):" ; .byte $00
create_gender_title:
    .text "Choose your sex" ; .byte $00
create_gender_m:
    .text "a) Male" ; .byte $00
create_gender_f:
    .text "b) Female" ; .byte $00

// ============================================================
// Gender selection
// ============================================================
create_select_gender:
    // Use the same platform-safe full-screen clear helper as the other
    // creation screens.
    lda #COL_BLACK
    sta zp_text_color
    jsr ui_clear_full_screen_safe

    lda #COL_WHITE
    sta zp_text_color
    lda #0
    sta zp_cursor_row
    lda #10
    sta zp_cursor_col
    lda #<create_gender_title
    ldy #>create_gender_title
    jsr screen_put_string_ay

    // Option A) Male
    lda #COL_LGREY
    sta zp_text_color
    lda #2
    sta zp_cursor_row
    lda #3
    sta zp_cursor_col
    lda #<create_gender_m
    ldy #>create_gender_m
    jsr screen_put_string_ay

    // Option B) Female
    lda #3
    sta zp_cursor_row
    lda #3
    sta zp_cursor_col
    lda #<create_gender_f
    ldy #>create_gender_f
    jsr screen_put_string_ay

!gender_key:
    jsr hal_input_get_key
    cmp #$41                // 'A' — male
    beq !gender_male+
    cmp #$61                // 'a' — male (lowercase PETSCII, e.g. C64 lowercase mode)
    beq !gender_male+
    cmp #$42                // 'B' — female
    beq !gender_female+
    cmp #$62                // 'b' — female (lowercase PETSCII)
    beq !gender_female+
    jmp !gender_key-
!gender_male:
    lda #PLF_MALE
    sta player_data + PL_FLAGS
    jmp hal_input_wait_release              // tail call
!gender_female:
    lda #0
    sta player_data + PL_FLAGS
    jmp hal_input_wait_release              // tail call

// ============================================================
// Background generation — chain walker
// Walks umoria background charts, accumulates text + social class.
// Output: player_background filled, PL_SOCIAL_CLASS set.
// ============================================================

// Scratch variables (overlay-local)
bg_history_id: .byte 0     // Current chart ID
bg_text_len:   .byte 0     // Current length in bg_text_buf
bg_sc_lo:      .byte 0     // Social class accumulator (16-bit signed)
bg_sc_hi:      .byte 0
bg_scan_idx:   .byte 0     // Current scan index
bg_roll_val:   .byte 0     // Current d100 roll result

create_gen_background:
    // Initialize social class = rng_range(4) + 1 → [1, 4]
    lda #4
    jsr rng_range           // A = [0, 3]
    clc
    adc #1                  // A = [1, 4]
    sta bg_sc_lo
    lda #0
    sta bg_sc_hi
    sta bg_text_len

    // Starting chart = bg_race_start[race]
    ldx player_data + PL_RACE
    lda bg_race_start,x
    sta bg_history_id

!bg_chain_loop:
    // Find first entry where bg_chart[idx] == history_id
    ldx #0
!bg_find_chart:
    lda bg_chart,x
    cmp bg_history_id
    beq !bg_found_chart+
    inx
    cpx #BG_ENTRY_COUNT
    bcc !bg_find_chart-
    jmp !bg_chain_done+     // Should never happen — safety exit

!bg_found_chart:
    stx bg_scan_idx

    // Roll d100: rng_range(100) + 1 → [1, 100]
    lda #100
    jsr rng_range           // A = [0, 99]
    clc
    adc #1                  // A = [1, 100]
    sta bg_roll_val

    // Scan forward until bg_roll[idx] >= roll
    ldx bg_scan_idx
!bg_roll_scan:
    lda bg_roll,x
    cmp bg_roll_val
    bcs !bg_roll_match+     // bg_roll >= roll → match
    inx
    jmp !bg_roll_scan-      // Always terminates — last entry in chart has roll=100

!bg_roll_match:
    // Append compressed string at bg_str[x] to bg_text_buf
    stx bg_scan_idx         // Save matched index
    lda bg_str_lo,x
    sta zp_ptr0
    lda bg_str_hi,x
    sta zp_ptr0_hi
    ldy #0
    sty bg_src_y
!bg_copy_str:
    ldy bg_src_y
    lda (zp_ptr0),y
    beq !bg_copy_done+
    inc bg_src_y
    jsr bg_emit_byte
    jmp !bg_copy_str-

bg_src_y: .byte 0
bg_emit_byte:
    cmp #$80
    bcs !bg_tok+
    ldx bg_text_len
    cpx #199                // Reserve final byte for null terminator
    bcs !bg_emit_ret+
    sta bg_text_buf,x
    inc bg_text_len
!bg_emit_ret:
    rts
!bg_tok:
    sec
    sbc #$80
    tax
    lda bg_dict_r,x
    pha
    lda bg_dict_l,x
    jsr bg_emit_byte
    pla
    jmp bg_emit_byte

!bg_copy_done:

    // Accumulate social class: sc += bonus[idx] - 50
    ldx bg_scan_idx
    lda bg_bonus,x
    sec
    sbc #50                 // A = signed adjustment (-40 to +100)
    bmi !bg_sc_neg+
    // Positive or zero adjustment
    clc
    adc bg_sc_lo
    sta bg_sc_lo
    bcc !bg_sc_ok+
    inc bg_sc_hi
    jmp !bg_sc_ok+
!bg_sc_neg:
    // Negative adjustment: sign-extend, add
    clc
    adc bg_sc_lo
    sta bg_sc_lo
    lda bg_sc_hi
    adc #$ff                // Sign-extend negative
    sta bg_sc_hi
!bg_sc_ok:

    // Follow chain: next = bg_next[idx]
    ldx bg_scan_idx
    lda bg_next,x
    beq !bg_chain_done+     // next == 0 → end of chain
    sta bg_history_id
    jmp !bg_chain_loop-

!bg_chain_done:
    // Null-terminate text buffer
    ldx bg_text_len
    cpx #200
    bcc !bg_text_term_ok+
    ldx #199
    stx bg_text_len
!bg_text_term_ok:
    lda #0
    sta bg_text_buf,x

    // Clamp social class to [1, 100]
    // Check if negative (hi byte has bit 7 set or hi != 0 with negative)
    lda bg_sc_hi
    bmi !bg_sc_clamp_lo+    // Negative → clamp to 1
    bne !bg_sc_clamp_hi+    // Hi > 0 → clamp to 100
    // Hi == 0, check lo
    lda bg_sc_lo
    cmp #1
    bcc !bg_sc_clamp_lo+    // < 1 → clamp to 1
    cmp #101
    bcc !bg_sc_store+        // 1-100 → valid
!bg_sc_clamp_hi:
    lda #100
    jmp !bg_sc_store+
!bg_sc_clamp_lo:
    lda #1
!bg_sc_store:
    sta player_data + PL_SOCIAL_CLASS

    // Word-wrap text into player_background
    jmp bg_word_wrap              // tail call

// ============================================================
// bg_word_wrap — Wrap bg_text_buf into player_background
// Input: bg_text_buf (null-terminated), bg_text_len
// Output: player_background filled (4 lines x 40 bytes)
// ============================================================
.const BG_LINE_WIDTH = 38   // Max visible chars per line
.const BG_LINE_STRIDE = 40  // Bytes per line in player_background

bg_wrap_src:  .byte 0       // Current source offset in bg_text_buf
bg_wrap_line: .byte 0       // Current output line (0-3)

bg_word_wrap:
    lda #0
    sta bg_wrap_src
    sta bg_wrap_line

!bgw_next_line:
    lda bg_wrap_line
    cmp #4
    bcc !bgw_not_full+
    jmp !bgw_done+          // All 4 lines filled
!bgw_not_full:

    // Skip leading spaces
!bgw_skip_space:
    ldx bg_wrap_src
    lda bg_text_buf,x
    bne !bgw_not_end+
    jmp !bgw_done+          // End of text
!bgw_not_end:
    cmp #$20                // Space
    bne !bgw_no_skip+
    inc bg_wrap_src
    jmp !bgw_skip_space-
!bgw_no_skip:

    // Calculate remaining text length
    ldx bg_wrap_src
    lda #0
    sta zp_temp0            // Remaining count
!bgw_count:
    lda bg_text_buf,x
    beq !bgw_counted+
    inc zp_temp0
    inx
    jmp !bgw_count-
!bgw_counted:

    // Calculate dest pointer: player_background + line * 40
    lda bg_wrap_line
    asl                     // *2
    asl                     // *4
    asl                     // *8
    sta zp_temp1
    asl                     // *16
    asl                     // *32
    clc
    adc zp_temp1            // *32 + *8 = *40
    clc
    adc #<player_background
    sta zp_ptr1
    lda #>player_background
    adc #0
    sta zp_ptr1 + 1

    // If remaining <= BG_LINE_WIDTH, copy all and done
    lda zp_temp0
    cmp #BG_LINE_WIDTH + 1
    bcs !bgw_need_break+

    // Copy remaining text to this line
    ldx bg_wrap_src
    ldy #0
!bgw_copy_rest:
    lda bg_text_buf,x
    beq !bgw_null_rest+
    sta (zp_ptr1),y
    inx
    iny
    jmp !bgw_copy_rest-
!bgw_null_rest:
    // Null-terminate and trim trailing spaces
    jsr bgw_trim_line
    jmp !bgw_done+          // All text consumed

!bgw_need_break:
    // Find word break: scan backward from position BG_LINE_WIDTH for space
    lda bg_wrap_src
    clc
    adc #BG_LINE_WIDTH
    tax                     // X = src + BG_LINE_WIDTH (position past line end)
!bgw_scan_back:
    cpx bg_wrap_src
    beq !bgw_force_break+   // No space found — force break at BG_LINE_WIDTH
    dex
    lda bg_text_buf,x
    cmp #$20                // Space
    beq !bgw_found_break+
    jmp !bgw_scan_back-

!bgw_force_break:
    // No word break found — break at exactly BG_LINE_WIDTH
    lda bg_wrap_src
    clc
    adc #BG_LINE_WIDTH
    tax
    jmp !bgw_do_copy+

!bgw_found_break:
    // X = position of space (break point)
    inx                     // Break AFTER the space (next line starts after it)

!bgw_do_copy:
    // Copy from bg_wrap_src to X-1 into dest line
    stx zp_temp1            // Save break position
    ldx bg_wrap_src
    ldy #0
!bgw_copy_line:
    cpx zp_temp1
    bcs !bgw_line_done+
    lda bg_text_buf,x
    sta (zp_ptr1),y
    inx
    iny
    jmp !bgw_copy_line-
!bgw_line_done:
    // Null-terminate and trim trailing spaces
    jsr bgw_trim_line
    // Advance source
    lda zp_temp1
    sta bg_wrap_src
    inc bg_wrap_line
    jmp !bgw_next_line-

!bgw_done:
    rts

// bgw_trim_line — Null-terminate line, trim trailing spaces
// Input: zp_ptr1 = line start, Y = length written
// Clobbers: A, Y
bgw_trim_line:
    // Scan backward to trim trailing spaces
!bgw_trim:
    cpy #0
    beq !bgw_null+
    dey
    lda (zp_ptr1),y
    cmp #$20
    beq !bgw_trim-
    iny                     // Keep the non-space char
!bgw_null:
    lda #0
    sta (zp_ptr1),y
    rts

// ============================================================
// Gold formula — umoria starting gold based on social class, stats, gender
// gold = SC*6 + rng(25)+326 - 5*(STR+INT+WIS+DEX+CON-CHR-50) + (female?50:0)
// min 80
// Must be called AFTER player_calc_stats (current stats needed).
// ============================================================

// Scratch variables for gold calculation
gold_lo:       .byte 0
gold_hi:       .byte 0
gold_stat_adj: .byte 0     // Net stat adjustment (signed 8-bit)

// Stat offsets for the 5 "subtract" stats (STR, INT, WIS, DEX, CON)
gold_stat_offsets:
    .byte PL_STR_CUR, PL_INT_CUR, PL_WIS_CUR, PL_DEX_CUR, PL_CON_CUR

create_calc_gold:
    // Step 1: gold = social_class * 6
    lda player_data + PL_SOCIAL_CLASS
    ldx #6
    jsr math_multiply           // zp_math_a = lo, zp_math_b = hi
    lda zp_math_a
    sta gold_lo
    lda zp_math_b
    sta gold_hi

    // Step 2: gold += rng_range(25) + 326
    lda #25
    jsr rng_range               // A = [0, 24]
    clc
    adc gold_lo
    sta gold_lo
    bcc !ccg_no_c1+
    inc gold_hi
!ccg_no_c1:
    // Add 326 ($0146)
    lda gold_lo
    clc
    adc #$46                    // lo byte of 326
    sta gold_lo
    lda gold_hi
    adc #$01                    // hi byte of 326
    sta gold_hi

    // Step 3: Compute net stat adjustment
    // net_adj = sum of (min(stat,18)-10) for STR,INT,WIS,DEX,CON
    //         - (min(CHR,18)-10)
    lda #0
    sta gold_stat_adj

    ldx #0
!ccg_stat_loop:
    stx zp_temp2                // Save loop index (safe across rng calls — rng not called here)
    ldy gold_stat_offsets,x
    lda player_data,y
    cmp #19
    bcc !ccg_no_cap+
    lda #18
!ccg_no_cap:
    sec
    sbc #10                     // Signed: -7 to +8
    clc
    adc gold_stat_adj
    sta gold_stat_adj
    ldx zp_temp2
    inx
    cpx #5
    bcc !ccg_stat_loop-

    // Subtract CHR adjustment (CHR goes the other way)
    lda player_data + PL_CHR_CUR
    cmp #19
    bcc !ccg_chr_ok+
    lda #18
!ccg_chr_ok:
    sec
    sbc #10
    sta zp_temp0
    lda gold_stat_adj
    sec
    sbc zp_temp0
    sta gold_stat_adj           // net_adj = sum_5_stats - CHR

    // Step 4: gold -= 5 * net_adj (16-bit)
    lda gold_stat_adj
    bpl !ccg_adj_pos+

    // Negative net_adj → gold += 5 * |net_adj| (subtracting a negative)
    eor #$ff
    clc
    adc #1                      // A = |net_adj|
    ldx #5
    jsr math_multiply           // zp_math_a = lo, zp_math_b = hi
    lda gold_lo
    clc
    adc zp_math_a
    sta gold_lo
    lda gold_hi
    adc zp_math_b
    sta gold_hi
    jmp !ccg_adj_done+

!ccg_adj_pos:
    beq !ccg_adj_done+          // net_adj == 0, skip
    // Positive net_adj → gold -= 5 * net_adj
    ldx #5
    jsr math_multiply           // zp_math_a = lo, zp_math_b = hi
    lda gold_lo
    sec
    sbc zp_math_a
    sta gold_lo
    lda gold_hi
    sbc zp_math_b
    sta gold_hi

!ccg_adj_done:
    // Step 5: If female, add 50
    lda player_data + PL_FLAGS
    and #PLF_MALE
    bne !ccg_not_female+
    lda gold_lo
    clc
    adc #50
    sta gold_lo
    bcc !ccg_not_female+
    inc gold_hi
!ccg_not_female:

    // Step 6: Clamp minimum 80
    lda gold_hi
    bne !ccg_gold_ok+           // Hi > 0 → at least 256, no clamp needed
    lda gold_lo
    cmp #80
    bcs !ccg_gold_ok+
    lda #80
    sta gold_lo
!ccg_gold_ok:

    // Store in player struct (24-bit, hi byte = 0)
    lda gold_lo
    sta player_data + PL_GOLD_0
    lda gold_hi
    sta player_data + PL_GOLD_1
    lda #0
    sta player_data + PL_GOLD_2
    rts
