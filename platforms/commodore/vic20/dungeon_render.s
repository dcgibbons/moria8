#importonce
// dungeon_render.s — VIC-20 Monochrome 38x18 Viewport Renderer
//
// Segments:
//   vic_viewport_update_rt lives in VicRuntime (Bank 5 SRAM).
//   All tile evaluation, viewport/local rendering, and unrolled 4x8 bitmap blitting
//   execute in VicBlk3Monster (Bank 4 SRAM, $6000-$7FFF), batching BLK5 Bank 20 (MAP_BASE)
//   and Flash Bank 0 (scanline-major 4x8 fonts) via VicLowTramp switchers.
//
// Hardware Color RAM ($9400-$94EF) is initialized once to White ($01) in screen.s.

.segment VicRuntime

vic_viewport_update_rt:
    lda zp_player_dlvl
    bne !dungeon_bounds+

    // Town uses a fixed 66x22 logical map
    lda zp_player_x
    sec
    sbc #VIEWPORT_W / 2             // 19
    bcs !tvx_not_neg+
    lda #0
    beq !tvx_store+
!tvx_not_neg:
    cmp #TOWN_MAP_COLS - VIEWPORT_W
    bcc !tvx_store+
    lda #TOWN_MAP_COLS - VIEWPORT_W
!tvx_store:
    sta zp_view_x

    lda zp_player_y
    sec
    sbc #VIEWPORT_H / 2             // 9
    bcs !tvy_not_neg+
    lda #0
    beq !tvy_store+
!tvy_not_neg:
    cmp #TOWN_MAP_ROWS - VIEWPORT_H
    bcc !tvy_store+
    lda #TOWN_MAP_ROWS - VIEWPORT_H
!tvy_store:
    sta zp_view_y
    rts

!dungeon_bounds:
    lda zp_player_x
    sec
    sbc #VIEWPORT_W / 2
    bcs !vx_not_neg+
    lda #0
    beq !vx_store+
!vx_not_neg:
    cmp #MAP_COLS - VIEWPORT_W
    bcc !vx_store+
    lda #MAP_COLS - VIEWPORT_W
!vx_store:
    sta zp_view_x

    lda zp_player_y
    sec
    sbc #VIEWPORT_H / 2
    bcs !vy_not_neg+
    lda #0
    beq !vy_store+
!vy_not_neg:
    cmp #MAP_ROWS - VIEWPORT_H
    bcc !vy_store+
    lda #MAP_ROWS - VIEWPORT_H
!vy_store:
    sta zp_view_y
    rts

#if !VIC20_P3DCR
// Row-based 4x8 blitter + viewport/local renderer in VicBlk3Monster (UltiMem).
// On Penultimate+3dcr, dungeon_render.s is placed in VicRuntime (0 ms in Bank 0).
.segment VicBlk3Monster
#else
.segment VicRuntime
#endif

.const VIC_PAIR_DIRTY_BUF   = VIC_BOUNCE_BUF_BASE + $28 // 20 B ($0F28-$0F3B)

#if VIC20_P3DCR
// Hybrid Mode: enter native 24x24 full-color 8x8 character mode when transitioning out of
// bitmap modals into gameplay rendering (also keeps SCREEN_RAM shadow synced).
vic_enter_native_mode:
    bit vic_native_mode
    bmi !venm_done+
    jsr vic_screen_clear_native
!venm_done:
    rts

// ============================================================
// vic_eval_tile_cached — Evaluate tile byte in A at (vic_eval_x, vic_eval_y)
// Output: vic_eval_char (screen code), vic_eval_color (VIC-20 0..7)
// ============================================================
vic_eval_tile_cached:
    sta zp_tile_tmp
    and #FLAG_VISITED
    bne !vet_visited+

    // Unvisited: only visible/detected monster or player may appear
    lda #SC_SPACE
    sta vic_eval_char
    lda #1
    sta vic_eval_color
    lda zp_tile_tmp
    and #FLAG_OCCUPIED
    beq !vet_unvis_player+
    jmp !vet_monster+
!vet_unvis_player:
    jmp !vet_player+

!vet_visited:
    lda zp_tile_tmp
    lsr
    lsr
    lsr
    lsr
    tax                             // X = tile type (0..15)
    stx vet_tile_type

    // Wall types 1..6 without FLAG_LIT render as '#' corridor rock
    cpx #7
    bcs !vet_normal+
    cpx #1
    bcc !vet_normal+
    lda zp_tile_tmp
    and #FLAG_LIT
    bne !vet_normal+
    lda #$23                        // '#'
    sta vic_eval_char
    lda #1                          // Lit white or overridden to Blue if outside light radius
    sta vic_eval_color
    bne !vet_tile_set+

!vet_normal:
    lda tile_screen_codes,x
    sta vic_eval_char
    lda tile_colors,x
    and #$0f
    tay
    lda vic_c64_to_vic20_col,y
    cpx #0                          // Floor '.' -> Cyan (3) when lit
    bne !vet_chk_litw+
    lda #3
    bne !vet_setcol+
!vet_chk_litw:
    cpx #7
    bcc !vet_litw+
    cpx #15                         // Secret door
    beq !vet_litw+
    cpx #9                          // Doors (7,8) -> Yellow (7)
    bcs !vet_setcol+
    lda #7
    bne !vet_setcol+
!vet_litw:
    lda #1                          // Lit wall -> crisp White (1)
!vet_setcol:
    sta vic_eval_color

!vet_tile_set:
    // Town store door number override ('1'..'8')
    lda zp_player_dlvl
    bne !vet_no_store+
    cpx #7                          // TILE_DOOR_OPEN
    bne !vet_no_store+
    ldx #0
!vet_store_chk:
    lda store_door_x,x
    cmp vic_eval_x
    bne !vet_store_nxt+
    lda store_door_y,x
    cmp vic_eval_y
    bne !vet_store_nxt+
    txa
    clc
    adc #$31
    sta vic_eval_char
    lda #7                          // Yellow store door
    sta vic_eval_color
    bne !vet_no_store+
!vet_store_nxt:
    inx
    cpx #STORE_COUNT
    bne !vet_store_chk-
!vet_no_store:

    // Lighting / radius check: FLAG_LIT or Chebyshev distance <= zp_light_radius
    lda zp_tile_tmp
    and #FLAG_LIT
    bne !vet_vis_ok+

    lda vic_eval_x
    sec
    sbc zp_player_x
    bcs !vet_dx_pos+
    eor #$ff
    clc
    adc #1
!vet_dx_pos:
    sta vet_dim_dx

    lda vic_eval_y
    sec
    sbc zp_player_y
    bcs !vet_dy_pos+
    eor #$ff
    clc
    adc #1
!vet_dy_pos:
    cmp vet_dim_dx
    bcs !vet_use_dy+
    lda vet_dim_dx
!vet_use_dy:
    cmp zp_light_radius
    beq !vet_vis_ok+
    bcc !vet_vis_ok+

    // Unlit remembered terrain: floor '.' becomes space, walls/features tint dark Blue (6).
    lda vet_tile_type
    bne !vet_dim_feat+
    lda #SC_SPACE
    sta vic_eval_char
