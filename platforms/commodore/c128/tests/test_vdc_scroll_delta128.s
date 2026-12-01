#importonce
// test_vdc_scroll_delta128.s — Runtime coverage for real VDC scroll-delta paths
//
// Exercises the actual C128 `render_viewport_scroll_delta` implementation,
// including VDC block copy and exposed-strip redraw. This closes the current
// coverage gap where `test_main_loop128.s` stubs the delta routine entirely.

#import "../../../../core/6502/zeropage.s"
#import "test_helpers128.s"
#import "../memory128.s"
#import "../config128.s"
#import "../../../../core/6502/item_defs.s"

.const EMPTY_SLOT = $ff
.const MX_X = 0
.const MX_Y = 1
.const MX_TYPE = 2
.const MX_FLAGS = 5
.const MF_VISIBLE = $08
.const MF_DETECTED = $10
.const MAX_MONSTERS = 32
.const TEST_DETECT_TIMER_ACTIVE = 2

#import "../../../../core/6502/dungeon_data.s"

// Test-only map write helper. Product code no longer exposes map_set_tile.
map_set_tile:
    pha
    lda map_row_lo,y
    sta zp_ptr0
    lda map_row_hi,y
    sta zp_ptr0_hi
    txa
    tay
    pla
    :MapWrite_ptr0_y()
    rts

#import "../../../../core/6502/color.s"
#import "../screen_vdc.s"
#import "../../../../core/6502/floor_item_page.s"
#import "../dungeon_render_vdc.s"

.pc = $0801 "BASIC Stub"
:BasicUpstart2(test_start)

.pc = $4000 "Test Code"

c128_restore_runtime_state:
    rts

update_visibility:
    rts

// Minimal renderer dependencies for paths we intentionally do not exercise.
eff_detect_timer: .byte 0
eff_detect_evil_mode: .byte 0
vis_room_revealed: .byte 0
vis_force_redraw_pending: .byte 0
vis_cached_room_idx:.byte 0
test_item_active:    .byte 0
test_item_x:         .byte 0
test_item_y:         .byte 0
test_item_type:      .byte 0
test_item_color:     .byte COL_WHITE
test_mon_active:     .byte 0
test_mon_x:          .byte 0
test_mon_y:          .byte 0
test_mon_type:       .byte 0
test_mon_flags:      .byte 0
test_mon_color_vic:  .byte COL_WHITE
test_glyph_active:   .byte 0
.label glyph_active = test_glyph_active
test_glyph_x:        .byte 0
test_glyph_y:        .byte 0

fi_item_id: .fill MAX_FLOOR_ITEMS, FI_EMPTY
fi_meta_hi: .fill MAX_FLOOR_ITEMS, 0   // the floor items' page (floor_item_page_x)
fi_x:       .fill MAX_FLOOR_ITEMS, 0
fi_y:       .fill MAX_FLOOR_ITEMS, 0
it_display: .fill 2, 0
item_get_display_char:
    lda it_display,x
    rts

cr_display: .fill 2, 0
cr_color:   .fill 2, 0
monster_stub_entry:
    .fill 12, EMPTY_SLOT

item_get_floor_color:
    lda test_item_color
    rts

floor_item_find_at:
    ldx test_item_active
    beq !miss+
    cmp test_item_x
    bne !miss+
    tya
    cmp test_item_y
    bne !miss+
    lda test_item_type
    sta fi_item_id
    ldx #0
    sec
    rts
!miss:
    clc
    rts

monster_find_at:
    ldx test_mon_active
    beq !miss+
    cmp test_mon_x
    bne !miss+
    tya
    cmp test_mon_y
    bne !miss+
    lda test_mon_type
    sta monster_stub_entry + MX_TYPE
    lda test_mon_flags
    sta monster_stub_entry + MX_FLAGS
    ldx #0
    sec
    rts
!miss:
    clc
    rts

// Slot 0 is the test monster; every other slot is empty. render_viewport
// scans the table by slot, so the entry is filled here, not only by
// monster_find_at.
monster_get_ptr:
    cpx #0
    bne !empty+
    lda test_mon_active
    beq !empty+
    lda test_mon_type
    sta monster_stub_entry + MX_TYPE
    lda test_mon_flags
    sta monster_stub_entry + MX_FLAGS
    lda test_mon_x
    sta monster_stub_entry + MX_X
    lda test_mon_y
    sta monster_stub_entry + MX_Y
    lda #<monster_stub_entry
    sta zp_ptr0
    lda #>monster_stub_entry
    sta zp_ptr0_hi
    rts
!empty:
    lda #<monster_empty_entry
    sta zp_ptr0
    lda #>monster_empty_entry
    sta zp_ptr0_hi
    rts
monster_empty_entry:
    .fill 12, EMPTY_SLOT

glyph_find_at:
    ldx test_glyph_active
    beq !miss+
    cmp test_glyph_x
    bne !miss+
    tya
    cmp test_glyph_y
    bne !miss+
    ldx #0
    sec
    rts
!miss:
    clc
    rts

monster_get_threat_color:
    lda test_mon_color_vic
    rts

test_row_seed:
    .byte $11, $18, $1f, $26, $2d, $34, $3b, $42, $49, $50
    .byte $57, $5e, $65, $6c, $73, $7a, $81, $88, $8f

test_attr_seed:
    .byte $0, $3, $6, $9, $c, $f, $2, $5, $8, $b
    .byte $e, $1, $4, $7, $a, $d, $0, $3, $6

test_row_rel:      .byte 0
test_col_rel:      .byte 0
test_expected_char:.byte 0
test_expected_attr:.byte 0
test_work:         .byte 0
test_abs_row:      .byte 0
test_abs_col:      .byte 0
test_copy_row:     .byte 0
test_copy_col:     .byte 0
test_src_row:      .byte 0

