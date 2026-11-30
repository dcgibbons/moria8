#importonce
// dungeon_render_vdc.s — VDC viewport rendering (C128 80-column)
//
// Reads the map and draws a 78x19 viewport via VDC register writes.
// The viewport is centered on the player position, clamped to map edges.
// Screen layout: viewport at rows 2-20, columns 1-78.
//
// Row-batch VDC writes: for each viewport row, screen codes are streamed
// via VDC auto-increment, then attribute bytes are buffered and streamed
// in a second pass. This minimizes VDC address-set overhead.

// ============================================================
// Subroutines
// ============================================================

// Scroll deadband: viewport only recenters when player nears edges.
// This avoids full-redraw-on-every-step behavior on the VDC path.
.const VIEW_SCROLL_MARGIN_X = 12
.const VIEW_SCROLL_MARGIN_Y = 4

// C128 VDC row staging uses the documented Bank 0 scratch span instead of
// RuntimeLowData, which must stay below FLOOR_ITEM_BASE.
.label row_char_buf = $0500
.label row_attr_buf = row_char_buf + VIEWPORT_W
.label rv_row_occ   = row_attr_buf + VIEWPORT_W
.label rv_row_scratch_end = rv_row_occ + VIEWPORT_W

// VDC-internal scratch lines for the overlap-safe right-shift block copy.
// VDC RAM: chars $0000-$07CF, attrs $0800-$0FCF, scratch $1000-$10FF, ITEM.CAT $1100+.
.const RVSD_SCRATCH_CHAR = $1000
.const RVSD_SCRATCH_ATTR = $1080
.assert "VDC scratch lines clear of attribute RAM", RVSD_SCRATCH_CHAR >= VDC_ATTRIB_BASE + SCREEN_COLS * SCREEN_ROWS, true
.assert "VDC scratch lines stay below $1100 ITEM.CAT span", RVSD_SCRATCH_ATTR + VIEWPORT_W <= $1100, true

// viewport_update — Center viewport on player, clamp to map edges
// Updates zp_view_x, zp_view_y
// Preserves: nothing
viewport_update:
    // Horizontal deadband:
    // keep player in [view_x+M, view_x+VIEWPORT_W-1-M]
    lda zp_view_x
    clc
    adc #VIEW_SCROLL_MARGIN_X
    cmp zp_player_x
    bcc !vx_check_right+
    beq !vx_check_right+
    // Player crossed left deadband edge.
    lda zp_player_x
    sec
    sbc #VIEW_SCROLL_MARGIN_X
    bcs !vx_store_left+
    lda #0
!vx_store_left:
    sta zp_view_x
    jmp !vy_update+

!vx_check_right:
    lda zp_view_x
    clc
    adc #VIEWPORT_W - 1 - VIEW_SCROLL_MARGIN_X
    cmp zp_player_x
    bcs !vy_update+             // Inside deadband.

    // Player crossed right deadband edge.
    lda zp_player_x
    sec
    sbc #VIEWPORT_W - 1 - VIEW_SCROLL_MARGIN_X
    cmp #MAP_COLS - VIEWPORT_W
    bcc !vx_store_right+
    lda #MAP_COLS - VIEWPORT_W
!vx_store_right:
    sta zp_view_x

!vy_update:
    // Vertical deadband:
    // keep player in [view_y+M, view_y+VIEWPORT_H-1-M]
    lda zp_view_y
    clc
    adc #VIEW_SCROLL_MARGIN_Y
    cmp zp_player_y
    bcc !vy_check_bottom+
    beq !vy_check_bottom+
    // Player crossed top deadband edge.
    lda zp_player_y
    sec
    sbc #VIEW_SCROLL_MARGIN_Y
    bcs !vy_store_top+
    lda #0
!vy_store_top:
    sta zp_view_y
    rts

!vy_check_bottom:
    lda zp_view_y
    clc
    adc #VIEWPORT_H - 1 - VIEW_SCROLL_MARGIN_Y
    cmp zp_player_y
    bcs !vy_done+               // Inside deadband.

    // Player crossed bottom deadband edge.
    lda zp_player_y
    sec
    sbc #VIEWPORT_H - 1 - VIEW_SCROLL_MARGIN_Y
    cmp #MAP_ROWS - VIEWPORT_H
    bcc !vy_store_bottom+
    lda #MAP_ROWS - VIEWPORT_H
!vy_store_bottom:
    sta zp_view_y
!vy_done:
    rts

game_loop_update_visibility_preserve_reveal:
    jsr update_visibility
    lda vis_force_redraw_pending
    beq !done+
    lsr vis_force_redraw_pending
    sta vis_room_revealed
!done:
    rts

// render_viewport — Draw the 78x19 viewport to VDC screen
// For each row: stream screen codes via VDC auto-increment,
// buffer translated colors, then stream attributes.
// Preserves: nothing
render_viewport:
    // Defensive: keep VDC attribute mode/default colors stable even if
    // external ROM paths touched VDC mode registers.
    jsr c128_vdc_reassert_mode

    jsr rv_cache_player_vx

    lda #0
    sta zp_render_y         // Screen row counter (0-18)

!row_loop:
    jsr rv_render_row
    // Next row
    inc zp_render_y
    lda zp_render_y
    cmp #VIEWPORT_H
    bne !row_loop-
    rts

// rv_cache_player_vx — Cache viewport-relative player X. The player is
// guaranteed inside the viewport, so the hot per-tile path only compares
// columns. Clobbers: A.
rv_cache_player_vx:
    lda zp_player_x
    sec
    sbc zp_view_x
    sta rv_mon_x
    rts