!vet_dim_feat:
    lda #6
    sta vic_eval_color
    bne !vet_no_glyph+

!vet_vis_ok:
    // Item check
    lda zp_tile_tmp
    and #FLAG_HAS_ITEM
    beq !vet_no_item+
    ldy vic_eval_y
    lda vic_eval_x
    jsr floor_item_find_at
    bcc !vet_no_item+
    jsr floor_item_page_x           // Sets item_cur_page, A = slot_lo
    pha
    tax
    jsr item_get_display_char
    sta vic_eval_char
    pla
    jsr item_get_color_a
    and #$0f
    tax
    lda vic_c64_to_vic20_col,x
    sta vic_eval_color
    jsr floor_item_page_restore
!vet_no_item:
    lda rv_row_has_glyph
    beq !vet_no_glyph+
    ldy vic_eval_y
    lda vic_eval_x
    jsr glyph_find_at
    bcc !vet_no_glyph+
    lda #SC_GLYPH
    sta vic_eval_char
    lda #4                          // Purple glyph
    sta vic_eval_color
!vet_no_glyph:

!vet_monster:
    lda zp_tile_tmp
    and #FLAG_OCCUPIED
    beq !vet_player+
    ldy vic_eval_y
    lda vic_eval_x
    jsr monster_find_at
    bcc !vet_player+
    jsr monster_get_ptr
    ldy #MX_FLAGS
    lda (zp_ptr0),y
    and #(MF_VISIBLE | MF_DETECTED)
    beq !vet_player+
    ldy #MX_TYPE
    lda (zp_ptr0),y
    tax
    lda cr_display,x
    sta vic_eval_char
    lda cr_color,x
    and #$0f
    tax
    lda vic_c64_to_vic20_col,x
    sta vic_eval_color

!vet_player:
    lda vic_eval_x
    cmp zp_player_x
    bne !vet_done+
    lda vic_eval_y
    cmp zp_player_y
    bne !vet_done+
    lda #SC_PLAYER
    sta vic_eval_char
    lda #1                          // White '@'
    sta vic_eval_color
!vet_done:
    rts

vic_eval_x:     .byte 0
vic_eval_y:     .byte 0
vic_eval_char:  .byte 0
vic_eval_color: .byte 1
vet_dim_dx:     .byte 0
vet_tile_type:  .byte 0
rv_srow:           .byte 0
rv_row_has_player: .byte 0
rv_row_special:    .byte 0

// ============================================================
// vic_render_viewport_rt — Native 24x18 Full-Color Viewport Renderer (P3DCR)
// ============================================================
vic_render_viewport_rt:
    php
    sei
    jsr vic_enter_native_mode

    lda glyph_active
    ora glyph_active + 1
    ora glyph_active + 2
    ora glyph_active + 3
    sta rv_row_has_glyph

    lda #0
    sta zp_render_y
!rv_row_loop:
    jsr hal_sound_update
    lda zp_view_y
    clc
    adc zp_render_y
    sta vic_eval_y

    cmp zp_player_y
    beq !rv_is_py+
    lda #0
    .byte $2c
!rv_is_py:
    lda #1
    sta rv_row_has_player
    ora rv_row_has_glyph
    sta rv_row_special

    // Row-batched Bank 2 MAP_BASE copy: 24 tiles -> VIC_BOUNCE_BUF_BASE + 0..23
    ldx vic_eval_y
    clc
    lda map_row_lo,x
    adc zp_view_x
    sta zp_ptr0
    lda map_row_hi,x
    adc #0
    sta zp_ptr0_hi
    jsr p3_read_map_row

    lda zp_render_y
    clc
    adc #VIEWPORT_Y
    sta rv_srow
    tax
    lda screen_row_lo,x
    sta zp_screen_lo
    lda screen_row_hi,x
    sta zp_screen_hi
    txa
    jsr vic_nat_row_ptr

    ldy #0
!rv_col_loop:
    lda VIC_BOUNCE_BUF_BASE,y
    bne !rv_not_zero+
    lda rv_row_has_player
    bne !rv_slow_zero+
    ldx #SC_SPACE
    lda #1
    jsr vic_native_write_cell
    jmp !rv_next_col+

!rv_not_zero:
    cmp #(FLAG_VISITED | FLAG_LIT)
    bne !rv_other_tile+
    lda rv_row_special
    bne !rv_slow_litfloor+
    ldx #$2e                        // '.'
    lda #3                          // Cyan lit floor
    jsr vic_native_write_cell
    jmp !rv_next_col+

!rv_other_tile:
    tax
    and #$0f
    cmp #(FLAG_VISITED | FLAG_LIT)
    bne !rv_need_slow+
    lda rv_row_special
    bne !rv_need_slow+
    txa
    lsr
    lsr
    lsr
    lsr
    tax                             // X = tile type 1..15
    cpx #7
    bne !rv_fast_lit+
    lda zp_player_dlvl
    beq !rv_need_slow+
!rv_fast_lit:
    lda tile_screen_codes,x
    sta vic_eval_char
    cpx #7
    bcc !rv_fl_w+
    cpx #15
    beq !rv_fl_w+
    cpx #9
    bcs !rv_fl_tbl+
    lda #7                          // Yellow door
    bne !rv_fl_wr+
!rv_fl_w:
    lda #1                          // White wall
    bne !rv_fl_wr+
!rv_fl_tbl:
    lda tile_colors,x
    and #$0f
    tax
    lda vic_c64_to_vic20_col,x
!rv_fl_wr:
    ldx vic_eval_char
    jsr vic_native_write_cell
    jmp !rv_next_col+

!rv_slow_litfloor:
    lda #(FLAG_VISITED | FLAG_LIT)
    bne !rv_got_tile+
!rv_slow_zero:
    lda #0
    beq !rv_got_tile+
!rv_need_slow:
    lda VIC_BOUNCE_BUF_BASE,y
!rv_got_tile:
    sty zp_render_x
    pha
    tya
    clc
    adc zp_view_x
    sta vic_eval_x
    pla
    jsr vic_eval_tile_cached
    lda rv_srow
    jsr vic_nat_row_ptr             // Restore zp_vol_0/1 in case floor_item AuxRead touched it
    ldy zp_render_x
    ldx vic_eval_char
    lda vic_eval_color
    jsr vic_native_write_cell

!rv_next_col:
    iny
    cpy #VIEWPORT_W
    bcs !+
    jmp !rv_col_loop-
!:

    inc zp_render_y
    lda zp_render_y
    cmp #VIEWPORT_H
    beq !rv_rows_done+
    jmp !rv_row_loop-

!rv_rows_done:
    lda #0
    sta vis_room_revealed
    plp
    rts

// ============================================================
// vic_eval_at_blk5_20 — Helper: read MAP_BASE[x,y] & eval
// ============================================================
vic_eval_at_blk5_20:
    ldx vic_eval_y
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy vic_eval_x
    jsr mmu_safe_map_read_ptr0
    jmp vic_eval_tile_cached