test_start:
    jsr init_common_mmu_helpers   // MapRead/MapWrite go through common RAM ($0C00)
    sei
    cld
    ldx #$ff
    txs

    lda #MMU_ALL_RAM
    sta MMU_CR

    lda #COL_WHITE
    sta zp_text_color
    lda #1
    sta zp_player_dlvl
    lda #6
    sta zp_light_radius
    lda #140
    sta zp_player_x
    lda #50
    sta zp_player_y
    lda #0
    sta eff_detect_timer

    jsr init_floor_items
    jsr test_render_single_tile_hidden_blank
    jsr test_render_single_tile_unmarked_occupied_unvisited
    jsr test_render_single_tile_visible_unvisited
    jsr test_render_single_tile_detected_unvisited_without_timer
    jsr test_render_single_tile_visible_dimmed
    jsr test_render_single_tile_item_override
    jsr test_render_single_tile_monster_override
    jsr test_render_single_tile_player_override
    jsr test_render_single_tile_detect_timer_hides_unmarked_monster
    jsr test_render_viewport_player_override_unvisited
    jsr test_render_viewport_unmarked_occupied_unvisited
    jsr test_render_viewport_detect_evil_unvisited
    jsr test_render_viewport_glyph_overlay
    jsr test_render_viewport_dimmed_glyph_hidden
    jsr test_scroll_delta_skips_pending_full_redraw
    jsr test_h_scroll_left_fast_path
    jsr test_h_scroll_left_local_area_repairs_stale_monster
    jsr test_h_scroll_right_fast_path
    jsr test_v_scroll_up_first_op_uses_copy_mode
    jsr test_v_scroll_up_fast_path
    jsr test_v_scroll_up_local_area_repairs_stale_monster
    jsr test_v_scroll_down_fast_path
    jsr test_p7_screen_clear_after_copy_mode
    jsr test_p7_screen_clear_row_after_copy_mode
    jsr test_p9_render_local_area_burst

    jmp test_pass

init_floor_items:
    ldx #MAX_FLOOR_ITEMS - 1
    lda #FI_EMPTY
!loop:
    sta fi_item_id,x
    dex
    bpl !loop-
    jsr reset_render_overrides
    lda #$69
    sta it_display + 1
    lda #$4d
    sta cr_display + 1
    rts

reset_render_overrides:
    lda #0
    sta test_item_active
    sta test_mon_active
    sta test_mon_flags
    sta zp_eff_blind
    sta test_glyph_active
    sta vis_cached_room_idx
    sta eff_detect_evil_mode
    rts

setup_single_tile_scene:
    jsr reset_render_overrides
    jsr screen_clear
    lda #10
    sta zp_view_x
    sta old_view_x
    sta zp_view_y
    sta old_view_y
    lda #20
    sta zp_player_x
    sta old_player_x
    lda #20
    sta zp_player_y
    sta old_player_y
    lda #1
    sta zp_light_radius
    lda #1
    sta zp_player_dlvl
    rts

test_render_single_tile_hidden_blank:
    jsr setup_single_tile_scene
    lda #1
    sta test_item_active
    lda #24
    sta test_item_x
    lda #20
    sta test_item_y
    lda #1
    sta test_item_type
    lda #COL_GREEN
    sta test_item_color
    lda #1
    sta test_mon_active
    lda #24
    sta test_mon_x
    lda #20
    sta test_mon_y
    lda #1
    sta test_mon_type
    lda #COL_RED
    sta test_mon_color_vic
    ldx #24
    ldy #20
    lda #((TILE_FLOOR << 4) | FLAG_HAS_ITEM | FLAG_OCCUPIED)
    jsr map_set_tile
    lda #24
    sta zp_temp0
    lda #20
    sta zp_temp1
    jsr render_single_tile
    lda #10
    sta test_row_rel
    lda #14
    sta test_col_rel
    lda #SC_SPACE
    sta test_expected_char
    lda #VDC_BLACK
    sta test_expected_attr
    jsr assert_vdc_cell
    rts

test_render_single_tile_unmarked_occupied_unvisited:
    jsr setup_single_tile_scene
    lda #1
    sta test_mon_active
    lda #24
    sta test_mon_x
    lda #20
    sta test_mon_y
    lda #1
    sta test_mon_type
    lda #COL_RED
    sta test_mon_color_vic
    ldx #24
    ldy #20
    lda #((TILE_FLOOR << 4) | FLAG_OCCUPIED)
    jsr map_set_tile
    lda #24
    sta zp_temp0
    lda #20
    sta zp_temp1
    jsr render_single_tile
    lda #10
    sta test_row_rel
    lda #14
    sta test_col_rel
    lda #SC_SPACE
    sta test_expected_char
    lda #VDC_BLACK
    sta test_expected_attr
    jsr assert_vdc_cell
    rts

test_render_single_tile_visible_unvisited:
    jsr setup_single_tile_scene
    lda #1
    sta test_mon_active
    lda #24
    sta test_mon_x
    lda #20
    sta test_mon_y
    lda #1
    sta test_mon_type
    lda #MF_VISIBLE
    sta test_mon_flags
    lda #COL_RED
    sta test_mon_color_vic
    ldx #24
    ldy #20
    lda #((TILE_FLOOR << 4) | FLAG_OCCUPIED)
    jsr map_set_tile
    lda #24
    sta zp_temp0
    lda #20
    sta zp_temp1
    jsr render_single_tile
    lda #10
    sta test_row_rel
    lda #14
    sta test_col_rel
    lda cr_display + 1
    sta test_expected_char
    lda #VDC_RED
    sta test_expected_attr
    jsr assert_vdc_cell
    rts

test_render_single_tile_detected_unvisited_without_timer:
    jsr setup_single_tile_scene
    lda #0
    sta eff_detect_timer
    lda #1
    sta test_mon_active
    lda #24
    sta test_mon_x
    lda #20
    sta test_mon_y
    lda #1
    sta test_mon_type
    lda #MF_DETECTED
    sta test_mon_flags
    lda #COL_RED
    sta test_mon_color_vic
    ldx #24
    ldy #20
    lda #((TILE_FLOOR << 4) | FLAG_OCCUPIED)
    jsr map_set_tile
    lda #24
    sta zp_temp0
    lda #20
    sta zp_temp1
    jsr render_single_tile
    lda #10
    sta test_row_rel
    lda #14
    sta test_col_rel
    lda cr_display + 1
    sta test_expected_char
    lda #VDC_RED
    sta test_expected_attr
    jsr assert_vdc_cell
    rts