// rv_render_row — Render viewport row zp_render_y (map row zp_view_y +
// zp_render_y) into the row buffers and burst it to the VDC.
// Shared by render_viewport and the scroll-delta exposed-strip redraw so
// both paths converge on identical output by construction.
// Preserves: nothing
rv_render_row:
    // Compute map row = view_y + render_y
    lda zp_view_y
    clc
    adc zp_render_y
    sta rv_row_map_y
    tax                     // X = map row

    // Pre-compute |dy| = abs(map_y - player_y) for this row (Opt 4: per-row dimming early-exit)
    txa                     // A = map_y
    sec
    sbc zp_player_y
    bcs !rv_row_dy_pos+
    eor #$ff
    clc
    adc #1
!rv_row_dy_pos:
    sta rv_row_dy           // rv_row_dy = abs(map_y - player_y) for this row

    // Get map row address, pre-slid by view_x (Opt 3: col_loop uses ldy zp_render_x directly)
    lda map_row_lo,x
    clc
    adc zp_view_x           // Pre-add view_x: ptr = row_base + view_x
    sta zp_ptr0
    lda map_row_hi,x
    adc #0
    sta zp_ptr0_hi

    // Copy the map row via the MMU helper so we stay in Bank 0 code space
    lda #MMU_COPY_MAP_ROW_LEN
    jsr mmu_common_copy_map_row

    // Item population owns the row cache reset; the map occupied bit is the
    // cheap row-level gate while shared monster flags remain render authority.
    jsr rv_populate_row_items
    lda #0
    ldx #0
!rv_occ_scan:
    ora SCREEN_RAM,x
    inx
    cpx #VIEWPORT_W
    bne !rv_occ_scan-
    and #FLAG_OCCUPIED
    beq !rv_occ_done+
    jsr rv_populate_row_monsters
!rv_occ_done:

    // Get VDC screen/attribute row addresses
    lda zp_render_y
    clc
    adc #VIEWPORT_Y         // +2
    tax
    lda screen_row_lo,x
    sta zp_screen_lo
    lda screen_row_hi,x
    sta zp_screen_hi
    lda color_row_lo,x
    sta zp_color_lo
    lda color_row_hi,x
    sta zp_color_hi

    lda #0
    sta rst_row_tmp
    lda rv_row_map_y
    cmp zp_player_y
    bne !rv_player_row_done+
    inc rst_row_tmp
!rv_player_row_done:

    // Inner loop: 38 columns
    lda #0
    sta zp_render_x         // Screen column counter (0-37)

!col_loop:
    ldy zp_render_x
    lda SCREEN_RAM,y
    sta zp_tile_tmp

    // Check if visited (bit 2)
    and #FLAG_VISITED
    bne !rv_visited+

    // Not visited — only a live visible/detected monster may render.
    ldy zp_render_x
    lda rv_row_occ,y
    beq !rv_detect_blank+
    bpl !rv_detect_render+
!rv_detect_blank:
    jmp !draw_blank+
!rv_detect_render:
    // Detected monster on unvisited tile — blank background, then normal item/monster overlay.
    lda #$20
    sta zp_temp0
    lda #VDC_BLACK
    sta zp_temp1
    jmp !rv_live_monster+
!rv_visited:

    // Extract tile type (bits 7-4 → index 0-15)
    lda zp_tile_tmp
    lsr
    lsr
    lsr
    lsr
    tax                     // X = tile type index

    // Wall types 1-6 without FLAG_LIT = corridor rock → render as '#'
    // Room walls have FLAG_LIT from DUNGEON_FLAGS; corridor rock does not.
    cpx #7
    bcs !rv_normal+         // Type >= 7, not a wall
    cpx #1
    bcc !rv_normal+         // Type 0 = floor, not a wall
    lda zp_tile_tmp
    and #FLAG_LIT
    bne !rv_normal+         // Lit = room wall, use box-drawing
    // Corridor rock
    lda #$23                // '#' screen code
    sta zp_temp0
    lda #VDC_LGREY          // Pre-translated VDC color (Opt 2)
    sta zp_temp1
    bne !rv_tile_set+
!rv_normal:
    // Look up screen code and pre-translated VDC color directly.
    lda tile_screen_codes,x
    sta zp_temp0
    lda tile_vdc_colors,x
    sta zp_temp1
!rv_tile_set:

    // Store door number override (town only, open door tiles only)
    // Rendered as part of the tile so items/monsters/player take priority.
    lda zp_player_dlvl
    bne !rv_no_store+
    cpx #7                      // TILE_DOOR_OPEN type index
    bne !rv_no_store+
    lda zp_view_x
    clc
    adc zp_render_x
    sta rsd_col
    lda zp_view_y
    clc
    adc zp_render_y
    sta rsd_save_x
    ldx #0
!rv_store_chk:
    lda store_door_x,x
    cmp rsd_col
    bne !rv_store_nxt+
    lda store_door_y,x
    cmp rsd_save_x
    bne !rv_store_nxt+
    txa
    clc
    adc #$31                    // '1'-'6' screen code
    sta zp_temp0
    lda #VDC_YELLOW             // Pre-translated VDC color (Opt 2)
    sta zp_temp1
    bne !rv_no_store+
!rv_store_nxt:
    inx
    cpx #STORE_COUNT
    bne !rv_store_chk-
!rv_no_store:

    // --- Dimming check: remembered but not currently visible → dark grey ---
    // Lit dungeon room tiles remain bright as remembered terrain; the monster
    // overlay gate below decides whether they are current sight.
    lda zp_tile_tmp
    and #FLAG_LIT
    bne !rv_vis_ok+
!rv_not_lit:

    // Not lit — use pre-computed rv_row_dy for row-level early exit (Opt 4)
    lda rv_row_dy
    cmp zp_light_radius
    beq !rv_check_dx+           // |dy| == radius: still need |dx| check
    bcc !rv_check_dx+           // |dy| < radius: still need |dx| check
    // |dy| > light_radius: entire tile guaranteed outside torch range
    lda #VDC_DGREY              // Pre-translated VDC dark grey (Opt 2)
    sta zp_temp1
    jmp !rv_dimmed+