// ============================================================
// render_single_tile — Incremental native redraw at (zp_temp0=x, zp_temp1=y)
// ============================================================
vic_render_single_tile_rt:
    bit vic_native_mode
    bmi !rst_nat+
    rts
!rst_nat:
    lda zp_ptr0
    pha
    lda zp_ptr0_hi
    pha
    lda zp_temp0
    pha
    lda zp_temp1
    pha

    lda zp_temp0
    sec
    sbc zp_view_x
    cmp #VIEWPORT_W
    bcs !rst_exit+
    clc
    adc #VIEWPORT_X
    sta rst_scol

    lda zp_temp1
    sec
    sbc zp_view_y
    cmp #VIEWPORT_H
    bcs !rst_exit+
    clc
    adc #VIEWPORT_Y
    sta rst_srow

    php
    sei
    lda glyph_active
    ora glyph_active + 1
    ora glyph_active + 2
    ora glyph_active + 3
    sta rv_row_has_glyph

    lda zp_temp0
    sta vic_eval_x
    lda zp_temp1
    sta vic_eval_y
    jsr vic_eval_at_blk5_20

    ldx rst_srow
    lda screen_row_lo,x
    sta zp_screen_lo
    lda screen_row_hi,x
    sta zp_screen_hi
    txa
    jsr vic_nat_row_ptr
    ldy rst_scol
    ldx vic_eval_char
    lda vic_eval_color
    jsr vic_native_write_cell
    plp

!rst_exit:
    pla
    sta zp_temp1
    pla
    sta zp_temp0
    pla
    sta zp_ptr0_hi
    pla
    sta zp_ptr0
    rts

rst_scol: .byte 0
rst_srow: .byte 0

// ============================================================
// render_local_area — Incremental native redraw around old/new player
// ============================================================
vic_render_local_area_rt:
    bit vic_native_mode
    bmi !rla_nat+
    jmp vic_render_viewport_rt
!rla_nat:
    lda old_player_x
    cmp zp_player_x
    bcc !rla_ox+
    lda zp_player_x
!rla_ox:
    sec
    sbc zp_light_radius
    bcs !rla_mx1+
    lda #0
    beq !rla_mx2+
!rla_mx1:
    sec
    sbc #1
    bcs !rla_mx2+
    lda #0
!rla_mx2:
    cmp zp_view_x
    bcs !rla_mx3+
    lda zp_view_x
!rla_mx3:
    sta rla_min_x

    lda old_player_x
    cmp zp_player_x
    bcs !rla_ox2+
    lda zp_player_x
!rla_ox2:
    clc
    adc zp_light_radius
    clc
    adc #1
    sta rla_max_x
    lda zp_view_x
    clc
    adc #VIEWPORT_W - 1
    cmp rla_max_x
    bcs !rla_mx4+
    sta rla_max_x
!rla_mx4:
    lda rla_max_x
    cmp #MAP_COLS
    bcc !rla_mx5+
    lda #MAP_COLS - 1
    sta rla_max_x
!rla_mx5:
    cmp rla_min_x
    bcs !rla_x_valid+
    rts
!rla_x_valid:

    lda old_player_y
    cmp zp_player_y
    bcc !rla_oy+
    lda zp_player_y
!rla_oy:
    sec
    sbc zp_light_radius
    bcs !rla_my1+
    lda #0
    beq !rla_my2+
!rla_my1:
    sec
    sbc #1
    bcs !rla_my2+
    lda #0
!rla_my2:
    cmp zp_view_y
    bcs !rla_my3+
    lda zp_view_y
!rla_my3:
    sta rla_min_y

    lda old_player_y
    cmp zp_player_y
    bcs !rla_oy2+
    lda zp_player_y
!rla_oy2:
    clc
    adc zp_light_radius
    clc
    adc #1
    sta rla_max_y
    lda zp_view_y
    clc
    adc #VIEWPORT_H - 1
    cmp rla_max_y
    bcs !rla_my4+
    sta rla_max_y
!rla_my4:
    lda rla_max_y
    cmp #MAP_ROWS
    bcc !rla_my5+
    lda #MAP_ROWS - 1
    sta rla_max_y
!rla_my5:
    cmp rla_min_y
    bcs !rla_y_valid+
    rts
!rla_y_valid:

    php
    sei
    lda glyph_active
    ora glyph_active + 1
    ora glyph_active + 2
    ora glyph_active + 3
    sta rv_row_has_glyph

    lda rla_min_y
    sta rla_cur_y
!rla_p1_row:
    lda rla_cur_y
    sta vic_eval_y
    sec
    sbc zp_view_y
    clc
    adc #VIEWPORT_Y
    sta rst_srow
    tax
    lda screen_row_lo,x
    sta zp_screen_lo
    lda screen_row_hi,x
    sta zp_screen_hi

    lda rla_min_x
    sta rla_cur_x
!rla_p1_col:
    lda rla_cur_x
    sta vic_eval_x
    jsr vic_eval_at_blk5_20

    lda rst_srow
    jsr vic_nat_row_ptr             // Restore zp_vol_0/1
    lda rla_cur_x
    sec
    sbc zp_view_x
    clc
    adc #VIEWPORT_X
    tay
    ldx vic_eval_char
    lda vic_eval_color
    jsr vic_native_write_cell

    lda rla_cur_x
    cmp rla_max_x
    beq !rla_p1_row_next+
    inc rla_cur_x
    bne !rla_p1_col-
!rla_p1_row_next:
    lda rla_cur_y
    cmp rla_max_y
    beq !rla_done+
    inc rla_cur_y
    bne !rla_p1_row-

!rla_done:
    plp
    rts

rla_min_x:        .byte 0
rla_max_x:        .byte 0
rla_min_y:        .byte 0
rla_max_y:        .byte 0
rla_cur_x:        .byte 0
rla_cur_y:        .byte 0
rv_row_has_glyph: .byte 0

// ============================================================
// vic_native_status_draw — Compact 24-col colored bottom HUD (Rows 21-23)
// ============================================================
.label hal_status_draw_native = vic_native_status_draw
vic_native_status_draw:
    bit vic_native_mode
    bmi !vnsd_go+
    rts
!vnsd_go:
    lda zp_ui_dirty
    and #$7e
    sta zp_ui_dirty
    lda zp_cursor_row
    pha
    lda zp_cursor_col
    pha
    lda zp_text_color
    pha

    lda #INPUT_ROW
    jsr hal_screen_clear_row

    // Row 21: LV:<lvl> DL:<dl> AU:<gold> [tag]
    lda #STATUS_ROW
    jsr hal_screen_clear_row
    lda #STATUS_ROW
    sta zp_cursor_row
    lda #0
    sta zp_cursor_col
    lda #COL_WHITE
    sta zp_text_color
    lda #<status_lv_str
    ldy #>status_lv_str
    jsr screen_put_string_ay
    lda zp_player_lvl
    jsr screen_put_decimal
    lda #6
    sta zp_cursor_col
    lda #<status_dl_str
    ldy #>status_dl_str
    jsr screen_put_string_ay
    lda zp_player_dlvl
    jsr screen_put_decimal
    lda #12
    sta zp_cursor_col
    lda #COL_YELLOW
    sta zp_text_color
    lda #<status_au_str
    ldy #>status_au_str
    jsr screen_put_string_ay
    lda player_data + PL_GOLD_0
    sta zp_temp0
    lda player_data + PL_GOLD_1
    sta zp_temp1
    lda player_data + PL_GOLD_2
    sta nf_value_2
    jsr screen_put_decimal_u24

    // Optional 3-char state tag at cols 21..23 if cursor didn't pass col 20
    lda zp_cursor_col
    cmp #21
    bcs !vnsd_row22+
    lda #21
    sta zp_cursor_col
    ldx zp_hunger_state
    beq !vnsd_chk_psn+
    lda #COL_RED
    cpx #HUNGER_HUNGRY
    bne !vnsd_hcol+
    lda #COL_YELLOW
