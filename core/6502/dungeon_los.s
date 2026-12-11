#importonce
// dungeon_los.s — Line of sight / visibility
//
// Three-state tile visibility:
//   Unseen:    no FLAG_VISITED → renders as blank (black)
//   Visible:   FLAG_VISITED AND (FLAG_LIT OR within light_radius) → full color
//   Remembered: FLAG_VISITED but not FLAG_LIT and outside light_radius → dimmed
//
// update_visibility is called each turn:
//   Phase A: Torch radius — mark nearby tiles FLAG_VISITED
//   Phase B: Room reveal — if player is in a lit room, reveal entire room

#import "los_trace.s"

// ============================================================
// Data
// ============================================================
vis_room_revealed: .byte 0    // Set to 1 if a room was batch-revealed this turn
#if HAL_LAYOUT_VISIBILITY_FORCE_REDRAW
vis_force_redraw_pending: .byte 0 // Transient overlay clear awaiting visibility pass
#endif
vis_cached_room_idx: .byte $ff // Current lit-room cache; $ff = no cached room

// Scratch for update_visibility
vis_min_x: .byte 0
vis_max_x: .byte 0
vis_min_y: .byte 0
vis_max_y: .byte 0

#if HAL_PLATFORM_DUNGEON_LOS_BANKED
#if HAL_PLATFORM_DUNGEON_LOS_IN_RUNTIME
update_visibility:      :BankedRuntimeCall(update_visibility_body)
light_room_x:           :BankedRuntimeCall(light_room_x_body)
vis_room_bounds_x:      :BankedRuntimeCall(vis_room_bounds_x_body)
los_is_visible:         :BankedRuntimeCall(los_is_visible_body)
player_get_infra_range: :BankedRuntimeCall(player_get_infra_range_body)
#else
update_visibility:      :BankedBlk3Call(update_visibility_body)
light_room_x:           :BankedBlk3Call(light_room_x_body)
vis_room_bounds_x:      :BankedBlk3Call(vis_room_bounds_x_body)
los_is_visible:         :BankedBlk3Call(los_is_visible_body)
player_get_infra_range: :BankedBlk3Call(player_get_infra_range_body)
#endif
:DungeonLosCodeSegment()
#endif

// ============================================================
// Subroutines
// ============================================================

// town_light_all — Mark all town tiles as lit + visited
// No-op: town_generate already sets LIT+VISITED flags on all tiles.
// Preserves: A, X, Y
town_light_all:
    rts

// update_visibility — Mark tiles around player as visited
// Called every player turn (movement, search, rest, etc.)
// Town level: no-op (town is fully visible).
// Dungeon: Phase A (torch radius) + Phase B (room reveal).
// Preserves: nothing
#if HAL_PLATFORM_DUNGEON_LOS_BANKED
update_visibility_body:
#else
update_visibility:
#endif
#if C128_REAL_BOOT_DIAG
    jsr c128_stack_guard_begin
    .byte $61
    jsr c128_stack_guard_snapshot_banking
#endif

#if HAL_LAYOUT_VISIBILITY_FORCE_REDRAW
    lda #0
    sta vis_room_revealed
#endif

    // Blindness — skip all visibility updates
    lda zp_eff_blind
    beq !uv_not_blind+
    lda #$ff
    sta vis_cached_room_idx
    jmp !uv_blind_skip+
!uv_not_blind:

    lda zp_player_dlvl
    bne !uv_dungeon+
    lda #$ff
    sta vis_cached_room_idx
    jmp !uv_done+               // Town terrain is pre-lit; monster flags still update.

!uv_dungeon:
    // === Phase A: Torch radius ===
    // Mark all tiles within Chebyshev distance of zp_light_radius as VISITED.
    // Compute bounding box clamped to map edges.

    // vis_min_x = max(0, player_x - radius)
    lda zp_player_x
    sec
    sbc zp_light_radius
    bcs !uv_minx_ok+
    lda #0                      // Underflow → clamp to 0