!rv_check_dx:
    // |dy| <= light_radius: check |dx| = abs(map_x - player_x)
    lda zp_view_x
    clc
    adc zp_render_x
    sec
    sbc zp_player_x
    bcs !rv_dx_pos+
    eor #$ff
    clc
    adc #1
!rv_dx_pos:
    // A = |dx|; find max(|dx|, rv_row_dy) = Chebyshev distance
    cmp rv_row_dy
    bcs !rv_use_dx+             // |dx| >= |dy|: A already holds max
    lda rv_row_dy               // |dy| > |dx|: use pre-computed |dy|
!rv_use_dx:
    cmp zp_light_radius
    beq !rv_live_radius+        // Exactly at radius → visible
    bcc !rv_live_radius+        // Within radius → visible

    // Outside light radius → dimmed (remembered tile)
    lda #VDC_DGREY              // Pre-translated VDC dark grey (Opt 2)
    sta zp_temp1
!rv_dimmed:
    lda zp_tile_tmp
    ora #FLAG_OCCUPIED          // Reuse existing no-glyph gate after monster overlay.
    sta zp_tile_tmp
    jmp !rv_no_item+

!rv_live_radius:
!rv_vis_ok:
    // Item check (visible tiles only)
    lda zp_tile_tmp
    and #FLAG_HAS_ITEM
    beq !rv_no_item+
    ldy zp_render_x
    lda rv_row_occ,y
    bpl !rv_no_item+
    and #%00111111
    sec
    sbc #$01
    tax                             // X = slot index
    jsr floor_item_page_x          // A = item id, item_cur_page = its page
    tax
    jsr item_get_display_char
    sta zp_temp0
    txa
    jsr item_get_floor_color        // A = VIC color (identification-aware)
    jsr floor_item_page_restore
    tax
    lda vic_to_vdc_color,x          // Translate to VDC RGBI (Opt 2: inline)
    sta zp_temp1
!rv_no_item:

!rv_live_monster:
    // Monster check: row cache contains only shared visible/detected monsters.
    ldy zp_render_x
    lda rv_row_occ,y
    beq !rv_no_monster+
    bmi !rv_no_monster+
    and #%00111111
    sec
    sbc #$01
    tax                         // X = monster slot index
    jsr monster_get_ptr
    ldy #MX_TYPE
    lda (zp_ptr0),y
    tax
    lda cr_display,x
    sta zp_temp0
    jsr monster_get_threat_color
    tax
    lda vic_to_vdc_color,x      // Translate to VDC RGBI (Opt 2: inline)
    sta zp_temp1

rv_no_monster:
!rv_no_monster:
    lda zp_tile_tmp
    and #FLAG_OCCUPIED
    bne rv_apply_player_override_vdc
    // Skip the glyph_find_at scan when no warding glyphs exist (inline:
    // RuntimeLowData has no room for a per-row cache byte).
    lda glyph_active
    ora glyph_active+1
    ora glyph_active+2
    ora glyph_active+3
    beq rv_apply_player_override_vdc
    lda zp_render_x
    clc
    adc zp_view_x
    ldy rv_row_map_y
    jsr glyph_find_at
    bcc rv_apply_player_override_vdc
    lda #SC_GLYPH
    sta zp_temp0
rv_apply_player_override_vdc:
    // Check if this is the player position
    lda rst_row_tmp
    beq !write_tile+
    lda zp_render_x
    cmp rv_mon_x
    bne !write_tile+

    // Override with player character
    lda #SC_PLAYER          // '@'
    sta zp_temp0
    lda #VDC_WHITE          // Pre-translated VDC white (Opt 2: COL_PLAYER = COL_WHITE)
    sta zp_temp1
    bne !write_tile+
rv_draw_blank:
!draw_blank:
    lda #SC_SPACE
    sta zp_temp0
    lda #VDC_BLACK          // Pre-translated VDC black (Opt 2)
    sta zp_temp1
    bne rv_apply_player_override_vdc

!write_tile:
    // Buffer screen code and pre-translated VDC color (all paths set zp_temp1 to VDC-native)
    ldx zp_render_x
    lda zp_temp0
    sta row_char_buf,x
    lda zp_temp1            // Already VDC RGBI (Opt 2: translation moved to each color path)
    sta row_attr_buf,x

    // Next column
    inc zp_render_x
    lda zp_render_x
    cmp #VIEWPORT_W
    beq !col_done+
    jmp !col_loop-
!col_done:

    // Stream char + attr rows to VDC atomically using the shared row-span burst.
    lda #VIEWPORT_X
    ldx #VIEWPORT_W
    // Fall through into rv_stream_row_span

// rv_stream_row_span — Stream X bytes from row_char_buf/row_attr_buf to VDC row.
// Input: zp_screen_lo/hi, zp_color_lo/hi = row base; A = start col; X = count (>= 1).
// Clobbers: A, X, Y, rst_col_tmp, rst_dim_tmp
rv_stream_row_span:
    sta rst_col_tmp
    stx rst_dim_tmp
    php
    sei

    lda zp_screen_lo
    clc
    adc rst_col_tmp
    tay
    lda zp_screen_hi
    adc #0
    jsr vdc_set_update_addr
    ldx #31
    jsr vdc_select_reg
    ldy #0
!char_stream:
    bit VDC_ADDR_REG
    bpl !char_stream-
    lda row_char_buf,y
    sta VDC_DATA_REG
    iny
    cpy rst_dim_tmp
    bne !char_stream-

    lda zp_color_lo
    clc
    adc rst_col_tmp
    tay
    lda zp_color_hi
    adc #0
    jsr vdc_set_update_addr
    ldx #31
    jsr vdc_select_reg
    ldy #0
!attr_stream:
    bit VDC_ADDR_REG
    bpl !attr_stream-
    lda row_attr_buf,y
    sta VDC_DATA_REG
    iny
    cpy rst_dim_tmp
    bne !attr_stream-

    plp
    rts

