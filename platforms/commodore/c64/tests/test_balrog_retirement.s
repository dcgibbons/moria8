// test_balrog_retirement.s — Focused C64 coverage for royal-retirement winner
// display (score_death_screen with GAME_FLAG_WINNER, royal_screen, and
// GAME_FLAG_WIZARD | GAME_FLAG_WINNER banner/highlight invariants).
//
// Results at $0400-$0404: $01 = pass, $00 = fail per test (5 tests)

.pc = $0801 "BASIC Stub"
:BasicUpstart2(bootstrap)

.pc = $0810 "Test Code"

.encoding "screencode_mixed"

bootstrap:
    sei
    lda $01
    and #%11111110              // Bank out BASIC ROM; keep I/O ($D800) visible
    sta $01
    jmp test_start

test_finish:
    ldx #4
!copy:
    lda tc_results,x
    sta $0400,x
    dex
    bpl !copy-
    brk

.pc = * "Test Body"

#import "../../../../core/6502/zeropage.s"
#import "../memory.s"
#import "../screen.s"
#import "../../../../core/6502/color.s"
program_device: .byte 8
#import "../config.s"
#import "../../../../core/6502/rng.s"
#import "../../../../core/6502/math.s"
#import "../../../../core/6502/tables.s"
#define HELP_TITLE_EXTERNAL
#import "../../../../core/6502/ui_help_clear.s"
#undef HELP_TITLE_EXTERNAL

screen_put_string_ay:
    sta zp_ptr0
    sty zp_ptr0_hi
    jmp hal_screen_put_string

// Minimal player_data layout constants (matches core/6502/player.s)
.const PL_NAME      = 0
.const PL_RACE      = 17
.const PL_CLASS     = 18
.const PL_LEVEL     = 19
.const PL_GOLD_0    = 43
.const PL_GOLD_1    = 44
.const PL_GOLD_2    = 45
.const PL_XP_0      = 46
.const PL_XP_1      = 47
.const PL_XP_2      = 48
.const PL_MAX_DLVL  = 56
.const PL_STRUCT_SIZE = 114

player_data: .fill PL_STRUCT_SIZE, 0
creature_name_buf: .fill 32, 0

.const HISCORE_ENTRY_SIZE = 23
.const HISCORE_MAX_ENTRIES = 10
hiscore_table: .fill HISCORE_MAX_ENTRIES * HISCORE_ENTRY_SIZE, 0
hiscore_count: .byte 0

test_dismiss_calls: .byte 0
input_get_modal_dismiss_key:
    inc test_dismiss_calls
    rts

#import "../../../../core/6502/score.s"
#import "../../../../core/6502/royal.s"

tc_results: .fill 5, $ff

// Reset player_data, hiscore_table, and stale death state for a fresh test.
reset_fixture:
    lda #0
    ldx #PL_STRUCT_SIZE - 1
!rp_clr:
    sta player_data,x
    dex
    bpl !rp_clr-

    sta hiscore_count
    ldx #HISCORE_MAX_ENTRIES * HISCORE_ENTRY_SIZE - 1
!rh_clr:
    sta hiscore_table,x
    dex
    bpl !rh_clr-

    lda #$ff
    sta score_new_rank

    ldx #0
!rn_copy:
    lda fixture_name,x
    sta player_data + PL_NAME,x
    beq !rn_done+
    inx
    bne !rn_copy-
!rn_done:

    ldx #0
!rc_copy:
    lda fixture_creature,x
    sta creature_name_buf,x
    beq !rc_done+
    inx
    bne !rc_copy-
!rc_done:

    lda #0                      // RACE_HUMAN
    sta player_data + PL_RACE
    lda #0                      // CLASS_WARRIOR
    sta player_data + PL_CLASS
    lda #45
    sta player_data + PL_LEVEL
    lda #0
    sta zp_player_dlvl
    lda #100
    sta player_data + PL_MAX_DLVL
    // XP = 500000 ($07A120), Gold = 250000 ($03D090)
    lda #$20
    sta player_data + PL_XP_0
    lda #$a1
    sta player_data + PL_XP_1
    lda #$07
    sta player_data + PL_XP_2
    lda #$90
    sta player_data + PL_GOLD_0
    lda #$d0
    sta player_data + PL_GOLD_1
    lda #$03
    sta player_data + PL_GOLD_2

    lda #DEATH_POISON
    sta zp_death_source
    lda #0
    sta test_dismiss_calls
    rts

