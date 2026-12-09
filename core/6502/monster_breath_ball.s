#importonce
// monster_breath_ball.s — Shared 6502 faithful breath ball + inven_damage (MON-049)
//
// Imported by platforms defining MONSTER_BREATH_OVERLAY (inside a swapped overlay
// window behind tramp_monster_breath) or by unit tests defining
// MONSTER_BREATH_BALL_INLINE. Keeps the hot monster_cast_breath dispatch slim
// while performing:
//   1. Breather HP/(3 or 4) damage + resistance + gas poison -> player
//   2. Radius-2 (5x5 minus 4 corners = 21 tiles) LOS-checked ball:
//      - Fire/Acid door destruction + door_state_clear_at
//      - Viewport '*' flash via screen_flash_at
//      - Floor item destruction via mbb_item_vulnerable_floor
//      - Bystander monster damage / (dist+1), CD_* 2x / breather /4, wake,
//        remove & combat_note_kill (no XP; caller drains md_count + winner msg)
//   3. Elemental pack damage (mbb_inven_damage):
//      - 2% Fire/Acid, 4% Frost, 3% Lightning (none if player resists)
//      - Downward scan MAX_INV_SLOTS-1..0 (never touches worn EQUIP_* slots)
//
// Optional segment macros let tight ports park overlay code / pack damage /
// pack messages in roomier segments without duplicating logic.

#if !BREATH_BALL_SEGMENT_CUSTOM
.macro BreathBallSegment() {}
.macro BreathBallRestoreSegment() {}
#endif
#if !BREATH_PLAYER_SEGMENT_CUSTOM
.macro BreathPlayerSegment() {}
.macro BreathPlayerRestoreSegment() {}
#endif
#if !BREATH_PACK_SEGMENT_CUSTOM
.macro BreathPackSegment() {}
.macro BreathPackRestoreSegment() {}
#endif
#if !BREATH_INVEN_SEGMENT_CUSTOM
.macro BreathInvenSegment() {}
.macro BreathInvenRestoreSegment() {}
#endif
#if !BREATH_PACK_STRINGS_CUSTOM
.macro BreathPackStringsSegment() {}
.macro BreathPackStringsRestoreSegment() {}
#endif
#if !BREATH_FROST_STRING_CUSTOM
.macro BreathFrostStringSegment() {}
.macro BreathFrostStringRestoreSegment() {}
#endif
#if !BREATH_BALL_TABLE_CUSTOM
.macro BreathBallTableSegment() {}
.macro BreathBallTableRestoreSegment() {}
#endif

:BreathBallSegment()
:BreathPlayerSegment()

// Resident scratch aliases (mm_flags..mm_msf_count in monster_magic.s are dead
// once monster_pick_spell dispatches to monster_cast_breath, and survive
// overlay reloads during split-overlay floor/pack vulnerability checks).
.label mbb_base_lo   = mm_flags
.label mbb_base_hi   = mm_flags2
.label mbb_idx       = mm_bit_count
.label mbb_hit_slot  = mm_chosen
.label mbb_hit_type  = mm_msf_count
.label mbb_pack_hit  = mm_flags
.label mbb_pack_slot = mm_flags2

.assert "Breath elements are 1..5", MS_BREATH_LIGHTNING == 1 && MS_BREATH_GAS == 2 && MS_BREATH_ACID == 3 && MS_BREATH_FROST == 4 && MS_BREATH_FIRE == 5, true
.assert "Breath Huffman strings are consecutive", HSTR_MM_BREATH_GAS == HSTR_MM_BREATH_LIGHTNING + 1 && HSTR_MM_BREATH_ACID == HSTR_MM_BREATH_LIGHTNING + 2 && HSTR_MM_BREATH_FROST == HSTR_MM_BREATH_LIGHTNING + 3 && HSTR_MM_BREATH_FIRE == HSTR_MM_BREATH_LIGHTNING + 4, true
.assert "Breath grid uses interior bounds below $fc", MAP_COLS < 252 && MAP_ROWS < 252, true