// rv_load_row_ptrs — Load screen and color row base pointers for screen row X.
// Input: X = screen row index (0..SCREEN_ROWS-1). Preserves: X, Y.
rv_load_row_ptrs:
    lda screen_row_lo,x
    sta zp_screen_lo
    lda screen_row_hi,x
    sta zp_screen_hi
    lda color_row_lo,x
    sta zp_color_lo
    lda color_row_hi,x
    sta zp_color_hi
    rts

// render_viewport_scroll_delta — Fast path for 1-tile viewport scroll
// Uses VDC row/segment copy + exposed-strip redraw.
// Preconditions:
//   old_view_x/old_view_y = previous viewport
//   zp_view_x/zp_view_y   = current viewport
// Output:
//   C=1 if handled by delta path
//   C=0 if not a simple +/-1 single-axis scroll (caller should full redraw)
// Preserves: nothing
render_viewport_scroll_delta:
    jsr c128_vdc_reassert_mode
    lda vis_room_revealed
    bne !rvsd_no_fast_h+

    // Horizontal scroll candidate: dy == 0, dx == +/-1
    lda zp_view_y
    cmp old_view_y
    beq !rvsd_horiz_ok+
    jmp !rvsd_check_vertical+
!rvsd_horiz_ok:

    lda zp_view_x
    sec
    sbc old_view_x
    cmp #$01
    bne !rvsd_check_h_right+
    beq !rvsd_h_scroll_left+
!rvsd_check_h_right:
    cmp #$ff
    beq !rvsd_h_scroll_right+
!rvsd_no_fast_h:
    clc
    rts

!rvsd_h_scroll_left:
    // New viewport moved right by 1 map tile; screen shifts left by 1.
    // Copy cols [VIEWPORT_X+1 .. VIEWPORT_X+77] -> [VIEWPORT_X .. VIEWPORT_X+76]
    lda #0
    sta rvsd_row
!rvsd_hl_row_loop:
    lda rvsd_row
    clc
    adc #VIEWPORT_Y
    sta rvsd_src_row
    sta rvsd_dst_row
    lda #VIEWPORT_X + 1
    sta rvsd_src_col
    lda #VIEWPORT_X
    sta rvsd_dst_col
    lda #VIEWPORT_W - 1
    sta rvsd_copy_len
    jsr rvsd_copy_segment

    inc rvsd_row
    lda rvsd_row
    cmp #VIEWPORT_H
    bne !rvsd_hl_row_loop-

    // Redraw newly exposed rightmost map column.
    lda zp_view_x
    clc
    adc #VIEWPORT_W - 1
    jsr rvsd_h_exposed_strip
    sec
    rts

!rvsd_h_scroll_right:
    // New viewport moved left by 1 map tile; screen shifts right by 1.
    // Copy cols [VIEWPORT_X .. VIEWPORT_X+76] -> [VIEWPORT_X+1 .. VIEWPORT_X+77]
    // A forward VDC block copy smears when dst > src within an overlapping
    // segment, so each row hops through a non-overlapping VDC scratch line:
    // row -> scratch, then scratch -> row+1. Both hops are overlap-free.
    lda #0
    sta rvsd_row
!rvsd_hr_row_loop:
    lda rvsd_row
    clc
    adc #VIEWPORT_Y
    sta rvsd_src_row
    sta rvsd_dst_row
    lda #VIEWPORT_X
    sta rvsd_src_col
    lda #VIEWPORT_X + 1
    sta rvsd_dst_col
    lda #VIEWPORT_W - 1
    sta rvsd_copy_len
    jsr rvsd_copy_segment_via_scratch

    inc rvsd_row
    lda rvsd_row
    cmp #VIEWPORT_H
    bne !rvsd_hr_row_loop-

    // Redraw newly exposed leftmost map column.
    lda zp_view_x
    jsr rvsd_h_exposed_strip
    sec
    rts

// rvsd_h_exposed_strip — Redraw the newly exposed map column A after a
// horizontal shift, tile by tile (a vertical strip is not contiguous in
// VDC RAM, so no burst). Input: A = map X of the exposed column.
rvsd_h_exposed_strip:
    sta rvsd_map_x
    lda #0
    sta rvsd_row
!loop:
    lda rvsd_map_x
    sta zp_temp0
    lda zp_view_y
    clc
    adc rvsd_row
    sta zp_temp1
    jsr render_single_tile
    inc rvsd_row
    lda rvsd_row
    cmp #VIEWPORT_H
    bne !loop-
    rts

!rvsd_check_vertical:
    // Vertical scroll candidate: dx == 0, dy == +/-1
    lda zp_view_x
    cmp old_view_x
    beq !rvsd_vert_ok+
    jmp !rvsd_no_fast+
!rvsd_vert_ok:

    lda zp_view_y
    sec
    sbc old_view_y
    cmp #$01
    bne !rvsd_check_v_down+
    beq !rvsd_v_scroll_up+
!rvsd_check_v_down:
    cmp #$ff
    beq !rvsd_v_down_ok+
    jmp !rvsd_no_fast+
!rvsd_v_down_ok:
    beq !rvsd_v_scroll_down+

!rvsd_v_scroll_up:
    // New viewport moved down by 1 map tile; screen shifts up by 1 row.
    // Copy rows [VIEWPORT_Y+1 .. VIEWPORT_Y+18] -> [VIEWPORT_Y .. VIEWPORT_Y+17]
    lda #0
    sta rvsd_row
!rvsd_vu_row_loop:
    lda rvsd_row
    clc
    adc #VIEWPORT_Y + 1
    sta rvsd_src_row
    lda rvsd_row
    clc
    adc #VIEWPORT_Y
    sta rvsd_dst_row
    lda #VIEWPORT_X
    sta rvsd_src_col
    sta rvsd_dst_col
    lda #VIEWPORT_W
    sta rvsd_copy_len
    jsr rvsd_copy_segment

    inc rvsd_row
    lda rvsd_row
    cmp #VIEWPORT_H - 1
    bne !rvsd_vu_row_loop-

    // Redraw the newly exposed bottom map row through the shared row
    // renderer (burst write; identical output to a full redraw).
    lda #VIEWPORT_H - 1
    sta zp_render_y
    jsr rv_cache_player_vx
    jsr rv_render_row
    sec
    rts