test_render_single_tile_visible_dimmed:
    jsr setup_single_tile_scene
    lda #1
    sta test_mon_active
    lda #24
    sta test_mon_x
    lda #20
    sta test_mon_y
    lda #1
    sta test_mon_type
    lda #(MF_VISIBLE | MF_DETECTED)
    sta test_mon_flags
    lda #COL_RED
    sta test_mon_color_vic
    ldx #24
    ldy #20
    lda #((TILE_FLOOR << 4) | FLAG_VISITED | FLAG_OCCUPIED)
    jsr map_set_tile
    lda #24
    sta zp_temp0
    lda #20
    sta zp_temp1
    jsr render_single_tile
    lda #10
    sta test_row_rel
    lda #14
    sta test_col_rel
    lda cr_display + 1
    sta test_expected_char
    lda vic_to_vdc_color + COL_RED
    sta test_expected_attr
    jsr assert_vdc_cell
    rts

test_render_single_tile_item_override:
    jsr setup_single_tile_scene
    lda #1
    sta test_item_active
    lda #21
    sta test_item_x
    lda #20
    sta test_item_y
    lda #1
    sta test_item_type
    lda #COL_GREEN
    sta test_item_color
    ldx #21
    ldy #20
    lda #((TILE_FLOOR << 4) | FLAG_VISITED | FLAG_LIT | FLAG_HAS_ITEM)
    jsr map_set_tile
    lda #21
    sta zp_temp0
    lda #20
    sta zp_temp1
    jsr render_single_tile
    lda #10
    sta test_row_rel
    lda #11
    sta test_col_rel
    lda it_display + 1
    sta test_expected_char
    lda vic_to_vdc_color + COL_GREEN
    sta test_expected_attr
    jsr assert_vdc_cell
    rts

test_render_single_tile_monster_override:
    jsr setup_single_tile_scene
    lda #1
    sta test_item_active
    lda #21
    sta test_item_x
    lda #20
    sta test_item_y
    lda #1
    sta test_item_type
    lda #COL_GREEN
    sta test_item_color
    lda #1
    sta test_mon_active
    lda #21
    sta test_mon_x
    lda #20
    sta test_mon_y
    lda #1
    sta test_mon_type
    lda #COL_RED
    sta test_mon_color_vic
    ldx #21
    ldy #20
    lda #MF_VISIBLE
    sta test_mon_flags
    // A visible creature on the square draws over its item. This set no
    // FLAG_OCCUPIED or MF_VISIBLE and expected a blank square, which no
    // render gives: the item showed, as in the item_override case above.
    lda #((TILE_FLOOR << 4) | FLAG_VISITED | FLAG_LIT | FLAG_HAS_ITEM | FLAG_OCCUPIED)
    jsr map_set_tile
    lda #21
    sta zp_temp0
    lda #20
    sta zp_temp1
    jsr render_single_tile
    lda #10
    sta test_row_rel
    lda #11
    sta test_col_rel
    lda cr_display + 1
    sta test_expected_char
    lda vic_to_vdc_color + COL_RED
    sta test_expected_attr
    jsr assert_vdc_cell
    rts

test_render_single_tile_player_override:
    jsr setup_single_tile_scene
    lda #1
    sta test_item_active
    lda #20
    sta test_item_x
    lda #20
    sta test_item_y
    lda #1
    sta test_item_type
    lda #COL_GREEN
    sta test_item_color
    lda #1
    sta test_mon_active
    lda #20
    sta test_mon_x
    lda #20
    sta test_mon_y
    lda #1
    sta test_mon_type
    lda #COL_RED
    sta test_mon_color_vic
    ldx #20
    ldy #20
    lda #((TILE_FLOOR << 4) | FLAG_VISITED | FLAG_LIT | FLAG_HAS_ITEM | FLAG_OCCUPIED)
    jsr map_set_tile
    lda #20
    sta zp_temp0
    lda #20
    sta zp_temp1
    jsr render_single_tile
    lda #10
    sta test_row_rel
    lda #10
    sta test_col_rel
    lda #SC_PLAYER
    sta test_expected_char
    lda #VDC_WHITE
    sta test_expected_attr
    jsr assert_vdc_cell
    rts

test_render_single_tile_detect_timer_hides_unmarked_monster:
    jsr setup_single_tile_scene
    lda #TEST_DETECT_TIMER_ACTIVE
    sta eff_detect_timer
    lda #1
    sta test_mon_active
    lda #24
    sta test_mon_x
    lda #20
    sta test_mon_y
    lda #1
    sta test_mon_type
    lda #COL_RED
    sta test_mon_color_vic
    ldx #24
    ldy #20
    lda #((TILE_FLOOR << 4) | FLAG_OCCUPIED)
    jsr map_set_tile
    lda #24
    sta zp_temp0
    lda #20
    sta zp_temp1
    jsr render_single_tile
    lda #10
    sta test_row_rel
    lda #14
    sta test_col_rel
    lda #SC_SPACE
    sta test_expected_char
    lda #VDC_BLACK
    sta test_expected_attr
    jsr assert_vdc_cell
    rts

test_render_viewport_player_override_unvisited:
    jsr setup_single_tile_scene
    ldx #20
    ldy #20
    lda #((TILE_FLOOR << 4))
    jsr map_set_tile
    jsr render_viewport
    lda #10
    sta test_row_rel
    lda #10
    sta test_col_rel
    lda #SC_PLAYER
    sta test_expected_char
    lda #VDC_WHITE
    sta test_expected_attr
    jsr assert_vdc_cell
    rts