// ============================================================
// monster_cast_breath_ovl — Faithful dragon/breather breath attack
// Input: zp_mon_idx, zp_mon_type, zp_mon_x/y, zp_mon_flags set
// Preserves: zp_mon_idx, zp_mon_type, zp_mon_x/y, zp_mon_flags
// Clobbers: A, X, Y, zp_ptr0, zp_math_a/b, zp_temp0-4, zp_los_dx/dy
// ============================================================
monster_cast_breath_ovl:
    ldx zp_mon_type
    lda cr_spell_chance,x
    lsr
    lsr
    lsr
    lsr
    and #MS_BREATH_ALL | 1    // Bits 4-6 (Hold Person shifted out)
    cmp #MS_BREATH_ALL
    bcc !mcb_kind+
    lda #5                    // Multi-Hued: pick 1..5
    jsr rng_range
    adc #1
!mcb_kind:
    sta mm_kind
    adc #HSTR_MM_BREATH_LIGHTNING - 1
    tax
    jsr huff_decode_to_ptr2
    jsr mm_print_spell_msg

    // Unresisted base damage = HP / (4 if lightning, else 3), saved for 5x5 ball.
    // Also equals base before dividing by resistance mult (trunc(trunc(H/b)/c) == trunc(H/(b*c))).
    ldx zp_mon_idx
    jsr monster_get_ptr
    ldy #MX_HP_LO
    lda (zp_ptr0),y
    sta zp_math_a
    iny                       // MX_HP_HI == MX_HP_LO + 1
    lda (zp_ptr0),y
    sta zp_math_b
    ldx #3
    lda mm_kind
    cmp #MS_BREATH_LIGHTNING
    bne !mcb_div_base+
    inx                       // Lightning uses HP / 4
!mcb_div_base:
    jsr math_div_16x8
    lda zp_math_a
    sta mbb_base_lo
    ldx zp_math_b
    stx mbb_base_hi

    // Compute player resistance multiplier -> X (1, 2, 3, 4, or 9) and divide mbb_base.
    ldx mm_kind
    cpx #MS_BREATH_ACID
    beq !mcb_acid+
    lda #1
    jsr mm_element_divisor_entry
    ldx mm_divisor
    bne !mcb_acid_done+        // Divisor 1..9: only acid damages worn armour
!mcb_acid:
#if HAL_PLATFORM_MONSTER_MAGIC_IN_AUX
    jsr tramp_mon_atk_acid_armour // C=1 if worn piece damaged or resisted
#else
    jsr mon_atk_acid_armour   // C=1 if worn piece damaged or resisted
#endif
    ldx #1
    stx mm_divisor            // 1 = pack unprotected against acid
    bcc !mcb_acid_res+
    inx
!mcb_acid_res:
    lda player_pflags
    and #PFLAG_RESIST_ACID
    beq !mcb_acid_done+
    inc mm_divisor            // > 1: permanent resist protects pack
    inx                       // 1->3 (div 3), 2->4 (div 4)
    inx
!mcb_acid_done:
#if MONSTER_BREATH_TWO_STEP
    stx mbb_hit_slot
    rts
:BreathPlayerRestoreSegment()
mbb_finish_and_ball:
    lda mbb_hit_type
    sta mm_divisor
    ldx mbb_hit_slot
#elif MONSTER_BREATH_PLAYER_IN_DEFAULT
    stx mbb_hit_slot
    jmp tramp_monster_breath
:BreathPlayerRestoreSegment()
mbb_finish_and_ball:
    ldx mbb_hit_slot
#endif
!mcb_res_div:
    lda mbb_base_lo
    sta zp_math_a
    lda mbb_base_hi
    sta zp_math_b
    cpx #1
    beq !mcb_after_div+
    jsr math_div_16x8