!vnsd_hcol:
    sta zp_text_color
    lda vnsd_hng_lo - 1,x
    ldy vnsd_hng_hi - 1,x
    jmp !vnsd_put_tag+
!vnsd_chk_psn:
    lda zp_eff_poison
    beq !vnsd_chk_mode+
    lda #COL_RED
    sta zp_text_color
    lda #<vnsd_psn_str
    ldy #>vnsd_psn_str
    jmp !vnsd_put_tag+
!vnsd_chk_mode:
    lda player_data + PL_FLAGS
    and #(PLF_SEARCHING | PLF_RESTING)
    beq !vnsd_row22+
    ldx #<vnsd_srh_str
    ldy #>vnsd_srh_str
    and #PLF_SEARCHING
    bne !vnsd_mput+
    ldx #<vnsd_rst_str
    ldy #>vnsd_rst_str
!vnsd_mput:
    lda #COL_YELLOW
    sta zp_text_color
    txa
!vnsd_put_tag:
    jsr screen_put_string_ay

!vnsd_row22:
    // Row 22: S<st> I<in> W<wi> D<dx> C<co> H<ch> at cols 0,4,8,12,16,20
    lda #STATUS_ROW + 1
    jsr hal_screen_clear_row
    lda #STATUS_ROW + 1
    sta zp_cursor_row
    ldx #0
!vnsd_stat_lp:
    stx rla_cur_x                   // screen_put_decimal clobbers X
    lda vnsd_stat_cols,x
    sta zp_cursor_col
    lda #COL_CYAN
    sta zp_text_color
    lda vnsd_stat_ch,x
    jsr hal_screen_put_char
    lda #COL_WHITE
    sta zp_text_color
    ldx rla_cur_x
    lda zp_player_str,x
    cmp #19
    bcc !vnsd_st_ok+
    lda #18
!vnsd_st_ok:
    jsr screen_put_decimal
    ldx rla_cur_x
    inx
    cpx #6
    bcc !vnsd_stat_lp-

    // Row 23: H:<hp>/<mhp> M:<mp>/<mmp> A:<ac>
    lda #STATUS_ROW + 2
    jsr hal_screen_clear_row
    lda #STATUS_ROW + 2
    sta zp_cursor_row
    lda #0
    sta zp_cursor_col
    // Pick HP color: Green if hp >= mhp/2, Yellow if hp >= mhp/4, else Red
    lda zp_player_mhp_hi
    lsr
    sta zp_temp1
    lda zp_player_mhp_lo
    ror
    sta zp_temp0
    lda zp_player_hp_lo
    cmp zp_temp0
    lda zp_player_hp_hi
    sbc zp_temp1
    bcs !vnsd_hp_grn+
    lsr zp_temp1
    ror zp_temp0
    lda zp_player_hp_lo
    cmp zp_temp0
    lda zp_player_hp_hi
    sbc zp_temp1
    bcs !vnsd_hp_yel+
!vnsd_hp_red:
    lda #COL_RED
    .byte $2c
!vnsd_hp_yel:
    lda #COL_YELLOW
    .byte $2c
!vnsd_hp_grn:
    lda #COL_GREEN
    sta zp_text_color
    lda #<vnsd_hp_str
    ldy #>vnsd_hp_str
    jsr screen_put_string_ay
    lda zp_player_hp_lo
    sta zp_temp0
    lda zp_player_hp_hi
    sta zp_temp1
    jsr screen_put_decimal_16
    lda #$2f                        // '/'
    jsr hal_screen_put_char
    lda zp_player_mhp_lo
    sta zp_temp0
    lda zp_player_mhp_hi
    sta zp_temp1
    jsr screen_put_decimal_16

    lda #COL_CYAN
    sta zp_text_color
    lda #<vnsd_mp_str
    ldy #>vnsd_mp_str
    jsr screen_put_string_ay
    lda zp_player_mp
    jsr screen_put_decimal
    lda zp_cursor_col
    cmp #16
    bcs !vnsd_ac+
    lda #$2f
    jsr hal_screen_put_char
    lda zp_player_mmp
    jsr screen_put_decimal

!vnsd_ac:
    lda #COL_WHITE
    sta zp_text_color
    ldx #<vnsd_ac_str
    ldy #>vnsd_ac_str
    lda zp_cursor_col
    cmp #19
    bcc !vnsd_ac_sp+
    inx
    bne !vnsd_ac_sp+
    iny
!vnsd_ac_sp:
    txa
    jsr screen_put_string_ay
    lda zp_player_ac
    jsr screen_put_decimal

    pla
    sta zp_text_color
    pla
    sta zp_cursor_col
    pla
    sta zp_cursor_row
    rts

.encoding "screencode_mixed"
vnsd_stat_cols: .byte 0, 4, 8, 12, 16, 20
vnsd_stat_ch:   .text "SIWDCH"
vnsd_hp_str:    .text "H:" ; .byte 0
vnsd_mp_str:    .text " M:" ; .byte 0
vnsd_ac_str:    .text " A:" ; .byte 0
vnsd_psn_str:   .text "Psn" ; .byte 0
vnsd_srh_str:   .text "Srh" ; .byte 0
vnsd_rst_str:   .text "Rst" ; .byte 0
vnsd_hng_str:   .text "Hng" ; .byte 0
vnsd_wk_str:    .text "Wk " ; .byte 0
vnsd_fnt_str:   .text "Fnt" ; .byte 0
vnsd_hng_lo:    .byte <vnsd_hng_str, <vnsd_wk_str, <vnsd_fnt_str
vnsd_hng_hi:    .byte >vnsd_hng_str, >vnsd_wk_str, >vnsd_fnt_str

.assert "Viewport width (P3 native)", VIEWPORT_W, 24
.assert "Viewport height", VIEWPORT_H, 18

#else
// ============================================================
// vic_eval_tile_cached — Evaluate tile byte in A at (vic_eval_x, vic_eval_y)
// Input:  A = tile byte from MAP_BASE, vic_eval_x, vic_eval_y, rv_row_has_glyph
// Output: vic_eval_char
// ============================================================
vic_eval_tile_cached:
    sta zp_tile_tmp
    and #FLAG_VISITED
    bne !vet_visited+

    // Unvisited: only visible/detected monster or player may appear
    lda #SC_SPACE
    sta vic_eval_char
    lda zp_tile_tmp
    and #FLAG_OCCUPIED
    beq !vet_unvis_player+
    jmp !vet_monster+