// assert_screen_at — A = row, X = col, zp_ptr0 = expected C-string.
// Returns C=1 on match, C=0 on mismatch.
assert_screen_at:
    tay
    clc
    txa
    adc screen_row_lo,y
    sta zp_ptr1
    lda screen_row_hi,y
    adc #0
    sta zp_ptr1_hi
    ldy #0
!loop:
    lda (zp_ptr0),y
    beq !ok+
    cmp (zp_ptr1),y
    bne !bad+
    iny
    bne !loop-
!ok:
    sec
    rts
!bad:
    clc
    rts

// color_at — A = row, X = col -> returns A = ($D800 + row*40 + col) & $0F.
color_at:
    tay
    clc
    txa
    adc screen_row_lo,y
    sta zp_ptr1
    lda screen_row_hi,y
    adc #($d8 - $04)
    sta zp_ptr1_hi
    ldy #0
    lda (zp_ptr1),y
    and #$0f
    rts

.macro FailIfNe(label) {
    beq *+5
    jmp label
}
.macro FailIfCc(label) {
    bcs *+5
    jmp label
}

test_start:
    // ============================================================
    // Test 0: score_death_screen with GAME_FLAG_WINNER set
    // Verifies "* Total Winner *", "Ripe Old Age" (ignoring stale
    // DEATH_POISON / creature_name_buf), post-retirement level 45,
    // dungeon level 0, NO wizard banner, WIN high-score tag, and
    // "Press any key".
    // ============================================================
    jsr reset_fixture
    lda #GAME_FLAG_WINNER
    sta zp_game_flags
    jsr score_calculate
    jsr hiscore_insert
    lda score_new_rank
    :FailIfNe(!t0_fail+)
    lda hiscore_table + 22
    cmp #$80                    // CLASS_WARRIOR (0) | $80 winner marker
    :FailIfNe(!t0_fail+)

    jsr score_death_screen

    // Row 1: "* Total Winner * " in COL_RED
    lda #<exp_winner_title
    sta zp_ptr0
    lda #>exp_winner_title
    sta zp_ptr0_hi
    lda #1
    ldx #SDS_DIED_COL
    jsr assert_screen_at
    :FailIfCc(!t0_fail+)
    lda #1
    ldx #SDS_DIED_COL
    jsr color_at
    cmp #COL_RED
    :FailIfNe(!t0_fail+)

    // Row 4: "Human Warrior  Level 45"
    lda #<exp_race_class_lvl
    sta zp_ptr0
    lda #>exp_race_class_lvl
    sta zp_ptr0_hi
    lda #4
    ldx #SDS_INFO_COL
    jsr assert_screen_at
    :FailIfCc(!t0_fail+)

    // Row 5: "Killed on dungeon level 0 "
    lda #<exp_dlvl0
    sta zp_ptr0
    lda #>exp_dlvl0
    sta zp_ptr0_hi
    lda #5
    ldx #SDS_INFO_COL
    jsr assert_screen_at
    :FailIfCc(!t0_fail+)

    // Row 7: "Ripe Old Age     " in COL_ORANGE (no "Killed by" / "Poison" / "Balrog")
    lda #<exp_ripe_old_age
    sta zp_ptr0
    lda #>exp_ripe_old_age
    sta zp_ptr0_hi
    lda #7
    ldx #SDS_INFO_COL
    jsr assert_screen_at
    :FailIfCc(!t0_fail+)
    lda #7
    ldx #SDS_INFO_COL
    jsr color_at
    cmp #COL_ORANGE
    :FailIfNe(!t0_fail+)

    // Row 13: no wizard banner when GAME_FLAG_WIZARD is clear
    lda #<exp_blank_wizard
    sta zp_ptr0
    lda #>exp_blank_wizard
    sta zp_ptr0_hi
    lda #13
    ldx #SDS_WIZARD_COL
    jsr assert_screen_at
    :FailIfCc(!t0_fail+)

    // Row 15: winner entry shows "LV45 WIN" in COL_YELLOW
    lda #<exp_hiscore_win
    sta zp_ptr0
    lda #>exp_hiscore_win
    sta zp_ptr0_hi
    lda #15
    ldx #SDS_HISCORE_PAD_COL
    jsr assert_screen_at
    :FailIfCc(!t0_fail+)
    lda #15
    ldx #SDS_HISCORE_ROW_COL
    jsr color_at
    cmp #COL_YELLOW
    :FailIfNe(!t0_fail+)

    // Last row: "Press any key"
    lda #<exp_press_any
    sta zp_ptr0
    lda #>exp_press_any
    sta zp_ptr0_hi
    lda #(SCREEN_ROWS - 1)
    ldx #SDS_ANYKEY_COL
    jsr assert_screen_at
    :FailIfCc(!t0_fail+)

    lda #$01
    .byte $2c