test_render_viewport_unmarked_occupied_unvisited:
    jsr setup_single_tile_scene
    lda #1
    sta test_mon_active
    lda #24
    sta test_mon_x
    lda #20
    sta test_mon_y
    lda #1
    sta test_mon_type
    lda #COL_RED
    sta test_mon_color_vic
    ldx #24
    ldy #20
    lda #((TILE_FLOOR << 4) | FLAG_OCCUPIED)
    jsr map_set_tile
    jsr render_viewport
    lda #10
    sta test_row_rel
    lda #14
    sta test_col_rel
    lda #SC_SPACE
    sta test_expected_char
    lda #VDC_BLACK
    sta test_expected_attr
    jsr assert_vdc_cell
    rts

test_render_viewport_detect_evil_unvisited:
    jsr setup_single_tile_scene
    lda #1
    sta eff_detect_evil_mode
    sta test_mon_active
    lda #24
    sta test_mon_x
    lda #20
    sta test_mon_y
    lda #1
    sta test_mon_type
    lda #MF_DETECTED
    sta test_mon_flags
    lda #COL_RED
    sta test_mon_color_vic
    ldx #24
    ldy #20
    lda #((TILE_FLOOR << 4) | FLAG_OCCUPIED)
    jsr map_set_tile
    jsr render_viewport
    lda #10
    sta test_row_rel
    lda #14
    sta test_col_rel
    lda cr_display + 1
    sta test_expected_char
    lda #VDC_RED
    sta test_expected_attr
    jsr assert_vdc_cell
    rts

test_render_viewport_glyph_overlay:
    jsr setup_single_tile_scene
    lda #1
    sta test_glyph_active
    lda #24
    sta test_glyph_x
    lda #20
    sta test_glyph_y
    ldx #24
    ldy #20
    lda #((TILE_FLOOR << 4) | FLAG_VISITED | FLAG_LIT)
    jsr map_set_tile
    jsr render_viewport
    lda #10
    sta test_row_rel
    lda #14
    sta test_col_rel
    lda #SC_GLYPH
    sta test_expected_char
    lda #VDC_DGREY
    sta test_expected_attr
    jsr assert_vdc_cell
    rts

test_render_viewport_dimmed_glyph_hidden:
    jsr setup_single_tile_scene
    lda #1
    sta test_glyph_active
    lda #24
    sta test_glyph_x
    lda #20
    sta test_glyph_y
    ldx #24
    ldy #20
    lda #((TILE_FLOOR << 4) | FLAG_VISITED)
    jsr map_set_tile
    jsr render_viewport
    lda #10
    sta test_row_rel
    lda #14
    sta test_col_rel
    lda tile_screen_codes + TILE_FLOOR
    sta test_expected_char
    lda #VDC_DGREY
    sta test_expected_attr
    jsr assert_vdc_cell
    rts

test_scroll_delta_skips_pending_full_redraw:
    jsr prepare_pattern_screen
    lda #1
    sta vis_room_revealed
    lda #10
    sta old_view_x
    sta zp_view_y
    sta old_view_y
    lda #11
    sta zp_view_x
    jsr seed_right_strip_tiles
    jsr render_viewport_scroll_delta
    bcc !ok+
    jmp test_fail
!ok:
    lda #0
    sta vis_room_revealed
    sta test_row_rel
    sta test_col_rel
    ldx #0
    ldy #0
    jsr expect_seed_cell
    jsr assert_vdc_cell
    rts

test_h_scroll_left_fast_path:
    jsr prepare_pattern_screen
    lda #10
    sta old_view_x
    sta zp_view_y
    sta old_view_y
    lda #11
    sta zp_view_x
    jsr seed_right_strip_tiles
    jsr render_viewport_scroll_delta
    bcs !ok+
    jmp test_fail
!ok:

    lda #0
    sta test_row_rel
    lda #0
    sta test_col_rel
    ldx #0
    ldy #1
    jsr expect_seed_cell
    jsr assert_vdc_cell

    lda #9
    sta test_row_rel
    lda #10
    sta test_col_rel
    ldx #9
    ldy #11
    jsr expect_seed_cell
    jsr assert_vdc_cell

    lda #18
    sta test_row_rel
    lda #40
    sta test_col_rel
    ldx #18
    ldy #41
    jsr expect_seed_cell
    jsr assert_vdc_cell

    lda #0
    sta test_row_rel
    lda #VIEWPORT_W - 1
    sta test_col_rel
    ldx #0
    jsr expect_tile_index
    jsr assert_vdc_cell

    lda #9
    sta test_row_rel
    lda #VIEWPORT_W - 1
    sta test_col_rel
    ldx #9
    jsr expect_tile_index
    jsr assert_vdc_cell

    lda #18
    sta test_row_rel
    lda #VIEWPORT_W - 1
    sta test_col_rel
    ldx #18
    jsr expect_tile_index
    jsr assert_vdc_cell
    rts

test_h_scroll_right_fast_path:
    jsr prepare_pattern_screen
    lda #11
    sta old_view_x
    lda #10
    sta zp_view_x
    lda #10
    sta zp_view_y
    sta old_view_y
    jsr seed_left_strip_tiles
    jsr render_viewport_scroll_delta
    bcs !ok+
    jmp test_fail
!ok:

    // Shifted interior: viewport (r, c) == previously seeded (r, c-1);
    // distinct per-cell seeds expose any block-copy smear.
    lda #0
    sta test_row_rel
    lda #1
    sta test_col_rel
    ldx #0
    ldy #0
    jsr expect_seed_cell
    jsr assert_vdc_cell

    lda #9
    sta test_row_rel
    lda #18
    sta test_col_rel
    ldx #9
    ldy #17
    jsr expect_seed_cell
    jsr assert_vdc_cell

    lda #18
    sta test_row_rel
    lda #VIEWPORT_W - 1
    sta test_col_rel
    ldx #18
    ldy #VIEWPORT_W - 2
    jsr expect_seed_cell
    jsr assert_vdc_cell

    // Newly exposed leftmost column renders from the map.
    lda #0
    sta test_row_rel
    lda #0
    sta test_col_rel
    ldx #0
    jsr expect_tile_index
    jsr assert_vdc_cell

    lda #9
    sta test_row_rel
    lda #0
    sta test_col_rel
    ldx #9
    jsr expect_tile_index
    jsr assert_vdc_cell

    lda #18
    sta test_row_rel
    lda #0
    sta test_col_rel
    ldx #18
    jsr expect_tile_index
    jsr assert_vdc_cell
    rts