!mcb_after_div:
    lda mm_kind
    cmp #MS_BREATH_GAS
    bne !mcb_take+
    lda #0
    sta mm_divisor            // Gas: no pack damage (signals MONSTER_BREATH_SPLIT)
    lda zp_math_a
    sta zp_temp0
    ldx zp_math_b
    stx zp_temp1
    ora zp_math_b
    bne !mcb_gas_roll+
    inc zp_temp0
!mcb_gas_roll:
    jsr rng_range_word        // zp_temp2/3 = randint(dam) - 1
    lda zp_temp3
    bne !mcb_gas_max+
    lda zp_temp2
    clc
    adc #13
    bcs !mcb_gas_max+
    adc zp_eff_poison
    bcc !mcb_gas_set+
!mcb_gas_max:
    lda #255
!mcb_gas_set:
    sta zp_eff_poison
!mcb_take:
    lda zp_math_a
    ldx zp_math_b
    jsr mm_apply_spell_damage_16

    lda zp_game_flags
    and #GAME_FLAG_OVER
    beq !mcb_alive+
    rts
!mcb_alive:
#if !MONSTER_BREATH_PLAYER_IN_DEFAULT && !MONSTER_BREATH_TWO_STEP && !MONSTER_BREATH_SPLIT
    jsr mbb_run_ball
    jmp mbb_inven_damage
#endif
#if !MONSTER_BREATH_PLAYER_IN_DEFAULT && !MONSTER_BREATH_TWO_STEP
:BreathPlayerRestoreSegment()
#endif

// ============================================================
// mbb_run_ball — 5x5 minus corners centered on player
// (Callee helpers leave zp_mon_idx..zp_mon_flags & zp_los_dx/dy untouched.)
// ============================================================
mbb_run_ball:
    lda #20
    sta mbb_idx
!mrb_loop:
    ldx mbb_idx
    lda zp_player_x
    clc
    adc mbb_ball_dx,x
    beq !mrb_next+
    cmp #MAP_COLS - 1
    bcs !mrb_next+
    sta zp_los_dx

    lda zp_player_y
    clc
    adc mbb_ball_dy,x
    beq !mrb_next+
    cmp #MAP_ROWS - 1
    bcs !mrb_next+
    sta zp_los_dy

    cpx #0
    beq !mrb_tile+            // Center tile skips LOS check
    lda zp_player_x
    sta mm_los_cx
    lda zp_player_y
    sta mm_los_cy
    lda #2
    sta zp_los_step
    jsr mm_los_clear_to_target
    bcc !mrb_next+

!mrb_tile:
    ldx zp_los_dy
    jsr map_row_ptr0_x
    ldy zp_los_dx
    :MapRead_ptr0_y()
    sta zp_temp0              // Save full tile byte
    and #TILE_TYPE_MASK
    cmp #TILE_DOOR_OPEN
    beq !mrb_door+
    cmp #TILE_DOOR_CLOSED
    beq !mrb_door+
    lda zp_temp0
    jsr mlos_tile_open
    bcs !mrb_open+
!mrb_next:
    dec mbb_idx
    bpl !mrb_loop-
#if MONSTER_BREATH_PRE_SCAN_INV
    lda mm_divisor
    cmp #1
    bne !mrb_done+
    dec mm_divisor            // 0 until mbb_scan_inv_vuln finds >=1 vulnerable slot
    jmp mbb_scan_inv_vuln
!mrb_done:
#endif
    rts

!mrb_mark_dirty:
    inc zp_dirty_count
    inc mat_force_new_dirty
    rts

!mrb_door:
    // Fire and Acid destroy open and closed doors (leaving floor + flags)
    ldx mm_kind
    cpx #MS_BREATH_FIRE
    beq !mrb_destroy_door+
    cpx #MS_BREATH_ACID
    beq !mrb_destroy_door+
    cmp #TILE_DOOR_OPEN
    beq !mrb_open+
    bne !mrb_next-