!rvsd_v_scroll_down:
    // New viewport moved up by 1 map tile; screen shifts down by 1 row.
    // Copy rows [VIEWPORT_Y .. VIEWPORT_Y+17] -> [VIEWPORT_Y+1 .. VIEWPORT_Y+18]
    lda #VIEWPORT_H - 2
    sta rvsd_row
!rvsd_vd_row_loop:
    lda rvsd_row
    clc
    adc #VIEWPORT_Y
    sta rvsd_src_row
    lda rvsd_row
    clc
    adc #VIEWPORT_Y + 1
    sta rvsd_dst_row
    lda #VIEWPORT_X
    sta rvsd_src_col
    sta rvsd_dst_col
    lda #VIEWPORT_W
    sta rvsd_copy_len
    jsr rvsd_copy_segment

    lda rvsd_row
    beq !rvsd_vd_rows_done+
    dec rvsd_row
    bpl !rvsd_vd_row_loop-
!rvsd_vd_rows_done:
    // Redraw the newly exposed top map row through the shared row
    // renderer (burst write; identical output to a full redraw).
    lda #0
    sta zp_render_y
    jsr rv_cache_player_vx
    jsr rv_render_row
    sec
    rts

!rvsd_no_fast:
    clc
    rts

rv_populate_row_items:
    ldy #VIEWPORT_W - 1
    lda #0
!rv_row_occ_zero:
    sta rv_row_occ,y
    dey
    bpl !rv_row_occ_zero-
    // Skip the 42-slot floor-item scan when no floor items exist.
    lda zp_item_count
    beq rv_items_done
    ldx #0
rv_items_scan:
    cpx #MAX_FLOOR_ITEMS
    bcs rv_items_done
    lda fi_item_id,x
    cmp #FI_EMPTY
    beq rv_items_next
    lda fi_y,x
    cmp rv_row_map_y
    bne rv_items_next
    lda fi_x,x
    sec
    sbc zp_view_x
    bmi rv_items_next
    cmp #VIEWPORT_W
    bcs rv_items_next
    sta rv_row_col_idx
    txa
    clc
    adc #1
    ora #$80
    ldy rv_row_col_idx
    sta rv_row_occ,y
rv_items_next:
    inx
    bne rv_items_scan
rv_items_done:
    rts

rv_populate_row_monsters:
    ldx #0
rv_mon_scan:
    cpx #MAX_MONSTERS
    bcs rv_mon_done
    jsr monster_get_ptr
    ldy #MX_TYPE
    lda (zp_ptr0),y
    cmp #EMPTY_SLOT
    beq rv_mon_next
    ldy #MX_FLAGS
    lda (zp_ptr0),y
    and #(MF_VISIBLE | MF_DETECTED)
    beq rv_mon_next
    ldy #MX_Y
    lda (zp_ptr0),y
    cmp rv_row_map_y
    bne rv_mon_next
    ldy #MX_X
    lda (zp_ptr0),y
    sec
    sbc zp_view_x
    bmi rv_mon_next
    cmp #VIEWPORT_W
    bcs rv_mon_next
    sta rv_row_col_idx
    txa
    clc
    adc #1
    ldy rv_row_col_idx
    sta rv_row_occ,y
rv_mon_next:
    inx
    bne rv_mon_scan
rv_mon_done:
    rts

// rvsd_copy_segment — Copy one viewport segment (char+attr) via VDC block copy
// Inputs:
//   rvsd_src_row, rvsd_dst_row = absolute screen rows
//   rvsd_src_col, rvsd_dst_col = absolute screen cols
//   rvsd_copy_len              = byte count (1..78)
rvsd_copy_segment:
    php
    sei
    jsr rvsd_block_copy_chars
    jsr rvsd_block_copy_attrs
    plp
    rts

rvsd_block_copy_chars:
    jsr rvsd_compute_char_addrs
    jmp rvsd_copy_plane

rvsd_compute_char_addrs:
    ldx rvsd_src_row
    lda screen_row_lo,x
    clc
    adc rvsd_src_col
    sta rvsd_plane_src_lo
    lda screen_row_hi,x
    adc #0
    sta rvsd_plane_src_hi

    ldx rvsd_dst_row
    lda screen_row_lo,x
    clc
    adc rvsd_dst_col
    sta rvsd_plane_dst_lo
    lda screen_row_hi,x
    adc #0
    sta rvsd_plane_dst_hi
    rts

rvsd_block_copy_attrs:
    jsr rvsd_compute_attr_addrs
    jmp rvsd_copy_plane

rvsd_compute_attr_addrs:
    ldx rvsd_src_row
    lda color_row_lo,x
    clc
    adc rvsd_src_col
    sta rvsd_plane_src_lo
    lda color_row_hi,x
    adc #0
    sta rvsd_plane_src_hi

    ldx rvsd_dst_row
    lda color_row_lo,x
    clc
    adc rvsd_dst_col
    sta rvsd_plane_dst_lo
    lda color_row_hi,x
    adc #0
    sta rvsd_plane_dst_hi
    rts

rvsd_copy_plane:
    lda rvsd_plane_dst_lo
    tay
    lda rvsd_plane_dst_hi
    jsr vdc_set_update_addr

    lda rvsd_plane_src_lo
    tay
    lda rvsd_plane_src_hi
    jsr vdc_set_block_src_addr

    jsr rvsd_issue_block_copy
    rts