!vet_unvis_player:
    jmp !vet_player+

!vet_visited:
    lda zp_tile_tmp
    lsr
    lsr
    lsr
    lsr
    tax                             // X = tile type (0..15)
    stx vet_tile_type

    // Wall types 1..6 without FLAG_LIT render as '#' corridor rock
    cpx #7
    bcs !vet_normal+
    cpx #1
    bcc !vet_normal+
    lda zp_tile_tmp
    and #FLAG_LIT
    bne !vet_normal+
    lda #$23                        // '#'
    sta vic_eval_char
    bne !vet_tile_set+

!vet_normal:
    lda tile_screen_codes,x
    sta vic_eval_char

!vet_tile_set:
    // Town store door number override ('1'..'8')
    lda zp_player_dlvl
    bne !vet_no_store+
    cpx #7                          // TILE_DOOR_OPEN
    bne !vet_no_store+
    ldx #0
!vet_store_chk:
    lda store_door_x,x
    cmp vic_eval_x
    bne !vet_store_nxt+
    lda store_door_y,x
    cmp vic_eval_y
    bne !vet_store_nxt+
    txa
    clc
    adc #$31
    sta vic_eval_char
    bne !vet_no_store+
!vet_store_nxt:
    inx
    cpx #STORE_COUNT
    bne !vet_store_chk-
!vet_no_store:

    // Dimming check: FLAG_LIT or Chebyshev distance <= zp_light_radius
    lda zp_tile_tmp
    and #FLAG_LIT
    bne !vet_vis_ok+

    lda vic_eval_x
    sec
    sbc zp_player_x
    bcs !vet_dx_pos+
    eor #$ff
    clc
    adc #1
!vet_dx_pos:
    sta vet_dim_dx

    lda vic_eval_y
    sec
    sbc zp_player_y
    bcs !vet_dy_pos+
    eor #$ff
    clc
    adc #1
!vet_dy_pos:
    cmp vet_dim_dx
    bcs !vet_use_dy+
    lda vet_dim_dx
!vet_use_dy:
    cmp zp_light_radius
    beq !vet_vis_ok+
    bcc !vet_vis_ok+

    // Monochrome LOS differentiation: remembered floor '.' ($2E) outside
    // light radius renders as space ' ' ($20); structural walls/doors/stairs stay.
    lda vet_tile_type
    bne !vet_no_glyph+
    lda #SC_SPACE
    sta vic_eval_char
    bne !vet_no_glyph+

!vet_vis_ok:
    // Item check
    lda zp_tile_tmp
    and #FLAG_HAS_ITEM
    beq !vet_no_item+
    ldy vic_eval_y
    lda vic_eval_x
    jsr floor_item_find_at
    bcc !vet_no_item+
    jsr floor_item_page_x
    tax
    jsr item_get_display_char
    sta vic_eval_char
    jsr floor_item_page_restore
!vet_no_item:
    lda rv_row_has_glyph
    beq !vet_no_glyph+
    ldy vic_eval_y
    lda vic_eval_x
    jsr glyph_find_at
    bcc !vet_no_glyph+
    lda #SC_GLYPH
    sta vic_eval_char
!vet_no_glyph:

!vet_monster:
    lda zp_tile_tmp
    and #FLAG_OCCUPIED
    beq !vet_player+
    ldy vic_eval_y
    lda vic_eval_x
    jsr monster_find_at
    bcc !vet_player+
    jsr monster_get_ptr
    ldy #MX_FLAGS
    lda (zp_ptr0),y
    and #(MF_VISIBLE | MF_DETECTED)
    beq !vet_player+
    ldy #MX_TYPE
    lda (zp_ptr0),y
    tax
    lda cr_display,x
    sta vic_eval_char

!vet_player:
    lda vic_eval_x
    cmp zp_player_x
    bne !vet_done+
    lda vic_eval_y
    cmp zp_player_y
    bne !vet_done+
    lda #SC_PLAYER
    sta vic_eval_char
!vet_done:
    rts

vic_eval_x:     .byte 0
vic_eval_y:     .byte 0
vic_eval_char:  .byte 0
vet_dim_dx:     .byte 0
vet_tile_type:  .byte 0

// ============================================================
// vic_vp_blit_pair_fast — Unrolled scanline-major pair blit (Flash Bank 0 MUST be mapped)
// Input:  vbf_cell_col (0..19), zp_vol_6/7 = row bitmap base, zp_screen_lo/hi = SCREEN_RAM row
// Clobbers: A, X, Y, zp_vol_0, zp_vol_1
// ============================================================
vic_vp_blit_pair_fast:
    lda vbf_cell_col
    asl
    tay
    lda (zp_screen_lo),y
    bpl !vbf_l_ok+
    jmp !vbf_inv_l+
!vbf_l_ok:
    sta vbf_left_ch
    iny
    lda (zp_screen_lo),y
    bpl !vbf_r_ok+
    jmp !vbf_inv_r+
!vbf_r_ok:

    // --- Pure non-inverse fast path (99%+ of dungeon/town pairs; no eor #$00) ---
    sta zp_vol_0                    // zp_vol_0 = right glyph (0..127)
    ldx vbf_cell_col
    clc
    lda zp_vol_6
    adc cell_col_off_lo,x
    sta zp_vol_1
    lda zp_vol_7
    adc cell_col_off_hi,x
    cmp vbf_prev_nhi
    beq !vbf_nhi_ok+
    sta vbf_prev_nhi
    sta vbf_n0 + 2
    sta vbf_n1 + 2
    sta vbf_n2 + 2
    sta vbf_n3 + 2
    sta vbf_n4 + 2
    sta vbf_n5 + 2
    sta vbf_n6 + 2
    sta vbf_n7 + 2
!vbf_nhi_ok:
    ldx zp_vol_1
    stx vbf_n0 + 1
    inx
    stx vbf_n1 + 1
    inx
    stx vbf_n2 + 1
    inx
    stx vbf_n3 + 1
    inx
    stx vbf_n4 + 1
    inx
    stx vbf_n5 + 1
    inx
    stx vbf_n6 + 1
    inx
    stx vbf_n7 + 1
    ldx vbf_left_ch
    ldy zp_vol_0

    lda VIC_FONT_LEFT_BASE + 0 * 128,x
    ora VIC_FONT_RIGHT_BASE + 0 * 128,y
vbf_n0: sta $1100
    lda VIC_FONT_LEFT_BASE + 1 * 128,x
    ora VIC_FONT_RIGHT_BASE + 1 * 128,y
vbf_n1: sta $1101
    lda VIC_FONT_LEFT_BASE + 2 * 128,x
    ora VIC_FONT_RIGHT_BASE + 2 * 128,y
vbf_n2: sta $1102
    lda VIC_FONT_LEFT_BASE + 3 * 128,x
    ora VIC_FONT_RIGHT_BASE + 3 * 128,y