!mrb_destroy_door:
    lda zp_temp0
    and #TILE_FLAG_MASK       // TILE_FLOOR == 0
    :MapWrite_ptr0_y()
    lda zp_los_dx
    ldy zp_los_dy
    jsr door_state_clear_at
    jsr !mrb_mark_dirty-

!mrb_open:
    // Viewport '*' flash
    lda zp_los_dy
    sec
    sbc zp_view_y
    bcc !mrb_floor+
    cmp #VIEWPORT_H
    bcs !mrb_floor+
    adc #VIEWPORT_Y
    pha
    lda zp_los_dx
    sec
    sbc zp_view_x
    bcc !mrb_flash_pop+
    cmp #VIEWPORT_W
    bcs !mrb_flash_pop+
    adc #VIEWPORT_X
    tay
    pla
    tax
    jsr screen_flash_at
    jmp !mrb_floor+
!mrb_flash_pop:
    pla

!mrb_floor:
    lda mm_kind
    cmp #MS_BREATH_GAS
    beq !mrb_mon+
    lda zp_los_dx
    ldy zp_los_dy
    jsr floor_item_find_at
    bcc !mrb_mon+
    stx mbb_hit_slot
#if BREATH_FLOOR_VULN_TRAMPOLINE
    jsr tramp_mbb_vuln_floor
#else
    jsr mbb_item_vulnerable_floor
#endif
    bcc !mrb_mon+
    ldx mbb_hit_slot
    jsr floor_item_remove
    jsr !mrb_mark_dirty-

!mrb_mon:
    lda mbb_idx
    beq !mrb_skip_to_next+    // Center tile holds the player, not a monster
    lda zp_los_dx
    ldy zp_los_dy
    jsr monster_find_at
    bcc !mrb_skip_to_next+
    cpx zp_mon_idx            // Breather cannot blast itself mid-AI turn
    beq !mrb_skip_to_next+
    stx mbb_hit_slot

    lda mbb_base_lo
    sta zp_math_a
    lda mbb_base_hi
    sta zp_math_b
    ldx #2
    lda mbb_idx
    cmp #9
    bcc !mrb_div_ok+
    inx
!mrb_div_ok:
    jsr math_div_16x8

    ldx mbb_hit_slot
    jsr monster_get_ptr
    ldy #MX_TYPE
    lda (zp_ptr0),y
    sta mbb_hit_type
    tax
    lda mm_kind
    jsr eff_scale_elem_damage

    ldx mbb_hit_slot
    jsr monster_wake
    ldx mbb_hit_slot
    jsr combat_apply_damage_16
    bcs !mrb_kill+
!mrb_skip_to_next:
    jmp !mrb_next-
!mrb_kill:
    lda mbb_hit_type
    sta cmb_type
    ldx mbb_hit_slot
    jsr monster_remove
    jsr combat_note_kill
    jsr !mrb_mark_dirty-
    jmp !mrb_next-

:BreathBallTableSegment()
mbb_ball_dx:
    .byte $00
    .byte $ff, $00, $01, $ff, $01, $ff, $00, $01
    .byte $ff, $00, $01, $fe, $02, $fe, $02, $fe, $02, $ff, $00, $01
mbb_ball_dy:
    .byte $00
    .byte $ff, $ff, $ff, $00, $00, $01, $01, $01
    .byte $fe, $fe, $fe, $ff, $ff, $00, $00, $01, $01, $02, $02, $02
:BreathBallTableRestoreSegment()

// ============================================================
// Item vulnerability classifier + mbb_inven_damage
// Routed via :BreathPackSegment() so tight overlay ports (e.g. Plus/4
// OVL_CHEST) can park the pack helpers & classifier in Default cleanly
// without any resident->overlay call edges.
// ============================================================
:BreathPackSegment()

