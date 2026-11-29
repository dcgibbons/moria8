#importonce
// test_balrog_retirement128.s — Focused C128 80-col VDC coverage for
// royal-retirement winner display (score_death_screen with GAME_FLAG_WINNER,
// royal_screen, and GAME_FLAG_WIZARD | GAME_FLAG_WINNER banner/highlight
// invariants).

.encoding "screencode_mixed"

#import "../../../../core/6502/zeropage.s"
#import "../screen_vdc.s"
#import "../../../../core/6502/color.s"
#import "../../../../core/6502/rng.s"
#import "../../../../core/6502/math.s"
#import "../../../../core/6502/tables.s"
#define HELP_TITLE_EXTERNAL
#import "../../../../core/6502/ui_help_clear.s"
#undef HELP_TITLE_EXTERNAL

.pc = $0801 "BASIC Stub"
:BasicUpstart2(test_start)

.pc = $3000 "Test Code"

// Death source constants required by core/6502/score.s
.const DEATH_TRAP_PIT = $F9
.const DEATH_CURSED  = $FD
.const DEATH_POISON  = $FE
.const DEATH_STARVE  = $FF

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

screen_put_string_ay:
    sta zp_ptr0
    sty zp_ptr0_hi
    jmp hal_screen_put_string

#import "../../../../core/6502/score.s"
#import "../../../../core/6502/royal.s"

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

// assert_vdc_at — A = row, X = col, zp_ptr0 = expected C-string.
// Reads sequentially from VDC update pointer (auto-incremented by reg 31).
// Returns C=1 on match, C=0 on mismatch.
assert_vdc_at:
    sta zp_cursor_row
    stx zp_cursor_col
    jsr screen_set_cursor
    lda zp_screen_hi
    ldy zp_screen_lo
    jsr vdc_set_update_addr
    ldy #0
!loop:
    lda (zp_ptr0),y
    beq !ok+
    sta vdc_cmp_tmp
    ldx #31
    jsr vdc_read_reg
    cmp vdc_cmp_tmp
    bne !bad+
    iny
    bne !loop-
!ok:
    sec
    rts
!bad:
    clc
    rts
vdc_cmp_tmp: .byte 0

// vdc_attr_at — A = row, X = col -> returns A = VDC attribute byte.
vdc_attr_at:
    sta zp_cursor_row
    stx zp_cursor_col
    jsr screen_set_cursor
    lda zp_color_hi
    ldy zp_color_lo
    jsr vdc_set_update_addr
    ldx #31
    jmp vdc_read_reg

.macro FailIfNe() {
    beq *+5
    jmp test_fail
}
.macro FailIfCc() {
    bcs *+5
    jmp test_fail
}