test_h_scroll_left_local_area_repairs_stale_monster:
    jsr setup_single_tile_scene
    lda #10
    sta old_view_x
    sta zp_view_y
    sta old_view_y
    lda #11
    sta zp_view_x
    lda #20
    sta old_player_x
    lda #21
    sta zp_player_x
    lda #20
    sta old_player_y
    sta zp_player_y
    lda #1
    sta zp_light_radius

    // The monster stands one tile past the player (who is drawn as '@'),
    // inside the box render_local_area repairs.
    lda #1
    sta test_mon_active
    sta test_mon_type
    lda #22
    sta test_mon_x
    lda #20
    sta test_mon_y
    lda #MF_VISIBLE
    sta test_mon_flags
    lda #COL_RED
    sta test_mon_color_vic
    ldx #22
    ldy #20
    lda #((TILE_FLOOR << 4) | FLAG_VISITED | FLAG_LIT | FLAG_OCCUPIED)
    jsr map_set_tile

    lda #10
    sta zp_view_x
    jsr render_viewport
    lda #11
    sta zp_view_x
    lda #0
    sta test_mon_flags
    jsr seed_right_strip_tiles
    jsr render_viewport_scroll_delta
    bcs !scrolled+
    jmp test_fail
!scrolled:
    lda #10
    sta test_row_rel
    lda #11
    sta test_col_rel
    lda cr_display + 1
    sta test_expected_char
    lda #VDC_RED
    sta test_expected_attr
    jsr assert_vdc_cell

    jsr render_local_area
    lda #10
    sta test_row_rel
    lda #11
    sta test_col_rel
    lda tile_screen_codes + TILE_FLOOR
    sta test_expected_char
    lda tile_vdc_colors + TILE_FLOOR
    sta test_expected_attr
    jsr assert_vdc_cell
    rts

test_v_scroll_up_fast_path:
    jsr prepare_pattern_screen
    lda #10
    sta zp_view_x
    sta old_view_x
    sta old_view_y
    lda #11
    sta zp_view_y
    jsr seed_bottom_strip_tiles
    jsr render_viewport_scroll_delta
    bcs !ok+
    jmp test_fail
!ok:

    lda #0
    sta test_row_rel
    lda #0
    sta test_col_rel
    ldx #1
    ldy #0
    jsr expect_seed_cell
    jsr assert_vdc_cell

    lda #8
    sta test_row_rel
    lda #33
    sta test_col_rel
    ldx #9
    ldy #33
    jsr expect_seed_cell
    jsr assert_vdc_cell

    lda #17
    sta test_row_rel
    lda #55
    sta test_col_rel
    ldx #18
    ldy #55
    jsr expect_seed_cell
    jsr assert_vdc_cell

    lda #VIEWPORT_H - 1
    sta test_row_rel
    lda #0
    sta test_col_rel
    ldx #0
    jsr expect_tile_index
    jsr assert_vdc_cell

    lda #VIEWPORT_H - 1
    sta test_row_rel
    lda #37
    sta test_col_rel
    ldx #37
    jsr expect_tile_index
    jsr assert_vdc_cell

    lda #VIEWPORT_H - 1
    sta test_row_rel
    lda #VIEWPORT_W - 1
    sta test_col_rel
    ldx #VIEWPORT_W - 1
    jsr expect_tile_index
    jsr assert_vdc_cell
    rts

test_v_scroll_up_local_area_repairs_stale_monster:
    jsr setup_single_tile_scene
    lda #10
    sta zp_view_x
    sta old_view_x
    sta old_view_y
    lda #11
    sta zp_view_y
    lda #20
    sta old_player_x
    sta zp_player_x
    sta old_player_y
    lda #21
    sta zp_player_y
    lda #1
    sta zp_light_radius

    lda #1
    sta test_mon_active
    sta test_mon_type
    // The monster stands one tile past the player (who is drawn as '@'),
    // inside the box render_local_area repairs.
    lda #20
    sta test_mon_x
    lda #22
    sta test_mon_y
    lda #MF_VISIBLE
    sta test_mon_flags
    lda #COL_RED
    sta test_mon_color_vic
    ldx #20
    ldy #22
    lda #((TILE_FLOOR << 4) | FLAG_VISITED | FLAG_LIT | FLAG_OCCUPIED)
    jsr map_set_tile

    lda #10
    sta zp_view_y
    jsr render_viewport
    lda #11
    sta zp_view_y
    lda #0
    sta test_mon_flags
    jsr seed_bottom_strip_tiles
    jsr render_viewport_scroll_delta
    bcs !scrolled+
    jmp test_fail
!scrolled:
    lda #11
    sta test_row_rel
    lda #10
    sta test_col_rel
    lda cr_display + 1
    sta test_expected_char
    lda #VDC_RED
    sta test_expected_attr
    jsr assert_vdc_cell

    jsr render_local_area
    lda #11
    sta test_row_rel
    lda #10
    sta test_col_rel
    lda tile_screen_codes + TILE_FLOOR
    sta test_expected_char
    lda tile_vdc_colors + TILE_FLOOR
    sta test_expected_attr
    jsr assert_vdc_cell
    rts

test_v_scroll_up_first_op_uses_copy_mode:
    jsr prepare_pattern_screen
    lda #10
    sta zp_view_x
    sta old_view_x
    sta old_view_y
    lda #11
    sta zp_view_y
    jsr seed_bottom_strip_tiles
    jsr force_vdc_fill_mode_and_seed_char
    jsr render_viewport_scroll_delta
    bcs !ok+
    jmp test_fail