// Input: X = slot index, mm_kind = breath element (1..5)
// Output: Carry set if vulnerable to mm_kind; preserves X for caller consume
// (zp_temp0 = item_id, zp_temp1 = item_ego, zp_temp2 = elem_mask, zp_temp3 = page_bit, zp_temp4 = caller X)
mbb_item_vulnerable_floor:
    ldx mbb_hit_slot
    lda fi_item_id,x
    cmp #FI_EMPTY
    beq !miv_early_no+
    sta zp_temp0
    lda fi_meta_hi,x
    sta zp_temp1
    jsr item_get_category_floor_x
    jmp !miv_common+

mbb_item_vulnerable_inv:
    ldx mbb_pack_slot
    lda inv_item_id,x
    cmp #FI_EMPTY
    bne !miv_inv_go+
!miv_early_no:
    clc
    rts
!miv_inv_go:
    sta zp_temp0
    lda inv_ego,x
    sta zp_temp1
    jsr item_get_category_inv_x

!miv_common:
    tay
    lda mbb_icat_mask,y
    bne !miv_cat_ok+
    jmp !miv_no+
!miv_cat_ok:
    bpl !miv_chk_ego+

    // Material-specific categories ($80 flag set): WEAPON (2), ARMOR..GLOVES (3..6), LIGHT (8)
    and #$7f
    sta zp_temp2
    lda zp_temp1
    and #ITEM_PAGE_BIT
    sta zp_temp3              // page bit ($00 or $40)

    cpy #ICAT_LIGHT
    beq !miv_light+
    cpy #ICAT_WEAPON
    beq !miv_weapon+

    // ARMOR (3), SHIELD (4), HELM (5), GLOVES (6): Acid always ($02); add Fire ($08)
    // when on the wooden/leather prefix of the category.
    lda zp_temp3
    cmp mbb_mat_page - ICAT_ARMOR,y
    bne !miv_mat_done+
    lda mbb_mat_max - ICAT_ARMOR,y
    cmp zp_temp0
    bcc !miv_mat_done+
    lda zp_temp2
    ora #$08
    sta zp_temp2
!miv_mat_done:
    lda zp_temp2
    jmp !miv_chk_ego+

!miv_weapon:
    // Bows, crossbows, slings, arrows, bolts (Page 0, <= ITEM_SLOT_BOLT): Acid + Fire
    lda zp_temp3
    bne !miv_no+
    lda #ITEM_SLOT_BOLT
    cmp zp_temp0
    bcc !miv_no+
    lda #$0a                  // Acid | Fire
    jmp !miv_chk_ego+

!miv_light:
    lda zp_temp3
    bne !miv_no+
    lda zp_temp0
    cmp #ITEM_SLOT_WOODEN_TORCH
    bne !miv_chk_oil+
    lda #$0a                  // Acid | Fire
    bne !miv_chk_ego+
!miv_chk_oil:
    cmp #ITEM_SLOT_FLASK_OF_OIL
    bne !miv_no+
    lda #$0c                  // Frost | Fire

!miv_chk_ego:
    sta zp_temp2
    lda zp_temp1
    and #EGO_ID_MASK
    beq !miv_test_elem+
    cmp #EGO_DEFENDER
    beq !miv_no+
    cmp #EGO_RESIST
    beq !miv_no+
    cmp #EGO_MAGI
    bne !miv_ego_single+
    lda zp_temp2
    and #$01                  // Magi protects Acid/Frost/Fire (not Lightning)
    sta zp_temp2
    jmp !miv_test_elem+
!miv_ego_single:
    cmp #EGO_RESIST_ACID
    bcc !miv_test_elem+
    cmp #EGO_RESIST_LIGHT + 1
    bcs !miv_test_elem+
    tay
    lda mbb_ego_imm_mask - EGO_RESIST_ACID,y
    eor #$ff
    and zp_temp2
    sta zp_temp2

!miv_test_elem:
    ldy mm_kind
    lda mbb_elem_mask - 1,y
    and zp_temp2
    beq !miv_no+
    sec
    rts
!miv_no:
    clc
    rts