!uv_minx_ok:
    sta vis_min_x

    // vis_max_x = min(MAP_COLS-1, player_x + radius)
    lda zp_player_x
    clc
    adc zp_light_radius
    cmp #MAP_COLS
    bcc !uv_maxx_ok+
    lda #MAP_COLS - 1
!uv_maxx_ok:
    sta vis_max_x

    // vis_min_y = max(0, player_y - radius)
    lda zp_player_y
    sec
    sbc zp_light_radius
    bcs !uv_miny_ok+
    lda #0
!uv_miny_ok:
    sta vis_min_y

    // vis_max_y = min(MAP_ROWS-1, player_y + radius)
    lda zp_player_y
    clc
    adc zp_light_radius
    cmp #MAP_ROWS
    bcc !uv_maxy_ok+
    lda #MAP_ROWS - 1
!uv_maxy_ok:
    sta vis_max_y

#if HAL_MEMORY_MAP_ROW_HELPER_ENABLED
    lda #FLAG_VISITED
    sta mmu_common_row_mask
    lda #0
    sta mmu_common_row_detect_new
#endif

    // Iterate rows vis_min_y..vis_max_y
    ldx vis_min_y
!uv_row:
    jsr map_row_ptr0_x          // X kept

#if HAL_MEMORY_MAP_ROW_HELPER_ENABLED
    lda vis_max_x
    ldy vis_min_x
    jsr mmu_safe_mark_visited_row_ptr0
#else
    ldy vis_min_x
!uv_col:
    :MapRead_ptr0_y()
    ora #FLAG_VISITED
    :MapWrite_ptr0_y()
    cpy vis_max_x
    beq !uv_col_done+
    iny
    jmp !uv_col-
!uv_col_done:
#endif

    // Also mark adjacent walls (1 tile beyond torch in each direction)
    // This ensures corridor walls are visible when standing next to them.
    // Already handled: torch radius marks the walls within range.

    cpx vis_max_y
    beq !uv_torch_done+
    inx
    jmp !uv_row-
!uv_torch_done:

    // === Phase B: Room reveal ===
    // If current tile is not lit, the player cannot be in a revealable room.
    ldx zp_player_y
    jsr map_row_ptr0_x          // X kept
    ldy zp_player_x
    :MapRead_ptr0_y()
    and #FLAG_LIT
    bne !uv_room_tile_lit+
    lda #$ff
    sta vis_cached_room_idx
    jmp !uv_done+

!uv_room_tile_lit:
    ldx vis_cached_room_idx
    cpx #$ff
    beq !uv_find_room+
    cpx room_count
    bcs !uv_find_room+
    jsr uv_player_in_room_x
    bcc !uv_find_room+
    lda room_lit,x
    beq !uv_done+
    jsr reveal_room
    jmp !uv_done+

!uv_find_room:
    jsr uv_find_current_room
    bcs !uv_found_room+
    lda #$ff
    sta vis_cached_room_idx
    jmp !uv_done+
!uv_found_room:
    stx vis_cached_room_idx
    lda room_lit,x
    beq !uv_done+
    jsr reveal_room

!uv_blind_skip:
!uv_done:
    jsr monster_update_visibility_all
    beq !uv_mon_done+
    lda #1
    sta vis_room_revealed
!uv_mon_done:
#if C128_REAL_BOOT_DIAG
    jsr c128_stack_guard_check
    .byte $62
    jsr c128_stack_guard_snapshot_banking
#endif
    rts

// uv_find_current_room — Find lit room containing player
// Output: carry set = found, X = room index
//         carry clear = not found
uv_find_current_room:
    ldx #0
!uv_find_loop:
    cpx room_count
    bcs !uv_find_fail+
    lda room_lit,x
    beq !uv_find_next+
    jsr uv_player_in_room_x
    bcs !uv_find_done+
!uv_find_next:
    inx
    jmp !uv_find_loop-
!uv_find_fail:
    clc
    rts
!uv_find_done:
    sec
    rts