!t0_fail:
    lda #$00
    sta tc_results + 0

    // ============================================================
    // Test 1: Non-winner control (GAME_FLAG_WINNER clear)
    // Verifies "* You have died *" and "Killed by Poison".
    // ============================================================
    jsr reset_fixture
    lda #0
    sta zp_game_flags
    jsr score_calculate
    jsr score_death_screen

    lda #<exp_died_title
    sta zp_ptr0
    lda #>exp_died_title
    sta zp_ptr0_hi
    lda #1
    ldx #SDS_DIED_COL
    jsr assert_screen_at
    bcc !t1_fail+

    lda #<exp_killed_poison
    sta zp_ptr0
    lda #>exp_killed_poison
    sta zp_ptr0_hi
    lda #7
    ldx #SDS_INFO_COL
    jsr assert_screen_at
    bcc !t1_fail+

    lda #$01
    .byte $2c
!t1_fail:
    lda #$00
    sta tc_results + 1

    // ============================================================
    // Test 2: GAME_FLAG_WIZARD | GAME_FLAG_WINNER on score_death_screen
    // Verifies "* Total Winner *", "Ripe Old Age", "WIZARD RUN - NO RANK",
    // and existing table entry rendered without yellow highlight.
    // ============================================================
    jsr reset_fixture
    // Seed 1 existing entry ("HERO") at index 0, score_new_rank = $FF
    lda #1
    sta hiscore_count
    ldx #0
!t2_seed:
    lda seed_hero_entry,x
    sta hiscore_table,x
    inx
    cpx #HISCORE_ENTRY_SIZE
    bne !t2_seed-
    lda #$ff
    sta score_new_rank

    lda #(GAME_FLAG_WIZARD | GAME_FLAG_WINNER)
    sta zp_game_flags
    jsr score_calculate
    jsr score_death_screen

    lda #<exp_winner_title
    sta zp_ptr0
    lda #>exp_winner_title
    sta zp_ptr0_hi
    lda #1
    ldx #SDS_DIED_COL
    jsr assert_screen_at
    :FailIfCc(!t2_fail+)

    lda #<exp_ripe_old_age
    sta zp_ptr0
    lda #>exp_ripe_old_age
    sta zp_ptr0_hi
    lda #7
    ldx #SDS_INFO_COL
    jsr assert_screen_at
    :FailIfCc(!t2_fail+)

    lda #<exp_wizard_banner
    sta zp_ptr0
    lda #>exp_wizard_banner
    sta zp_ptr0_hi
    lda #13
    ldx #SDS_WIZARD_COL
    jsr assert_screen_at
    :FailIfCc(!t2_fail+)
    lda #13
    ldx #SDS_WIZARD_COL
    jsr color_at
    cmp #COL_YELLOW
    :FailIfNe(!t2_fail+)

    lda #<exp_seed_hero_row
    sta zp_ptr0
    lda #>exp_seed_hero_row
    sta zp_ptr0_hi
    lda #15
    ldx #SDS_HISCORE_ROW_COL
    jsr assert_screen_at
    :FailIfCc(!t2_fail+)
    lda #15
    ldx #SDS_HISCORE_ROW_COL
    jsr color_at
    cmp #COL_LGREY
    :FailIfNe(!t2_fail+)

    lda #$01
    .byte $2c