!ok:

    lda #0
    sta test_row_rel
    lda #0
    sta test_col_rel
    ldx #1
    ldy #0
    jsr expect_seed_cell
    jsr assert_vdc_cell

    lda #0
    sta test_row_rel
    lda #33
    sta test_col_rel
    ldx #1
    ldy #33
    jsr expect_seed_cell
    jsr assert_vdc_cell

    lda #0
    sta test_row_rel
    lda #VIEWPORT_W - 1
    sta test_col_rel
    ldx #1
    ldy #VIEWPORT_W - 1
    jsr expect_seed_cell
    jsr assert_vdc_cell
    rts

test_v_scroll_down_fast_path:
    jsr prepare_pattern_screen
    lda #10
    sta zp_view_x
    sta old_view_x
    lda #11
    sta old_view_y
    lda #10
    sta zp_view_y
    jsr seed_top_strip_tiles
    jsr render_viewport_scroll_delta
    bcs !ok+
    jmp test_fail
!ok:

    lda #1
    sta test_row_rel
    lda #0
    sta test_col_rel
    ldx #0
    ldy #0
    jsr expect_seed_cell
    jsr assert_vdc_cell

    lda #10
    sta test_row_rel
    lda #29
    sta test_col_rel
    ldx #9
    ldy #29
    jsr expect_seed_cell
    jsr assert_vdc_cell

    lda #VIEWPORT_H - 1
    sta test_row_rel
    lda #63
    sta test_col_rel
    ldx #VIEWPORT_H - 2
    ldy #63
    jsr expect_seed_cell
    jsr assert_vdc_cell

    lda #0
    sta test_row_rel
    lda #0
    sta test_col_rel
    ldx #0
    jsr expect_tile_index
    jsr assert_vdc_cell

    lda #0
    sta test_row_rel
    lda #41
    sta test_col_rel
    ldx #41
    jsr expect_tile_index
    jsr assert_vdc_cell

    lda #0
    sta test_row_rel
    lda #VIEWPORT_W - 1
    sta test_col_rel
    ldx #VIEWPORT_W - 1
    jsr expect_tile_index
    jsr assert_vdc_cell
    rts

// P7: screen_clear uses exact 2,000-byte block fill, clears Reg 24 Copy mode,
// and never writes into $07D0 / $0FD0 / $1000.
test_p7_screen_clear_after_copy_mode:
    // Seed sentinels past the 2,000-byte live screen/attribute tables.
    lda #$07
    ldy #$d0
    jsr vdc_set_update_addr
    lda #$a5
    jsr vdc_write_data
    lda #$0f
    ldy #$d0
    jsr vdc_set_update_addr
    lda #$5a
    jsr vdc_write_data
    lda #>RVSD_SCRATCH_CHAR
    ldy #<RVSD_SCRATCH_CHAR
    jsr vdc_set_update_addr
    lda #$3c
    jsr vdc_write_data

    // Seed dirty bytes at start, middle, and final (1999th) cell.
    lda #$00
    ldy #$00
    jsr vdc_set_update_addr
    lda #$41
    jsr vdc_write_data
    lda #$07
    ldy #$cf
    jsr vdc_set_update_addr
    lda #$42
    jsr vdc_write_data
    lda #$0f
    ldy #$cf
    jsr vdc_set_update_addr
    lda #$81
    jsr vdc_write_data

    // Leave Reg 24 in Copy mode ($80) as scroll-delta does.
    lda #$80
    ldx #24
    jsr vdc_write_reg

    lda #COL_YELLOW
    sta zp_text_color
    jsr screen_clear

    // Live bounds cleared to SC_SPACE and VDC_YELLOW
    lda #$00
    ldy #$00
    jsr vdc_set_update_addr
    ldx #31
    jsr vdc_read_reg
    cmp #SC_SPACE
    beq !+
    jmp test_fail
!:  lda #$07
    ldy #$cf
    jsr vdc_set_update_addr
    ldx #31
    jsr vdc_read_reg
    cmp #SC_SPACE
    beq !+
    jmp test_fail
!:  lda #$08
    ldy #$00
    jsr vdc_set_update_addr
    ldx #31
    jsr vdc_read_reg
    cmp #VDC_YELLOW
    beq !+
    jmp test_fail
!:  lda #$0f
    ldy #$cf
    jsr vdc_set_update_addr
    ldx #31
    jsr vdc_read_reg
    cmp #VDC_YELLOW
    beq !+
    jmp test_fail
!:  // Sentinels untouched (zero overshoot past byte 1999)
    lda #$07
    ldy #$d0
    jsr vdc_set_update_addr
    ldx #31
    jsr vdc_read_reg
    cmp #$a5
    beq !+
    jmp test_fail
!:  lda #$0f
    ldy #$d0
    jsr vdc_set_update_addr
    ldx #31
    jsr vdc_read_reg
    cmp #$5a
    beq !+
    jmp test_fail
!:  lda #>RVSD_SCRATCH_CHAR
    ldy #<RVSD_SCRATCH_CHAR
    jsr vdc_set_update_addr
    ldx #31
    jsr vdc_read_reg
    cmp #$3c
    beq !+
    jmp test_fail
!:  rts