#if MONSTER_BREATH_INVEN_USES_VULN_TRAMP || MONSTER_BREATH_PRE_SCAN_INV
.assert "combat_msg_buf holds MAX_INV_SLOTS breath-vuln flags", COMBAT_MSG_BUF_SIZE >= MAX_INV_SLOTS, true
// mbb_scan_inv_vuln — Classify all MAX_INV_SLOTS pack items into combat_msg_buf[0..21]
// (0 = safe/empty, 1 = vulnerable to mm_kind) in a single overlay visit.
// Output: C = 1 on success (allows trampoline load-failure paths to return C = 0).
mbb_scan_inv_vuln:
    ldx #MAX_INV_SLOTS - 1
!msiv_lp:
    stx mbb_pack_slot
    jsr mbb_item_vulnerable_inv
    lda #0
    rol
    sta combat_msg_buf,x
#if MONSTER_BREATH_PRE_SCAN_INV
    beq !msiv_next+
    sta mm_divisor            // Vulnerable slot found (A = 1): run pack overlay
!msiv_next:
#endif
    dex
    bpl !msiv_lp-
    sec
    rts
#endif

// Element bitmasks: Light=$01, Gas=$00, Acid=$02, Frost=$04, Fire=$08
mbb_elem_mask:
    .byte $01, $00, $02, $04, $08
// Order matches EGO_RESIST_ACID (10) .. EGO_RESIST_LIGHT (13)
mbb_ego_imm_mask:
    .byte $02, $08, $04, $01
.assert "Breath ego immunity masks match contiguous EGO_RESIST_* IDs", EGO_RESIST_FIRE == EGO_RESIST_ACID + 1 && EGO_RESIST_COLD == EGO_RESIST_ACID + 2 && EGO_RESIST_LIGHT == EGO_RESIST_ACID + 3, true

mbb_mat_page:
    .byte ITEM_PAGE_FILTHY_RAGS, ITEM_PAGE_LARGE_SHIELD, ITEM_PAGE_HARD_LEATHER_CAP, ITEM_PAGE_LEATHER_GLOVES
mbb_mat_max:
    .byte ITEM_SLOT_FILTHY_RAGS, ITEM_SLOT_LARGE_SHIELD, ITEM_SLOT_HARD_LEATHER_CAP, ITEM_SLOT_LEATHER_GLOVES
.assert "Material armor boundaries follow contiguous ICAT_*", ICAT_SHIELD == ICAT_ARMOR + 1 && ICAT_HELM == ICAT_ARMOR + 2 && ICAT_GLOVES == ICAT_ARMOR + 3, true

mbb_icat_mask:
    .byte $00   //  0 ICAT_DIGGING
    .byte $00   //  1 ICAT_GOLD
    .byte $80   //  2 ICAT_WEAPON (<= ITEM_SLOT_BOLT -> Acid|Fire)
    .byte $82   //  3 ICAT_ARMOR  (Acid; +Fire if leather/robe)
    .byte $82   //  4 ICAT_SHIELD (Acid; +Fire if wood/leather)
    .byte $82   //  5 ICAT_HELM   (Acid; +Fire if leather cap)
    .byte $82   //  6 ICAT_GLOVES (Acid; +Fire if leather gloves)
    .byte $0a   //  7 ICAT_BOOTS  (Acid|Fire)
    .byte $80   //  8 ICAT_LIGHT  (Torch Acid|Fire, Oil Frost|Fire)
    .byte $0a   //  9 ICAT_FOOD   (Acid|Fire)
    .byte $0c   // 10 ICAT_POTION (Frost|Fire)
    .byte $0a   // 11 ICAT_SCROLL (Acid|Fire)
    .byte $01   // 12 ICAT_RING   (Light)
    .byte $0a   // 13 ICAT_BOOK   (Acid|Fire)
    .byte $01   // 14 ICAT_WAND   (Light)
    .byte $0b   // 15 ICAT_STAFF  (Light|Acid|Fire)
    .byte $00   // 16 ICAT_AMULET
    .byte $00   // 17 ICAT_CHEST
    .byte $00   // 18 ICAT_SPIKE
    .byte $0a   // 19 ICAT_CLOAK  (Acid|Fire)
    .byte $00   // 20 ICAT_JUNK