vbf_n3: sta $1103
    lda VIC_FONT_LEFT_BASE + 4 * 128,x
    ora VIC_FONT_RIGHT_BASE + 4 * 128,y
vbf_n4: sta $1104
    lda VIC_FONT_LEFT_BASE + 5 * 128,x
    ora VIC_FONT_RIGHT_BASE + 5 * 128,y
vbf_n5: sta $1105
    lda VIC_FONT_LEFT_BASE + 6 * 128,x
    ora VIC_FONT_RIGHT_BASE + 6 * 128,y
vbf_n6: sta $1106
    lda VIC_FONT_LEFT_BASE + 7 * 128,x
    ora VIC_FONT_RIGHT_BASE + 7 * 128,y
vbf_n7: sta $1107
    rts

!vbf_inv_l:
    and #$7f
    sta vbf_left_ch
    lda #$f0
    sta vic_blit_inv_mask
    iny
    lda (zp_screen_lo),y
    bpl !vbf_inv_go+
    and #$7f
    tax
    lda vic_blit_inv_mask
    ora #$0f
    sta vic_blit_inv_mask
    txa
    bpl !vbf_inv_go+                // Unconditional ($00..$7f)

!vbf_inv_r:
    and #$7f
    ldx #$0f
    stx vic_blit_inv_mask

!vbf_inv_go:
    sta zp_vol_0                    // zp_vol_0 = right glyph (0..127)
    ldx vbf_cell_col
    clc
    lda zp_vol_6
    adc cell_col_off_lo,x
    sta zp_vol_1
    lda zp_vol_7
    adc cell_col_off_hi,x
    cmp vbf_prev_ihi
    beq !vbf_ihi_ok+
    sta vbf_prev_ihi
    sta vbf_s0 + 2
    sta vbf_s1 + 2
    sta vbf_s2 + 2
    sta vbf_s3 + 2
    sta vbf_s4 + 2
    sta vbf_s5 + 2
    sta vbf_s6 + 2
    sta vbf_s7 + 2
!vbf_ihi_ok:
    ldx zp_vol_1
    stx vbf_s0 + 1
    inx
    stx vbf_s1 + 1
    inx
    stx vbf_s2 + 1
    inx
    stx vbf_s3 + 1
    inx
    stx vbf_s4 + 1
    inx
    stx vbf_s5 + 1
    inx
    stx vbf_s6 + 1
    inx
    stx vbf_s7 + 1

    lda vic_blit_inv_mask
    cmp vbf_prev_inv
    beq !vbf_exec+
    sta vbf_prev_inv
    sta vbf_e0 + 1
    sta vbf_e1 + 1
    sta vbf_e2 + 1
    sta vbf_e3 + 1
    sta vbf_e4 + 1
    sta vbf_e5 + 1
    sta vbf_e6 + 1
    sta vbf_e7 + 1
!vbf_exec:
    ldx vbf_left_ch                 // X = left glyph (0..127)
    ldy zp_vol_0                    // Y = right glyph (0..127)
    lda VIC_FONT_LEFT_BASE + 0 * 128,x
    ora VIC_FONT_RIGHT_BASE + 0 * 128,y
vbf_e0: eor #$00
vbf_s0: sta $1100
    lda VIC_FONT_LEFT_BASE + 1 * 128,x
    ora VIC_FONT_RIGHT_BASE + 1 * 128,y
vbf_e1: eor #$00
vbf_s1: sta $1101
    lda VIC_FONT_LEFT_BASE + 2 * 128,x
    ora VIC_FONT_RIGHT_BASE + 2 * 128,y
vbf_e2: eor #$00
vbf_s2: sta $1102
    lda VIC_FONT_LEFT_BASE + 3 * 128,x
    ora VIC_FONT_RIGHT_BASE + 3 * 128,y
vbf_e3: eor #$00
vbf_s3: sta $1103
    lda VIC_FONT_LEFT_BASE + 4 * 128,x
    ora VIC_FONT_RIGHT_BASE + 4 * 128,y
vbf_e4: eor #$00
vbf_s4: sta $1104
    lda VIC_FONT_LEFT_BASE + 5 * 128,x
    ora VIC_FONT_RIGHT_BASE + 5 * 128,y
vbf_e5: eor #$00
vbf_s5: sta $1105
    lda VIC_FONT_LEFT_BASE + 6 * 128,x
    ora VIC_FONT_RIGHT_BASE + 6 * 128,y
vbf_e6: eor #$00
vbf_s6: sta $1106
    lda VIC_FONT_LEFT_BASE + 7 * 128,x
    ora VIC_FONT_RIGHT_BASE + 7 * 128,y
vbf_e7: eor #$00
vbf_s7: sta $1107
    rts

vbf_cell_col: .byte 0
vbf_left_ch:  .byte 0
vbf_prev_inv: .byte 0
vbf_prev_nhi: .byte 0
vbf_prev_ihi: .byte 0

// ============================================================
// render_viewport — Row-batched 38x18 monochrome dirty-pair blit
// ============================================================
vic_render_viewport_rt:
    php
    sei
    lda vic_blk5_cfg
    pha
    lda vic_blk5_bank
    pha

    lda glyph_active
    ora glyph_active + 1
    ora glyph_active + 2
    ora glyph_active + 3
    sta rv_row_has_glyph

    lda #0
    sta zp_render_y
!rv_row_loop:
    // Map Y = zp_view_y + zp_render_y
    lda zp_view_y
    clc
    adc zp_render_y
    sta vic_eval_y

    // Precompute per-row flag: 1 iff vic_eval_y == zp_player_y
    cmp zp_player_y
    beq !rv_is_py+
    lda #0
    .byte $2c
!rv_is_py:
    lda #1
    sta rv_row_has_player
    ora rv_row_has_glyph
    sta rv_row_special

    // Row-batched Bank 20 copy: 38 map tiles -> VIC_BOUNCE_BUF_BASE + 1..38 ($0F01-$0F26)
    // Offset +1 lets column loop use Y=1..38 directly with zero page crossing!
    lda #VIC_BANK_AUXDATA
    jsr vic_set_sram_bank
    ldx vic_eval_y
    clc
    lda map_row_lo,x
    adc zp_view_x
    sta zp_ptr0
    lda map_row_hi,x
    adc #0
    sta zp_ptr0_hi
    ldy #VIEWPORT_W - 1
!rv_copy_map:
    lda (zp_ptr0),y
    sta VIC_BOUNCE_BUF_BASE + 1,y
    dey
    bpl !rv_copy_map-

    // Initialize dirty-pair flags for all 20 pairs on this row
    ldx #19
    lda #0
    sta rv_row_dirty