!t2_fail:
    lda #$00
    sta tc_results + 2

    // ============================================================
    // Test 3: royal_screen renders crown/victory copy, player name,
    // and dismiss prompt, calling input_get_modal_dismiss_key once.
    // ============================================================
    jsr reset_fixture
    jsr royal_screen
    lda test_dismiss_calls
    cmp #1
    :FailIfNe(!t3_fail+)

    lda #<exp_royal_vvv
    sta zp_ptr0
    lda #>exp_royal_vvv
    sta zp_ptr0_hi
    lda #12
    ldx #ROYAL_COL_BASE
    jsr assert_screen_at
    :FailIfCc(!t3_fail+)

    lda #<exp_royal_hail
    sta zp_ptr0
    lda #>exp_royal_hail
    sta zp_ptr0_hi
    lda #14
    ldx #ROYAL_COL_BASE
    jsr assert_screen_at
    :FailIfCc(!t3_fail+)

    lda #<exp_royal_title
    sta zp_ptr0
    lda #>exp_royal_title
    sta zp_ptr0_hi
    lda #16
    ldx #ROYAL_COL_BASE
    jsr assert_screen_at
    :FailIfCc(!t3_fail+)

    lda #<fixture_name
    sta zp_ptr0
    lda #>fixture_name
    sta zp_ptr0_hi
    lda #17
    ldx #(ROYAL_COL_BASE + 12)
    jsr assert_screen_at
    :FailIfCc(!t3_fail+)

    lda #<exp_royal_press
    sta zp_ptr0
    lda #>exp_royal_press
    sta zp_ptr0_hi
    lda #23
    ldx #ROYAL_COL_BASE
    jsr assert_screen_at
    :FailIfCc(!t3_fail+)

    lda #$01
    .byte $2c
!t3_fail:
    lda #$00
    sta tc_results + 3

    // ============================================================
    // Test 4: hiscore_insert marks $80 only when GAME_FLAG_WINNER set
    // and preserves descending sort order with non-winner entry.
    // ============================================================
    jsr reset_fixture
    lda #2                      // CLASS_PRIEST
    sta player_data + PL_CLASS
    lda #$d0
    sta score_accum_0
    lda #$07
    sta score_accum_1
    lda #0
    sta score_accum_2
    lda #GAME_FLAG_WINNER
    sta zp_game_flags
    jsr hiscore_insert
    lda score_new_rank
    bne !t4_fail+

    lda #$e8
    sta score_accum_0
    lda #$03
    sta score_accum_1
    lda #0
    sta score_accum_2
    sta zp_game_flags
    jsr hiscore_insert
    lda score_new_rank
    cmp #1
    bne !t4_fail+
    lda hiscore_count
    cmp #2
    bne !t4_fail+
    lda hiscore_table + 22
    cmp #$82                    // Winner Priest: $02 | $80
    bne !t4_fail+
    lda hiscore_table + HISCORE_ENTRY_SIZE + 22
    cmp #$02                    // Non-winner Priest: $02
    bne !t4_fail+

    lda #$01
    .byte $2c
!t4_fail:
    lda #$00
    sta tc_results + 4

    jmp test_finish

fixture_name:       .text "ARAGORN" ; .byte 0
fixture_creature:   .text "Balrog" ; .byte 0

exp_winner_title:   .text "* Total Winner * " ; .byte 0
exp_died_title:     .text "* You have died *" ; .byte 0
exp_race_class_lvl: .text "Human Warrior  Level 45" ; .byte 0
exp_dlvl0:          .text "Killed on dungeon level 0 " ; .byte 0
exp_ripe_old_age:   .text "Ripe Old Age     " ; .byte 0
exp_killed_poison:  .text "Killed by Poison" ; .byte 0
exp_blank_wizard:   .text "                    " ; .byte 0
exp_wizard_banner:  .text "WIZARD RUN - NO RANK" ; .byte 0
exp_hiscore_win:    .text "LV45 WIN" ; .byte 0
exp_press_any:      .text "Press any key" ; .byte 0
exp_seed_hero_row:  .text " 1. 1000 HERO" ; .byte 0
exp_royal_vvv:      .text "          Veni, Vidi, Vici!         " ; .byte 0
exp_royal_hail:     .text "      I came, I saw, I conquered!   " ; .byte 0
exp_royal_title:    .text "          All Hail the Mighty       " ; .byte 0
exp_royal_press:    .text "             Press any key          " ; .byte 0

seed_hero_entry:
    .text "HERO            "        // 16 bytes
    .byte $e8, $03, $00             // score 1000
    .byte 10                        // level
    .byte 5                         // max_dlvl
    .byte 0                         // race
    .byte 1                         // class (non-winner)