// uv_player_in_room_x — Check whether player is within room X bounds
// Input: X = room index
// Output: carry set = inside room interior, carry clear = outside
uv_player_in_room_x:
    lda zp_player_x
    cmp room_x,x
    bcc !uv_room_miss+

    lda room_x,x
    clc
    adc room_w,x
    cmp zp_player_x
    bcc !uv_room_miss+
    beq !uv_room_miss+

    lda zp_player_y
    cmp room_y,x
    bcc !uv_room_miss+

    lda room_y,x
    clc
    adc room_h,x
    cmp zp_player_y
    bcc !uv_room_miss+
    beq !uv_room_miss+
    sec
    rts
!uv_room_miss:
    clc
    rts


// light_room_x — Permanently light and reveal room X
// Input: X = room index
// Output: room_lit[x] = 1, all room tiles gain FLAG_LIT | FLAG_VISITED,
//         vis_room_revealed = 1, vis_cached_room_idx = X
// Preserves: nothing
#if HAL_PLATFORM_DUNGEON_LOS_BANKED
light_room_x_body:
#else
light_room_x:
#endif
    lda #1
    sta room_lit,x
    sta vis_room_revealed
    stx vis_cached_room_idx

#if HAL_PLATFORM_DUNGEON_LOS_BANKED
    jsr vis_room_bounds_x_body
#else
    jsr vis_room_bounds_x
#endif

#if HAL_MEMORY_MAP_ROW_HELPER_ENABLED
    lda #(FLAG_LIT | FLAG_VISITED)
    sta mmu_common_row_mask
    lda #0
    sta mmu_common_row_detect_new
#endif

    ldx vis_min_y
!lr_row:
    jsr map_row_ptr0_x          // X kept

#if HAL_MEMORY_MAP_ROW_HELPER_ENABLED
    lda vis_max_x
    ldy vis_min_x
    jsr mmu_safe_mark_visited_row_ptr0
#else
    ldy vis_min_x
!lr_col:
    :MapRead_ptr0_y()
    ora #(FLAG_LIT | FLAG_VISITED)
    :MapWrite_ptr0_y()
    cpy vis_max_x
    beq !lr_col_done+
    iny
    jmp !lr_col-
!lr_col_done:
#endif

    cpx vis_max_y
    beq !lr_done+
    inx
    jmp !lr_row-
!lr_done:
    rts

// vis_room_bounds_x — vis_min/max_x/y = room X with its walls:
// room_x-1..room_x+room_w, room_y-1..room_y+room_h. X kept. Clobbers: A
#if HAL_PLATFORM_DUNGEON_LOS_BANKED
vis_room_bounds_x_body:
#else
vis_room_bounds_x:
#endif
    lda room_y,x
    sec
    sbc #1
    sta vis_min_y
    lda room_y,x
    clc
    adc room_h,x
    sta vis_max_y
    lda room_x,x
    sec
    sbc #1
    sta vis_min_x
    lda room_x,x
    clc
    adc room_w,x
    sta vis_max_x
    rts

// reveal_room — Set FLAG_VISITED on all tiles in room X (including walls)
// Input: X = room index
// Iterates room_x-1..room_x+room_w, room_y-1..room_y+room_h
// Preserves: nothing
reveal_room:
#if C128_REAL_BOOT_DIAG
    jsr c128_stack_guard_begin
    .byte $63
    jsr c128_stack_guard_snapshot_banking
#endif
#if HAL_PLATFORM_DUNGEON_LOS_BANKED
    jsr vis_room_bounds_x_body  // Its walls included
#else
    jsr vis_room_bounds_x       // Its walls included
#endif

#if HAL_MEMORY_MAP_ROW_HELPER_ENABLED
    lda #FLAG_VISITED
    sta mmu_common_row_mask
    lda #1
    sta mmu_common_row_detect_new
#endif

    ldx vis_min_y
!rr_row:
    jsr map_row_ptr0_x          // X kept

#if HAL_MEMORY_MAP_ROW_HELPER_ENABLED
    lda vis_max_x
    ldy vis_min_x
    jsr mmu_safe_mark_visited_row_ptr0
    beq !rr_row_done+
    lda #1
    sta vis_room_revealed       // Trigger full redraw only on first-time reveal
    jmp !rr_row_done+