// P7: screen_clear_row clears exact 80 columns after Copy mode and preserves
// row-1 col 79 and row+1 col 0.
test_p7_screen_clear_row_after_copy_mode:
    // Sentinel at (row 4, col 79)
    lda screen_row_hi + 4
    pha
    lda screen_row_lo + 4
    clc
    adc #79
    tay
    pla
    adc #0
    jsr vdc_set_update_addr
    lda #$5a
    jsr vdc_write_data
    lda color_row_hi + 4
    pha
    lda color_row_lo + 4
    clc
    adc #79
    tay
    pla
    adc #0
    jsr vdc_set_update_addr
    lda #VDC_GREEN
    jsr vdc_write_data

    // Sentinel at (row 6, col 0)
    lda screen_row_hi + 6
    ldy screen_row_lo + 6
    jsr vdc_set_update_addr
    lda #$59
    jsr vdc_write_data
    lda color_row_hi + 6
    ldy color_row_lo + 6
    jsr vdc_set_update_addr
    lda #VDC_GREEN
    jsr vdc_write_data

    // Dirty target row 5 cols 0 & 79
    lda screen_row_hi + 5
    ldy screen_row_lo + 5
    jsr vdc_set_update_addr
    lda #$58
    jsr vdc_write_data
    lda screen_row_hi + 5
    pha
    lda screen_row_lo + 5
    clc
    adc #79
    tay
    pla
    adc #0
    jsr vdc_set_update_addr
    lda #$58
    jsr vdc_write_data

    lda #$80
    ldx #24
    jsr vdc_write_reg

    lda #COL_CYAN
    sta zp_text_color
    lda #5
    jsr screen_clear_row

    // Row 5 cols 0 & 79 cleared
    lda screen_row_hi + 5
    ldy screen_row_lo + 5
    jsr vdc_set_update_addr
    ldx #31
    jsr vdc_read_reg
    cmp #SC_SPACE
    beq !+
    jmp test_fail
!:  lda color_row_hi + 5
    pha
    lda color_row_lo + 5
    clc
    adc #79
    tay
    pla
    adc #0
    jsr vdc_set_update_addr
    ldx #31
    jsr vdc_read_reg
    cmp #VDC_CYAN
    beq !+
    jmp test_fail
!:  // Adjacent rows untouched
    lda screen_row_hi + 4
    pha
    lda screen_row_lo + 4
    clc
    adc #79
    tay
    pla
    adc #0
    jsr vdc_set_update_addr
    ldx #31
    jsr vdc_read_reg
    cmp #$5a
    beq !+
    jmp test_fail
!:  lda color_row_hi + 6
    ldy color_row_lo + 6
    jsr vdc_set_update_addr
    ldx #31
    jsr vdc_read_reg
    cmp #VDC_GREEN
    beq !+
    jmp test_fail
!:  rts

// P9: render_local_area bursts contiguous row spans, rendering player '@',
// floor item, monster, and empty/floor tiles accurately while leaving cells
// outside the light bounding box untouched.
test_p9_render_local_area_burst:
    jsr setup_single_tile_scene
    lda #10
    sta zp_view_x
    sta old_view_x
    sta zp_view_y
    sta old_view_y
    lda #1
    sta zp_light_radius
    lda #20
    sta old_player_x
    sta old_player_y
    lda #21
    sta zp_player_x
    lda #20
    sta zp_player_y

    // Ensure old player cell (20, 20) and new player cell (21, 20) are lit floor
    ldx #20
    ldy #20
    lda #((TILE_FLOOR << 4) | FLAG_VISITED | FLAG_LIT)
    jsr map_set_tile
    ldx #21
    ldy #20
    lda #((TILE_FLOOR << 4) | FLAG_VISITED | FLAG_LIT)
    jsr map_set_tile

    // Place a floor item at (22, 20) and a visible monster at (19, 21)
    lda #1
    sta test_item_active
    sta test_item_type
    lda #$2f                // '/'
    sta it_display + 1
    lda #COL_CYAN
    sta test_item_color
    lda #22
    sta test_item_x
    lda #20
    sta test_item_y
    ldx #22
    ldy #20
    lda #((TILE_FLOOR << 4) | FLAG_VISITED | FLAG_LIT | FLAG_HAS_ITEM)
    jsr map_set_tile

    lda #1
    sta test_mon_active
    sta test_mon_type
    lda #$6f                // 'o'
    sta cr_display + 1
    lda #MF_VISIBLE
    sta test_mon_flags
    lda #COL_RED
    sta test_mon_color_vic
    lda #19
    sta test_mon_x
    lda #21
    sta test_mon_y
    ldx #19
    ldy #21
    lda #((TILE_FLOOR << 4) | FLAG_VISITED | FLAG_LIT | FLAG_OCCUPIED)
    jsr map_set_tile

    // Seed sentinel outside box at viewport rel (0, 0)
    lda screen_row_hi + VIEWPORT_Y
    pha
    lda screen_row_lo + VIEWPORT_Y
    clc
    adc #VIEWPORT_X
    tay
    pla
    adc #0
    jsr vdc_set_update_addr
    lda #$3d                // '=' sentinel
    jsr vdc_write_data
    lda color_row_hi + VIEWPORT_Y
    pha
    lda color_row_lo + VIEWPORT_Y
    clc
    adc #VIEWPORT_X
    tay
    pla
    adc #0
    jsr vdc_set_update_addr
    lda #VDC_LGREEN
    jsr vdc_write_data

    jsr render_local_area

    // Old player position (20, 20) -> rel (row=10, col=10): lit floor
    lda #10
    sta test_row_rel
    sta test_col_rel
    lda tile_screen_codes + TILE_FLOOR
    sta test_expected_char
    lda tile_vdc_colors + TILE_FLOOR
    sta test_expected_attr
    jsr assert_vdc_cell

    // New player position (21, 20) -> rel (row=10, col=11): '@' white
    lda #10
    sta test_row_rel
    lda #11
    sta test_col_rel
    lda #SC_PLAYER
    sta test_expected_char
    lda #VDC_WHITE
    sta test_expected_attr
    jsr assert_vdc_cell

    // Floor item (22, 20) -> rel (row=10, col=12): '/' cyan
    lda #10
    sta test_row_rel
    lda #12
    sta test_col_rel
    lda #$2f
    sta test_expected_char
    lda #VDC_CYAN
    sta test_expected_attr
    jsr assert_vdc_cell

    // Monster (19, 21) -> rel (row=11, col=9): 'o' red
    lda #11
    sta test_row_rel
    lda #9
    sta test_col_rel
    lda #$6f
    sta test_expected_char
    lda #VDC_RED
    sta test_expected_attr
    jsr assert_vdc_cell

    // Sentinel outside bounding box (0, 0) untouched
    lda #0
    sta test_row_rel
    sta test_col_rel
    lda #$3d
    sta test_expected_char
    lda #VDC_LGREEN
    sta test_expected_attr
    jsr assert_vdc_cell
    rts