:BreathPackRestoreSegment()
:BreathInvenSegment()

mbb_inven_damage:
    ldx mm_kind
    lda mbb_pack_pct - 1,x
    beq !mid_done+            // Gas: 0%

    // Protected by permanent resistance or active Frost/Fire potion timer?
    cpx #MS_BREATH_ACID
    bne !mid_chk_el+
    lda player_pflags
    and #PFLAG_RESIST_ACID
    bne !mid_done+
    beq !mid_scan+
!mid_chk_el:
    lda #1
    jsr mm_element_divisor_entry
    lda mm_divisor
    cmp #1
    bne !mid_done+

!mid_scan:
#if MONSTER_BREATH_INVEN_USES_VULN_TRAMP
    jsr tramp_mbb_vuln_inv
    bcc !mid_done+
#endif
    lda #0
    sta mbb_pack_hit
    ldx #MAX_INV_SLOTS - 1    // Downward scan safe with inv_consume_one compaction
!mid_loop:
    stx mbb_pack_slot
#if MONSTER_BREATH_INVEN_USES_VULN_TRAMP || MONSTER_BREATH_PRE_SCAN_INV
    lda combat_msg_buf,x
    beq !mid_next+
#else
    jsr mbb_item_vulnerable_inv
    bcc !mid_next+
#endif
    lda #100
    jsr rng_range             // 0..99
    ldy mm_kind
    cmp mbb_pack_pct - 1,y
    bcs !mid_next+
    ldx mbb_pack_slot
    jsr inv_consume_one
    lda #1
    sta mbb_pack_hit
!mid_next:
    ldx mbb_pack_slot
    dex
    bpl !mid_loop-

    lda mbb_pack_hit
    beq !mid_done+
    ldx mm_kind
    cpx #MS_BREATH_FROST
    bne !mid_msg_from_pack+
    lda #<mbb_str_frost
    ldy #>mbb_str_frost
    jmp msg_print_ay
!mid_msg_from_pack:
    lda #0
    sta cmb_buf_idx
    lda mbb_pack_msg_lo - 1,x
    ldy mbb_pack_msg_hi - 1,x
    jsr combat_append_str
    lda #<mbb_str_suffix
    ldy #>mbb_str_suffix
    jsr combat_append_str
    jmp cmb_term_and_print
!mid_done:
    rts

// Percentages: Lightning 3%, Gas 0%, Acid 2%, Frost 4%, Fire 2%
mbb_pack_pct:
    .byte 3, 0, 2, 4, 2

mbb_pack_msg_lo:
    .byte <mbb_str_light, 0, <mbb_str_acid, 0, <mbb_str_fire
mbb_pack_msg_hi:
    .byte >mbb_str_light, 0, >mbb_str_acid, 0, >mbb_str_fire
:BreathPackStringsSegment()
mbb_str_light:  .text "There are sparks" ; .byte 0
mbb_str_acid:   .text "There is an acrid smell" ; .byte 0
mbb_str_suffix: .text " coming from your pack!" ; .byte 0
:BreathPackStringsRestoreSegment()
:BreathFrostStringSegment()
mbb_str_frost:  .text "Something shatters inside your pack!" ; .byte 0
:BreathFrostStringRestoreSegment()
#if BREATH_FIRE_WITH_FROST
:BreathFrostStringSegment()
#else
:BreathPackStringsSegment()
#endif
mbb_str_fire:   .text "There is smoke" ; .byte 0
#if BREATH_FIRE_WITH_FROST
:BreathFrostStringRestoreSegment()
#else
:BreathPackStringsRestoreSegment()
#endif

:BreathInvenRestoreSegment()
:BreathBallRestoreSegment()