// rvsd_copy_segment_via_scratch — Overlap-safe segment copy (char+attr)
// for dst > src shifts, where a single forward VDC block copy would smear.
// Each plane hops through a non-overlapping VDC scratch line:
// src -> scratch, then scratch -> dst. Inputs match rvsd_copy_segment.
rvsd_copy_segment_via_scratch:
    php
    sei
    jsr rvsd_compute_char_addrs
    lda #<RVSD_SCRATCH_CHAR
    ldy #>RVSD_SCRATCH_CHAR
    jsr rvsd_hop_plane_via_scratch
    jsr rvsd_compute_attr_addrs
    lda #<RVSD_SCRATCH_ATTR
    ldy #>RVSD_SCRATCH_ATTR
    jsr rvsd_hop_plane_via_scratch
    plp
    rts

// rvsd_hop_plane_via_scratch — Plane src/dst addrs already computed;
// A = scratch lo, Y = scratch hi. Copies src -> scratch -> dst.
rvsd_hop_plane_via_scratch:
    sta rvsd_scratch_lo
    sty rvsd_scratch_hi
    lda rvsd_plane_dst_lo
    pha
    lda rvsd_plane_dst_hi
    pha
    lda rvsd_scratch_lo
    sta rvsd_plane_dst_lo
    lda rvsd_scratch_hi
    sta rvsd_plane_dst_hi
    jsr rvsd_copy_plane             // src -> scratch
    lda rvsd_scratch_lo
    sta rvsd_plane_src_lo
    lda rvsd_scratch_hi
    sta rvsd_plane_src_hi
    pla
    sta rvsd_plane_dst_hi
    pla
    sta rvsd_plane_dst_lo
    jsr rvsd_copy_plane             // scratch -> dst
    rts

rvsd_issue_block_copy:
    // 8563 block ops sample reg 24 mode when reg 30 is written.
    // Program copy mode first, then trigger via the word-count write.
    lda #%10000000
    ldx #24
    jsr vdc_write_reg
    lda rvsd_copy_len
    ldx #30
    jsr vdc_write_reg
    jsr vdc_wait
    rts

// Scratch bytes for store door check in render_viewport
rsd_col:    .byte 0
rsd_save_x: .byte 0

// Scratch bytes for scroll-delta renderer
rvsd_row:      .byte 0
rvsd_src_row:  .byte 0
rvsd_dst_row:  .byte 0
rvsd_src_col:  .byte 0
rvsd_dst_col:  .byte 0
rvsd_copy_len: .byte 0
rvsd_map_x:    .byte 0
rv_row_map_y:  .byte 0        // Current map row for item/monster caches
rv_row_col_idx: .byte 0       // Column scratch for caches

rvsd_plane_src_lo: .byte 0
rvsd_plane_src_hi: .byte 0
rvsd_plane_dst_lo: .byte 0
rvsd_plane_dst_hi: .byte 0
rvsd_scratch_lo: .byte 0
rvsd_scratch_hi: .byte 0

// Pre-translated VDC attribute bytes for standard tile types (indexed by tile type 0-15).
// Values are VDC RGBI + Set1 flag ($80), matching vic_to_vdc_color[tile_colors[i]].
// Eliminates the runtime vic_to_vdc_color lookup for the common (non-overridden) tile path.
tile_vdc_colors:
    .byte VDC_DGREY     // 0: Floor
    .byte VDC_LGREY     // 1: Wall (horizontal)
    .byte VDC_LGREY     // 2: Wall (vertical)
    .byte VDC_LGREY     // 3: Wall (corner TL)
    .byte VDC_LGREY     // 4: Wall (corner TR)
    .byte VDC_LGREY     // 5: Wall (corner BL)
    .byte VDC_LGREY     // 6: Wall (corner BR)
    .byte VDC_BROWN     // 7: Door (open)
    .byte VDC_BROWN     // 8: Door (closed)
    .byte VDC_WHITE     // 9: Stairs down
    .byte VDC_WHITE     // 10: Stairs up
    .byte VDC_GREY      // 11: Rubble
    .byte VDC_RED       // 12: Magma stream
    .byte VDC_WHITE     // 13: Quartz vein
    .byte VDC_RED       // 14: Trap (visible)
    .byte VDC_LGREY     // 15: Secret door

// render_single_tile — Render one tile at map coordinates via VDC
// Used by scroll-delta exposed column strip and single-tile dirty updates.
// Input: zp_temp0 = map_x, zp_temp1 = map_y
// Preserves: zp_temp0, zp_temp1, zp_ptr0/zp_ptr0_hi
render_single_tile:
    // Compute screen row
    lda zp_temp1
    sec
    sbc zp_view_y
    clc
    adc #VIEWPORT_Y
    tax
    stx rst_row_tmp             // Save screen row for VDC addressing
    jsr rv_load_row_ptrs

    // Compute and save absolute screen column (viewport-relative + VIEWPORT_X)
    lda zp_temp0
    sec
    sbc zp_view_x
    clc
    adc #VIEWPORT_X
    sta rst_col_tmp

    jsr rst_compute_tile

    php
    sei                         // IRQ off: protect char + attr VDC writes as atomic pair

    // Set VDC address to screen position and write char
    lda zp_screen_lo
    clc
    adc rst_col_tmp
    tay
    lda zp_screen_hi
    adc #0
    jsr vdc_set_update_addr
    lda zp_temp3
    jsr vdc_write_data

    // Set VDC address to attribute position and write pre-translated VDC color
    lda zp_color_lo
    clc
    adc rst_col_tmp
    tay
    lda zp_color_hi
    adc #0
    jsr vdc_set_update_addr
    lda zp_temp4                // Already VDC RGBI (Opt 2: translation moved to each color path)
    jsr vdc_write_data
    plp                         // Restore caller IRQ state.
    rts