#else
    ldy vis_min_x
!rr_col:
    :MapRead_ptr0_y()
    sta zp_temp0
    and #FLAG_VISITED
    bne !rr_already_visited+
    lda #1
    sta vis_room_revealed       // Trigger full redraw only on first-time reveal
!rr_already_visited:
    lda zp_temp0
    ora #FLAG_VISITED
    :MapWrite_ptr0_y()
    cpy vis_max_x
    beq !rr_col_done+
    iny
    jmp !rr_col-
!rr_col_done:
#endif
!rr_row_done:

    cpx vis_max_y
    beq !rr_done+
    inx
    jmp !rr_row-
!rr_done:
#if C128_REAL_BOOT_DIAG
    jsr c128_stack_guard_check
    .byte $64
    jsr c128_stack_guard_snapshot_banking
#endif
    rts

// los_is_visible — Check if a map position is currently visible to the player
// Input: X = map x, Y = map y
// Output: carry set = visible, carry clear = not visible
// Checks: revealed FLAG_LIT tile OR within light_radius Chebyshev distance.
// Raw lit-room metadata is not current terrain visibility until visited.
// Preserves: X, Y
#if HAL_PLATFORM_DUNGEON_LOS_BANKED
los_is_visible_body:
#else
los_is_visible:
#endif
    // Read tile
    tya
    pha                         // Save map y

    // Get map pointer for row Y
    lda map_row_lo,y
    sta zp_ptr1
    lda map_row_hi,y
    sta zp_ptr1_hi

    // Read tile at (X, Y)
    txa
    tay
    :MapRead_ptr1_y()

    // Check revealed permanent light.
    and #(FLAG_LIT | FLAG_VISITED)
    cmp #(FLAG_LIT | FLAG_VISITED)
    beq !lov_yes+

    // Check Chebyshev distance: max(|dx|, |dy|) <= light_radius
    pla                         // Restore map y
    tay

    // dx = abs(map_x - player_x)
    txa
    sec
    sbc zp_player_x
    bcs !lov_dx_pos+
    eor #$ff
    clc
    adc #1
!lov_dx_pos:
    sta zp_los_dx               // |dx|

    // dy = abs(map_y - player_y)
    tya
    sec
    sbc zp_player_y
    bcs !lov_dy_pos+
    eor #$ff
    clc
    adc #1
!lov_dy_pos:
    // A = |dy|, compare with |dx| to find max
    cmp zp_los_dx
    bcs !lov_use_dy+
    lda zp_los_dx               // dx is larger
!lov_use_dy:
    // A = max(|dx|, |dy|) = Chebyshev distance
    cmp zp_light_radius
    beq !lov_within+
    bcs !lov_no+                // distance > radius
!lov_within:
    sec                         // Within radius → visible
    rts
!lov_no:
    clc                         // Outside radius → not visible
    rts

!lov_yes:
    pla                         // Restore saved y
    tay
    sec
    rts

#if PLATFORM_GET_INFRA_RANGE_INLINE
// player_get_infra_range — Effective Umoria-style infravision range
// Output: A = race infravision + (zp_eff_infra ? 1 : 0) + (PFLAG2_INFRA ? 2 : 0)
// Clobbers: A, X, Y, zp_math_a/b
#if HAL_PLATFORM_DUNGEON_LOS_BANKED
player_get_infra_range_body:
#else
player_get_infra_range:
#endif
    ldx zp_player_race
    lda #RACE_PROP_SIZE
    jsr math_multiply
    ldx zp_math_a
    lda race_properties + 1,x
    ldx zp_eff_infra
    beq !pgir_equip+
    clc
    adc #1
!pgir_equip:
    tay
    lda player_pflags2
    and #PFLAG2_INFRA
    beq !pgir_done+
    iny
    iny
!pgir_done:
    tya
    rts

#endif

#if HAL_PLATFORM_DUNGEON_LOS_BANKED
:DungeonLosCodeRestoreSegment()
#endif