!rv_clr_dirty:
    sta VIC_PAIR_DIRTY_BUF,x
    dex
    bpl !rv_clr_dirty-

    // Shadow row base pointer for srow = zp_render_y + VIEWPORT_Y
    lda zp_render_y
    clc
    adc #VIEWPORT_Y
    sta rv_srow
    tax
    lda screen_row_lo,x
    sta zp_screen_lo
    lda screen_row_hi,x
    sta zp_screen_hi
    lda bmp_row_lo,x
    sta zp_vol_6
    lda bmp_row_hi,x
    sta zp_vol_7

    // Clear border cols 0 and 39 in shadow RAM, marking dirty pair if changed
    ldy #0
    lda (zp_screen_lo),y
    cmp #SC_SPACE
    beq !rv_b0_ok+
    lda #SC_SPACE
    sta (zp_screen_lo),y
    lda #1
    sta VIC_PAIR_DIRTY_BUF
    sta rv_row_dirty
!rv_b0_ok:
    ldy #39
    lda (zp_screen_lo),y
    cmp #SC_SPACE
    beq !rv_b39_ok+
    lda #SC_SPACE
    sta (zp_screen_lo),y
    lda #1
    sta VIC_PAIR_DIRTY_BUF + 19
    sta rv_row_dirty
!rv_b39_ok:

    ldy #1                          // Y = screen column 1..38 (map col = Y - 1)
!rv_col_loop:
    lda VIC_BOUNCE_BUF_BASE,y
    bne !rv_not_zero+

    // Fast unvisited void path (tile == 0)
    lda rv_row_has_player
    beq !rv_zero_fast+
    jmp !rv_need_slow_a0+
!rv_zero_fast:
    lda #SC_SPACE
    cmp (zp_screen_lo),y
    beq !rv_next_col+
    sta (zp_screen_lo),y
    tya
    lsr
    tax
    lda #1
    sta VIC_PAIR_DIRTY_BUF,x
    sta rv_row_dirty
    bne !rv_next_col+

!rv_not_zero:
    cmp #(FLAG_VISITED | FLAG_LIT)
    bne !rv_other_tile+

    // Fast plain lit floor path (tile == $0C)
    lda rv_row_special
    beq !rv_litfloor_fast+
    jmp !rv_need_slow_ac+
!rv_litfloor_fast:
    lda #$2e                        // '.'
    cmp (zp_screen_lo),y
    beq !rv_next_col+
    sta (zp_screen_lo),y
    tya
    lsr
    tax
    lda #1
    sta VIC_PAIR_DIRTY_BUF,x
    sta rv_row_dirty

!rv_next_col:
    iny
    cpy #VIEWPORT_W + 1
    bcc !rv_col_loop-
    jmp !rv_blit_row+

!rv_other_tile:
    tax
    and #$0f
    cmp #(FLAG_VISITED | FLAG_LIT)
    bne !rv_need_slow+
    lda rv_row_special
    bne !rv_need_slow+
    txa
    lsr
    lsr
    lsr
    lsr
    tax                             // X = tile type (1..15)
    cpx #7                          // TILE_DOOR_OPEN in Town?
    bne !rv_fast_lit+
    lda zp_player_dlvl
    beq !rv_need_slow+
!rv_fast_lit:
    lda tile_screen_codes,x
    sta vic_eval_char
    jmp !rv_flit_char+

!rv_need_slow_ac:
    lda #(FLAG_VISITED | FLAG_LIT)
    bne !rv_slow_eval+
!rv_need_slow_a0:
    lda #0
    beq !rv_slow_eval+
!rv_need_slow:
    lda VIC_BOUNCE_BUF_BASE,y
!rv_slow_eval:
    sty zp_render_x
    pha
    tya
    clc
    adc zp_view_x
    sec
    sbc #1
    sta vic_eval_x
    pla
    jsr vic_eval_tile_cached
    ldy zp_render_x
!rv_flit_char:
    lda vic_eval_char
    cmp (zp_screen_lo),y
    beq !rv_done_col+
    sta (zp_screen_lo),y
    tya
    lsr
    tax
    lda #1
    sta VIC_PAIR_DIRTY_BUF,x
    sta rv_row_dirty
!rv_done_col:
    jmp !rv_next_col-

!rv_blit_row:
    lda rv_row_dirty
    beq !rv_skip_blit+
    // Row-batched Flash Bank 0 blit across dirty pairs 19..0
    lda #VIC_BANK_BOOT
    jsr vic_set_flash_bank
    lda #19
    sta vbf_cell_col
!rv_blit_loop:
    ldx vbf_cell_col
    lda VIC_PAIR_DIRTY_BUF,x
    beq !rv_blit_next+
    jsr vic_vp_blit_pair_fast
!rv_blit_next:
    dec vbf_cell_col
    bpl !rv_blit_loop-
!rv_skip_blit:

    inc zp_render_y
    lda zp_render_y
    cmp #VIEWPORT_H
    beq !rv_rows_done+
    jmp !rv_row_loop-

!rv_rows_done:
    lda #0
    sta vis_room_revealed

    pla
    tay
    pla
    tax
    jsr vic_restore_blk5_xy
    plp
    rts

rv_srow:           .byte 0
rv_row_has_player: .byte 0
rv_row_special:    .byte 0
rv_row_dirty:      .byte 0

// ============================================================
// vic_eval_at_blk5_20 — Helper: read MAP_BASE[x,y] with Bank 20 mapped & eval
// ============================================================
vic_eval_at_blk5_20:
    ldx vic_eval_y
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy vic_eval_x
    lda (zp_ptr0),y
    jmp vic_eval_tile_cached

// ============================================================
// render_single_tile — Incremental redraw at (zp_temp0=map_x, zp_temp1=map_y)
// Preserves: zp_temp0, zp_temp1, zp_ptr0, zp_ptr0_hi
// ============================================================
vic_render_single_tile_rt:
    lda zp_ptr0
    pha
    lda zp_ptr0_hi
    pha
    lda zp_temp0
    pha
    lda zp_temp1
    pha

    lda zp_temp0
    sec
    sbc zp_view_x
    cmp #VIEWPORT_W
    bcc !rst_x_ok+
    jmp !rst_exit+
!rst_x_ok:
    clc
    adc #VIEWPORT_X
    sta rst_scol                    // Screen col (1..38)

    lda zp_temp1
    sec
    sbc zp_view_y
    cmp #VIEWPORT_H
    bcc !rst_y_ok+
    jmp !rst_exit+
!rst_y_ok:
    clc
    adc #VIEWPORT_Y
    sta rst_srow                    // Screen row (2..19)

    php
    sei
    lda vic_blk5_cfg
    pha
    lda vic_blk5_bank
    pha

    lda glyph_active
    ora glyph_active + 1
    ora glyph_active + 2
    ora glyph_active + 3
    sta rv_row_has_glyph

    lda #VIC_BANK_AUXDATA
    jsr vic_set_sram_bank

    lda zp_temp0
    sta vic_eval_x
    lda zp_temp1
    sta vic_eval_y
    jsr vic_eval_at_blk5_20

    // Write screen shadow
    ldx rst_srow
    lda screen_row_lo,x
    sta zp_screen_lo
    lda screen_row_hi,x
    sta zp_screen_hi
    ldy rst_scol
    lda vic_eval_char
    sta (zp_screen_lo),y

    // Blit touched pair once
    lda #VIC_BANK_BOOT
    jsr vic_set_flash_bank
    ldx rst_srow
    lda bmp_row_lo,x
    sta zp_vol_6
    lda bmp_row_hi,x
    sta zp_vol_7
    lda rst_scol
    lsr
    sta vbf_cell_col
    jsr vic_vp_blit_pair_fast

    pla
    tay
    pla
    tax
    jsr vic_restore_blk5_xy
    plp