// rst_compute_tile — Compute VDC screen code (zp_temp3) and RGBI attr (zp_temp4)
// for map tile (zp_temp0, zp_temp1). Shared by render_single_tile and burst
// render_local_area.
// Preserves: zp_temp0, zp_temp1, zp_ptr0/zp_ptr0_hi
rst_compute_tile:
    // Preserve zp_ptr0 across the lookup calls below (monster_find_at and
    // friends iterate through monster_get_ptr, clobbering it). Callers in
    // the monster-AI loop depend on that pointer surviving.
    lda zp_ptr0
    pha
    lda zp_ptr0_hi
    pha

    // Read map byte at (map_x, map_y)
    ldx zp_temp1
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy zp_temp0
    :MapRead_ptr0_y()
    sta zp_tile_tmp

    // Check visited flag
    and #FLAG_VISITED
    bne !rst_visited+
    // Not visited — only a live visible/detected monster may render.
    lda zp_tile_tmp
    and #FLAG_OCCUPIED
    bne !rst_detect_occ+
    jmp !rst_blank+
!rst_detect_occ:
    lda #SC_SPACE
    sta zp_temp3
    lda #VDC_BLACK
    sta zp_temp4
    jmp !rst_unvisited_detected+
!rst_visited:

    // Extract tile type (bits 7-4)
    lda zp_tile_tmp
    lsr
    lsr
    lsr
    lsr
    tax

    // Corridor rock check (same as render_viewport)
    cpx #7
    bcs !rst_normal+
    cpx #1
    bcc !rst_normal+
    lda zp_tile_tmp
    and #FLAG_LIT
    bne !rst_normal+
    lda #$23                // '#'
    sta zp_temp3
    lda #VDC_LGREY          // Pre-translated VDC color (Opt 2)
    sta zp_temp4
    bne !rst_tile_set+
!rst_normal:
    lda tile_screen_codes,x
    sta zp_temp3
    lda tile_vdc_colors,x
    sta zp_temp4
!rst_tile_set:

    // Store door number override (town only, open door tiles only)
    lda zp_player_dlvl
    bne !rst_no_store+
    cpx #7                      // TILE_DOOR_OPEN type index
    bne !rst_no_store+
    ldx #0
!rst_store_chk:
    lda store_door_x,x
    cmp zp_temp0                // map_x
    bne !rst_store_nxt+
    lda store_door_y,x
    cmp zp_temp1                // map_y
    bne !rst_store_nxt+
    txa
    clc
    adc #$31                    // '1'-'6' screen code
    sta zp_temp3
    lda #VDC_YELLOW             // Pre-translated VDC color (Opt 2)
    sta zp_temp4
    bne !rst_no_store+
!rst_store_nxt:
    inx
    cpx #STORE_COUNT
    bne !rst_store_chk-
!rst_no_store:

    // --- Dimming check for single tile ---
    lda zp_tile_tmp
    and #FLAG_LIT
    bne !rst_vis_ok+
!rst_not_lit:

    // Chebyshev distance: max(|map_x - player_x|, |map_y - player_y|)
    lda zp_temp0                // map_x
    sec
    sbc zp_player_x
    bcs !rst_dx_pos+
    eor #$ff
    clc
    adc #1
!rst_dx_pos:
    sta rst_dim_tmp

    lda zp_temp1                // map_y
    sec
    sbc zp_player_y
    bcs !rst_dy_pos+
    eor #$ff
    clc
    adc #1
!rst_dy_pos:
    cmp rst_dim_tmp
    bcs !rst_use_dy+
    lda rst_dim_tmp
!rst_use_dy:
    cmp zp_light_radius
    beq !rst_live_radius+
    bcc !rst_live_radius+

    // Dimmed
    lda #VDC_DGREY              // Pre-translated VDC dark grey (Opt 2)
    sta zp_temp4
    jmp !rst_monster+

!rst_live_radius:
!rst_vis_ok:
    ldy zp_temp1                // Y = map_y for both item and glyph lookups
    // Item check (visible tiles only)
    lda zp_tile_tmp
    and #FLAG_HAS_ITEM
    beq !rst_no_item+
    lda zp_temp0                // A = map_x
    jsr floor_item_find_at
    bcc !rst_no_item+
    // X = slot — look up item type
    jsr floor_item_page_x          // A = item id, item_cur_page = its page
    tax
    jsr item_get_display_char
    sta zp_temp3
    txa                             // A = item type ID
    jsr item_get_floor_color        // A = VIC color (identification-aware)
    jsr floor_item_page_restore
    tax
    lda vic_to_vdc_color,x          // Translate to VDC RGBI (Opt 2: inline)
    sta zp_temp4
!rst_no_item:
    lda zp_temp0                // A = map_x
    jsr glyph_find_at           // Y already holds map_y from item lookup
    bcc !rst_monster+
    lda #SC_GLYPH
    sta zp_temp3
!rst_monster:
!rst_unvisited_detected:
    lda zp_tile_tmp
    and #FLAG_OCCUPIED
    beq !rst_no_monster+
    lda zp_temp0                // A = map_x
    ldy zp_temp1                // Y = map_y
    jsr monster_find_at
    bcc !rst_no_monster+        // Not found
    // X = slot index
    jsr monster_get_ptr
    ldy #MX_FLAGS
    lda (zp_ptr0),y
    and #(MF_VISIBLE | MF_DETECTED)
    beq !rst_no_monster+
    ldy #MX_TYPE
    lda (zp_ptr0),y
    tax
    lda cr_display,x
    sta zp_temp3
    jsr monster_get_threat_color
    tax
    lda vic_to_vdc_color,x      // Translate to VDC RGBI (Opt 2: inline)
    sta zp_temp4

!rst_no_monster:
rst_apply_player_override_vdc:
    // Player position override?
    lda zp_temp0
    cmp zp_player_x
    bne !rst_write+
    lda zp_temp1
    cmp zp_player_y
    bne !rst_write+
    lda #SC_PLAYER
    sta zp_temp3
    lda #VDC_WHITE              // Pre-translated (Opt 2: COL_PLAYER = COL_WHITE)
    sta zp_temp4
    bne !rst_write+