test_start:
    sei
    cld
    ldx #$ff
    txs

    // Test 0: score_death_screen with GAME_FLAG_WINNER set on 80-col VDC
    jsr reset_fixture
    lda #GAME_FLAG_WINNER
    sta zp_game_flags
    jsr score_calculate
    jsr hiscore_insert
    lda score_new_rank
    :FailIfNe()
    lda hiscore_table + 22
    cmp #$80
    :FailIfNe()

    jsr score_death_screen

    lda #<exp_winner_title
    sta zp_ptr0
    lda #>exp_winner_title
    sta zp_ptr0_hi
    lda #1
    ldx #SDS_DIED_COL
    jsr assert_vdc_at
    :FailIfCc()
    lda #1
    ldx #SDS_DIED_COL
    jsr vdc_attr_at
    ldx #COL_RED
    cmp vic_to_vdc_color,x
    :FailIfNe()

    lda #<exp_race_class_lvl
    sta zp_ptr0
    lda #>exp_race_class_lvl
    sta zp_ptr0_hi
    lda #4
    ldx #SDS_INFO_COL
    jsr assert_vdc_at
    :FailIfCc()

    lda #<exp_dlvl0
    sta zp_ptr0
    lda #>exp_dlvl0
    sta zp_ptr0_hi
    lda #5
    ldx #SDS_INFO_COL
    jsr assert_vdc_at
    :FailIfCc()

    lda #<exp_ripe_old_age
    sta zp_ptr0
    lda #>exp_ripe_old_age
    sta zp_ptr0_hi
    lda #7
    ldx #SDS_INFO_COL
    jsr assert_vdc_at
    :FailIfCc()
    lda #7
    ldx #SDS_INFO_COL
    jsr vdc_attr_at
    ldx #COL_ORANGE
    cmp vic_to_vdc_color,x
    :FailIfNe()

    lda #<exp_blank_wizard
    sta zp_ptr0
    lda #>exp_blank_wizard
    sta zp_ptr0_hi
    lda #13
    ldx #SDS_WIZARD_COL
    jsr assert_vdc_at
    :FailIfCc()

    lda #<exp_hiscore_win
    sta zp_ptr0
    lda #>exp_hiscore_win
    sta zp_ptr0_hi
    lda #15
    ldx #SDS_HISCORE_PAD_COL
    jsr assert_vdc_at
    :FailIfCc()
    lda #15
    ldx #SDS_HISCORE_ROW_COL
    jsr vdc_attr_at
    ldx #COL_YELLOW
    cmp vic_to_vdc_color,x
    :FailIfNe()

    lda #<exp_press_any
    sta zp_ptr0
    lda #>exp_press_any
    sta zp_ptr0_hi
    lda #(SCREEN_ROWS - 1)
    ldx #SDS_ANYKEY_COL
    jsr assert_vdc_at
    :FailIfCc()

    // Test 1: Non-winner control (GAME_FLAG_WINNER clear)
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
    jsr assert_vdc_at
    :FailIfCc()

    lda #<exp_killed_poison
    sta zp_ptr0
    lda #>exp_killed_poison
    sta zp_ptr0_hi
    lda #7
    ldx #SDS_INFO_COL
    jsr assert_vdc_at
    :FailIfCc()

    // Test 2: GAME_FLAG_WIZARD | GAME_FLAG_WINNER on score_death_screen
    jsr reset_fixture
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
    jsr assert_vdc_at
    :FailIfCc()

    lda #<exp_ripe_old_age
    sta zp_ptr0
    lda #>exp_ripe_old_age
    sta zp_ptr0_hi
    lda #7
    ldx #SDS_INFO_COL
    jsr assert_vdc_at
    :FailIfCc()

    lda #<exp_wizard_banner
    sta zp_ptr0
    lda #>exp_wizard_banner
    sta zp_ptr0_hi
    lda #13
    ldx #SDS_WIZARD_COL
    jsr assert_vdc_at
    :FailIfCc()
    lda #13
    ldx #SDS_WIZARD_COL
    jsr vdc_attr_at
    ldx #COL_YELLOW
    cmp vic_to_vdc_color,x
    :FailIfNe()

    lda #<exp_seed_hero_row
    sta zp_ptr0
    lda #>exp_seed_hero_row
    sta zp_ptr0_hi
    lda #15
    ldx #SDS_HISCORE_ROW_COL
    jsr assert_vdc_at
    :FailIfCc()
    lda #15
    ldx #SDS_HISCORE_ROW_COL
    jsr vdc_attr_at
    ldx #COL_LGREY
    cmp vic_to_vdc_color,x
    :FailIfNe()

    // Test 3: royal_screen centered on 80-col VDC & calls dismiss hook once
    jsr reset_fixture
    jsr royal_screen
    lda test_dismiss_calls
    cmp #1
    :FailIfNe()

    lda #<exp_royal_vvv
    sta zp_ptr0
    lda #>exp_royal_vvv
    sta zp_ptr0_hi
    lda #12
    ldx #ROYAL_COL_BASE
    jsr assert_vdc_at
    :FailIfCc()

    lda #<exp_royal_hail
    sta zp_ptr0
    lda #>exp_royal_hail
    sta zp_ptr0_hi
    lda #14
    ldx #ROYAL_COL_BASE
    jsr assert_vdc_at
    :FailIfCc()

    lda #<exp_royal_title
    sta zp_ptr0
    lda #>exp_royal_title
    sta zp_ptr0_hi
    lda #16
    ldx #ROYAL_COL_BASE
    jsr assert_vdc_at
    :FailIfCc()

    lda #<fixture_name
    sta zp_ptr0
    lda #>fixture_name
    sta zp_ptr0_hi
    lda #17
    ldx #(ROYAL_COL_BASE + 12)
    jsr assert_vdc_at
    :FailIfCc()

    lda #<exp_royal_press
    sta zp_ptr0
    lda #>exp_royal_press
    sta zp_ptr0_hi
    lda #23
    ldx #ROYAL_COL_BASE
    jsr assert_vdc_at
    :FailIfCc()

test_pass:
    jmp test_pass

test_fail:
    jmp test_fail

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
    .text "HERO            "
    .byte $e8, $03, $00
    .byte 10
    .byte 5
    .byte 0
    .byte 1