prepare_pattern_screen:
    jsr screen_clear
    jsr seed_viewport_pattern
    rts

seed_viewport_pattern:
    lda #0
    sta test_row_rel
!row_loop:
    ldx test_row_rel
    lda screen_row_lo + VIEWPORT_Y,x
    clc
    adc #VIEWPORT_X
    tay
    lda screen_row_hi + VIEWPORT_Y,x
    adc #0
    jsr vdc_set_update_addr
    ldx #31
    jsr vdc_select_reg

    ldx test_row_rel
    lda test_row_seed,x
    sta test_expected_char
    ldy #0
!char_loop:
    jsr vdc_wait
    lda test_expected_char
    sta VDC_DATA_REG
    inc test_expected_char
    iny
    cpy #VIEWPORT_W
    bne !char_loop-

    ldx test_row_rel
    lda color_row_lo + VIEWPORT_Y,x
    clc
    adc #VIEWPORT_X
    tay
    lda color_row_hi + VIEWPORT_Y,x
    adc #0
    jsr vdc_set_update_addr
    ldx #31
    jsr vdc_select_reg

    ldx test_row_rel
    lda test_attr_seed,x
    sta test_work
    ldy #0
!attr_loop:
    jsr vdc_wait
    lda test_work
    ora #VDC_ATTR_MODE
    sta VDC_DATA_REG
    inc test_work
    lda test_work
    and #$0f
    sta test_work
    iny
    cpy #VIEWPORT_W
    bne !attr_loop-

    inc test_row_rel
    lda test_row_rel
    cmp #VIEWPORT_H
    bne !row_loop-
    rts

seed_right_strip_tiles:
    lda zp_view_x
    clc
    adc #VIEWPORT_W - 1
    sta test_abs_col
    lda #0
    sta test_row_rel
!loop:
    ldx test_row_rel
    txa
    and #$0f
    asl
    asl
    asl
    asl
    ora #FLAG_VISITED | FLAG_LIT
    sta test_work
    ldx test_abs_col
    ldy test_row_rel
    tya
    clc
    adc zp_view_y
    tay
    lda test_work
    jsr map_set_tile
    inc test_row_rel
    lda test_row_rel
    cmp #VIEWPORT_H
    bne !loop-
    rts

seed_left_strip_tiles:
    lda zp_view_x
    sta test_abs_col
    lda #0
    sta test_row_rel
!loop:
    ldx test_row_rel
    txa
    and #$0f
    asl
    asl
    asl
    asl
    ora #FLAG_VISITED | FLAG_LIT
    sta test_work
    ldx test_abs_col
    ldy test_row_rel
    tya
    clc
    adc zp_view_y
    tay
    lda test_work
    jsr map_set_tile
    inc test_row_rel
    lda test_row_rel
    cmp #VIEWPORT_H
    bne !loop-
    rts

seed_bottom_strip_tiles:
    lda zp_view_y
    clc
    adc #VIEWPORT_H - 1
    sta test_abs_row
    lda #0
    sta test_col_rel
!loop:
    ldx test_col_rel
    txa
    and #$0f
    asl
    asl
    asl
    asl
    ora #FLAG_VISITED | FLAG_LIT
    sta test_work
    ldx test_col_rel
    txa
    clc
    adc zp_view_x
    tax
    ldy test_abs_row
    lda test_work
    jsr map_set_tile
    inc test_col_rel
    lda test_col_rel
    cmp #VIEWPORT_W
    bne !loop-
    rts

seed_top_strip_tiles:
    lda zp_view_y
    sta test_abs_row
    lda #0
    sta test_col_rel
!loop:
    ldx test_col_rel
    txa
    and #$0f
    asl
    asl
    asl
    asl
    ora #FLAG_VISITED | FLAG_LIT
    sta test_work
    ldx test_col_rel
    txa
    clc
    adc zp_view_x
    tax
    ldy test_abs_row
    lda test_work
    jsr map_set_tile
    inc test_col_rel
    lda test_col_rel
    cmp #VIEWPORT_W
    bne !loop-
    rts

force_vdc_fill_mode_and_seed_char:
    lda #$07
    ldy #$ff
    jsr vdc_set_update_addr
    lda #$55
    ldx #31
    jsr vdc_write_reg
    lda #$00
    ldx #24
    jsr vdc_write_reg
    rts

expect_seed_cell:
    sty test_work
    lda test_row_seed,x
    clc
    adc test_work
    sta test_expected_char

    lda test_attr_seed,x
    clc
    adc test_work
    and #$0f
    ora #VDC_ATTR_MODE
    sta test_expected_attr
    rts

expect_tile_index:
    txa
    and #$0f
    tax
    lda tile_screen_codes,x
    sta test_expected_char
    lda tile_vdc_colors,x
    sta test_expected_attr
    rts

assert_vdc_cell:
    jsr read_vdc_char
    cmp test_expected_char
    beq !char_ok+
    jmp test_fail
!char_ok:
    jsr read_vdc_attr
    cmp test_expected_attr
    beq !attr_ok+
    jmp test_fail
!attr_ok:
    rts

read_vdc_char:
    lda test_row_rel
    clc
    adc #VIEWPORT_Y
    tax
    lda screen_row_lo,x
    clc
    adc #VIEWPORT_X
    adc test_col_rel
    tay
    lda screen_row_hi,x
    adc #0
    jsr vdc_set_update_addr
    ldx #31
    jsr vdc_read_reg
    rts

read_vdc_attr:
    lda test_row_rel
    clc
    adc #VIEWPORT_Y
    tax
    lda color_row_lo,x
    clc
    adc #VIEWPORT_X
    adc test_col_rel
    tay
    lda color_row_hi,x
    adc #0
    jsr vdc_set_update_addr
    ldx #31
    jsr vdc_read_reg
    rts

test_fail:
    jmp test_fail

test_pass:
    jmp test_pass