!rst_blank:
    lda #SC_SPACE
    sta zp_temp3
    lda #VDC_BLACK              // Pre-translated VDC black (Opt 2)
    sta zp_temp4
    lda zp_tile_tmp
    and #FLAG_OCCUPIED
    beq rst_apply_player_override_vdc
    bne !rst_monster-

!rst_write:
    pla
    sta zp_ptr0_hi
    pla
    sta zp_ptr0
    rts

rst_col_tmp: .byte 0
rst_row_tmp: .byte 0
rst_dim_tmp: .byte 0          // Scratch for dimming distance calc
rv_mon_x:    .byte 0          // Cached player viewport X / monster scratch
rv_row_dy:   .byte 0          // Pre-computed |dy| for current row (Opt 4)

// Saved positions for dirty render detection
old_view_x:    .byte 0
old_view_y:    .byte 0
old_player_x:  .byte 0
old_player_y:  .byte 0

// rla_clamp_min — Compute max(0, A - zp_light_radius - 1) clamped >= X.
// Uses rla_col_idx as temporary. Preserves: nothing.
rla_clamp_min:
    stx rla_col_idx
    clc
    sbc zp_light_radius
    bcs !rcm_view+
    lda #0
!rcm_view:
    cmp rla_col_idx
    bcs !rcm_done+
    lda rla_col_idx
!rcm_done:
    rts

// render_local_area — Render tiles around old and new player positions
// Computes bounding box encompassing light_radius+1 around both positions,
// clamped to viewport. Batches each row into row_char_buf/row_attr_buf and
// streams via rv_stream_row_span.
// Uses old_player_x/y and zp_player_x/y.
// Preserves: nothing
render_local_area:
    // Compute min_x = min(old_player_x, player_x) - light_radius - 1
    lda old_player_x
    cmp zp_player_x
    bcc !rla_ox+
    lda zp_player_x
!rla_ox:
    ldx zp_view_x
    jsr rla_clamp_min
    sta rla_min_x

    // Compute max_x = max(old_player_x, player_x) + light_radius + 1
    lda old_player_x
    cmp zp_player_x
    bcs !rla_ox2+
    lda zp_player_x
!rla_ox2:
    sec
    adc zp_light_radius
    // Clamp to viewport right
    sta rla_max_x
    lda zp_view_x
    clc
    adc #VIEWPORT_W - 1
    cmp rla_max_x
    bcs !rla_mx4+
    sta rla_max_x
!rla_mx4:
    // Clamp to map right
    lda rla_max_x
    cmp #MAP_COLS
    bcc !rla_mx5+
    lda #MAP_COLS - 1
    sta rla_max_x
!rla_mx5:

    // Compute min_y = min(old_player_y, player_y) - light_radius - 1
    lda old_player_y
    cmp zp_player_y
    bcc !rla_oy+
    lda zp_player_y
!rla_oy:
    ldx zp_view_y
    jsr rla_clamp_min
    sta rla_min_y

    // Compute max_y = max(old_player_y, player_y) + light_radius + 1
    lda old_player_y
    cmp zp_player_y
    bcs !rla_oy2+
    lda zp_player_y
!rla_oy2:
    sec
    adc zp_light_radius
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

    // Iterate the bounding box, compute each row into row_char_buf/row_attr_buf,
    // and stream once per row via rv_stream_row_span (P9: ~400 -> ~45 cy/cell).
    lda rla_min_x
    cmp rla_max_x
    beq !rla_x_ok+
    bcs !rla_early_ret+
!rla_x_ok:
    lda rla_min_y
    cmp rla_max_y
    beq !rla_y_ok+
    bcc !rla_y_ok+
!rla_early_ret:
    rts
!rla_y_ok:
    lda rla_max_x
    sec
    sbc rla_min_x
    clc
    adc #1
    sta rla_span_w

    lda rla_min_x
    sec
    sbc zp_view_x
    clc
    adc #VIEWPORT_X
    sta rla_start_col

    lda rla_min_y
    sta rla_cur_y
!rla_row:
    lda rla_cur_y
    sec
    sbc zp_view_y
    bcc !rla_done+
    cmp #VIEWPORT_H
    bcs !rla_done+
    clc
    adc #VIEWPORT_Y
    tax
    jsr rv_load_row_ptrs

    lda rla_min_x
    sta rla_cur_x
    lda #0
    sta rla_col_idx
!rla_col:
    lda rla_cur_x
    sta zp_temp0
    lda rla_cur_y
    sta zp_temp1
    jsr rst_compute_tile
    ldx rla_col_idx
    lda zp_temp3
    sta row_char_buf,x
    lda zp_temp4
    sta row_attr_buf,x
    inc rla_col_idx
    inx
    cpx rla_span_w
    beq !rla_flush+
    inc rla_cur_x
    bne !rla_col-
!rla_flush:
    lda rla_start_col
    ldx rla_span_w
    jsr rv_stream_row_span

    lda rla_cur_y
    cmp rla_max_y
    beq !rla_done+
    inc rla_cur_y
    bne !rla_row-
!rla_done:
    rts

rla_min_x:     .byte 0
rla_max_x:     .byte 0
rla_min_y:     .byte 0
rla_max_y:     .byte 0
rla_cur_x:     .byte 0
rla_cur_y:     .byte 0
rla_span_w:    .byte 0
rla_start_col: .byte 0
rla_col_idx:   .byte 0

// ============================================================
// Compile-time validation
// ============================================================
.assert "Viewport width", VIEWPORT_W, 78
.assert "Viewport height", VIEWPORT_H, 19
.assert "C128 VDC row char buffer does not overlap copied map row", row_char_buf >= SCREEN_RAM + VIEWPORT_W, true
.assert "C128 VDC row scratch stays below scratch/test limit", rv_row_scratch_end <= $0800, true