!rst_exit:
    pla
    sta zp_temp1
    pla
    sta zp_temp0
    pla
    sta zp_ptr0_hi
    pla
    sta zp_ptr0
    rts

rst_scol:         .byte 0
rst_srow:         .byte 0

// ============================================================
// render_local_area — Batched local redraw around old and new player positions
// 2 passes under single BLK5 Bank 20 -> Bank 0 switch pair
// ============================================================
vic_render_local_area_rt:
    // Compute clamped map X span [rla_min_x .. rla_max_x]
    lda old_player_x
    cmp zp_player_x
    bcc !rla_ox+
    lda zp_player_x
!rla_ox:
    sec
    sbc zp_light_radius
    bcs !rla_mx1+
    lda #0
    beq !rla_mx2+
!rla_mx1:
    sec
    sbc #1
    bcs !rla_mx2+
    lda #0
!rla_mx2:
    cmp zp_view_x
    bcs !rla_mx3+
    lda zp_view_x
!rla_mx3:
    sta rla_min_x

    lda old_player_x
    cmp zp_player_x
    bcs !rla_ox2+
    lda zp_player_x
!rla_ox2:
    clc
    adc zp_light_radius
    clc
    adc #1
    sta rla_max_x
    lda zp_view_x
    clc
    adc #VIEWPORT_W - 1
    cmp rla_max_x
    bcs !rla_mx4+
    sta rla_max_x
!rla_mx4:
    lda rla_max_x
    cmp #MAP_COLS
    bcc !rla_mx5+
    lda #MAP_COLS - 1
    sta rla_max_x
!rla_mx5:
    cmp rla_min_x
    bcs !rla_x_valid+
    rts
!rla_x_valid:

    // Compute clamped map Y span [rla_min_y .. rla_max_y]
    lda old_player_y
    cmp zp_player_y
    bcc !rla_oy+
    lda zp_player_y
!rla_oy:
    sec
    sbc zp_light_radius
    bcs !rla_my1+
    lda #0
    beq !rla_my2+
!rla_my1:
    sec
    sbc #1
    bcs !rla_my2+
    lda #0
!rla_my2:
    cmp zp_view_y
    bcs !rla_my3+
    lda zp_view_y
!rla_my3:
    sta rla_min_y

    lda old_player_y
    cmp zp_player_y
    bcs !rla_oy2+
    lda zp_player_y
!rla_oy2:
    clc
    adc zp_light_radius
    clc
    adc #1
    sta rla_max_y
    lda zp_view_y
    clc
    adc #VIEWPORT_H - 1
    cmp rla_max_y
    bcs !rla_my4+
    sta rla_max_y
!rla_my4:
    lda rla_max_y
    cmp #MAP_ROWS
    bcc !rla_my5+
    lda #MAP_ROWS - 1
    sta rla_max_y
!rla_my5:
    cmp rla_min_y
    bcs !rla_y_valid+
    rts
!rla_y_valid:

    // Compute inclusive screen row range [rla_srow_lo..rla_srow_hi] and cell col range [rla_cc_lo..rla_cc_hi]
    lda rla_min_y
    sec
    sbc zp_view_y
    clc
    adc #VIEWPORT_Y
    sta rla_srow_lo
    lda rla_max_y
    sec
    sbc zp_view_y
    clc
    adc #VIEWPORT_Y
    sta rla_srow_hi

    lda rla_min_x
    sec
    sbc zp_view_x
    clc
    adc #VIEWPORT_X
    lsr
    sta rla_cc_lo
    lda rla_max_x
    sec
    sbc zp_view_x
    clc
    adc #VIEWPORT_X
    lsr
    sta rla_cc_hi

    php
    sei
    lda vic_blk5_cfg
    pha
    lda vic_blk5_bank
    pha

    lda glyph_active
    ora glyph_active + 1
    ora glyph_active + 2
    ora glyph_active + 3
    sta rv_row_has_glyph

!rla_pass1:
    // Pass 1: Evaluate box once under Bank 20 into SCREEN_RAM
    lda #VIC_BANK_AUXDATA
    jsr vic_set_sram_bank

    lda rla_min_y
    sta rla_cur_y
!rla_p1_row:
    lda rla_cur_y
    sta vic_eval_y
    sec
    sbc zp_view_y
    clc
    adc #VIEWPORT_Y
    tax
    lda screen_row_lo,x
    sta zp_screen_lo
    lda screen_row_hi,x
    sta zp_screen_hi

    lda rla_min_x
    sta rla_cur_x
!rla_p1_col:
    lda rla_cur_x
    sta vic_eval_x
    jsr vic_eval_at_blk5_20

    lda rla_cur_x
    sec
    sbc zp_view_x
    clc
    adc #VIEWPORT_X
    tay
    lda vic_eval_char
    sta (zp_screen_lo),y

    lda rla_cur_x
    cmp rla_max_x
    beq !rla_p1_row_next+
    inc rla_cur_x
    bne !rla_p1_col-
!rla_p1_row_next:
    lda rla_cur_y
    cmp rla_max_y
    beq !rla_pass2+
    inc rla_cur_y
    bne !rla_p1_row-

!rla_pass2:
    // Pass 2: Switch to Flash Bank 0 ONCE and blit every marked pair once
    lda #VIC_BANK_BOOT
    jsr vic_set_flash_bank

    lda rla_srow_lo
    sta rst_srow
!rla_p3_row:
    ldx rst_srow
    lda screen_row_lo,x
    sta zp_screen_lo
    lda screen_row_hi,x
    sta zp_screen_hi
    lda bmp_row_lo,x
    sta zp_vol_6
    lda bmp_row_hi,x
    sta zp_vol_7

    lda rla_cc_lo
    sta vbf_cell_col
!rla_p3_col:
    jsr vic_vp_blit_pair_fast
    lda vbf_cell_col
    cmp rla_cc_hi
    beq !rla_p3_row_next+
    inc vbf_cell_col
    bne !rla_p3_col-
!rla_p3_row_next:
    lda rst_srow
    cmp rla_srow_hi
    beq !rla_done+
    inc rst_srow
    bne !rla_p3_row-

!rla_done:
    pla
    tay
    pla
    tax
    jsr vic_restore_blk5_xy
    plp
    rts

rla_min_x:       .byte 0
rla_max_x:       .byte 0
rla_min_y:       .byte 0
rla_max_y:       .byte 0
rla_cur_x:       .byte 0
rla_cur_y:       .byte 0
rla_srow_lo:     .byte 0
rla_srow_hi:     .byte 0
rla_cc_lo:       .byte 0
rla_cc_hi:       .byte 0
rv_row_has_glyph: .byte 0

.assert "Viewport width", VIEWPORT_W, 38
.assert "Viewport height", VIEWPORT_H, 18
#endif
