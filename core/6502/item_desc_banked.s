#importonce
// item_desc_banked.s — Shared item-description formatter.
//
// C64 hosts this in the stable $F000 runtime payload. It is callable from
// $E000 overlays as long as callers have KERNAL banked out.

#import "store_meta_macros.s"
#import "itemdesc_store_slot_macro.s"

#if HAL_PLATFORM_ITEM_DESC_BANKED
#if HAL_PLATFORM_ITEM_DESC_IN_MAIN
put_inv_name_with_ego:
itemdesc_put_inv_slot:   :BankedBlk3MainCall(itemdesc_put_inv_slot_body)
itemdesc_put_staged:     :BankedBlk3MainCall(itemdesc_put_staged_body)
#if !ITEMDESC_STORE_SLOT_DUPLICATED
itemdesc_put_store_slot: :BankedBlk3MainCall(itemdesc_put_store_slot_body)
#endif
#else
put_inv_name_with_ego:
itemdesc_put_inv_slot:   :BankedBlk3Call(itemdesc_put_inv_slot_body)
itemdesc_put_staged:     :BankedBlk3Call(itemdesc_put_staged_body)
#if !ITEMDESC_STORE_SLOT_DUPLICATED
itemdesc_put_store_slot: :BankedBlk3Call(itemdesc_put_store_slot_body)
#endif
#endif
:ItemDescCodeSegment()
#endif

// itemdesc_put_inv_slot — Print inventory/equipment item description.
// Input: X = inventory/equipment slot index.
// Clobbers: A, X, Y, zp_ptr0
#if HAL_PLATFORM_ITEM_DESC_BANKED
put_inv_name_with_ego_body:
itemdesc_put_inv_slot_body:
#else
put_inv_name_with_ego:
itemdesc_put_inv_slot:
#endif
    lda inv_item_id,x
    sta itemdesc_item_id
    lda inv_qty,x
    sta itemdesc_qty
    lda inv_p1,x
    sta itemdesc_p1
    lda inv_to_hit,x
    sta itemdesc_to_hit
    lda inv_to_dam,x
    sta itemdesc_to_dam
    lda inv_to_ac,x
    sta itemdesc_to_ac
    lda inv_flags,x
    sta itemdesc_flags
    lda inv_ego,x
    sta itemdesc_ego
#if HAL_PLATFORM_ITEM_DESC_BANKED
    jmp itemdesc_put_staged_body
#else
    jmp itemdesc_put_staged
#endif

#if !ITEMDESC_STORE_SLOT_DUPLICATED
// itemdesc_put_store_slot — Print store/home item description.
// Input: X = absolute store/home slot index.
// Clobbers: A, X, Y, zp_ptr0
#if HAL_PLATFORM_ITEM_DESC_BANKED
itemdesc_put_store_slot_body:
#else
itemdesc_put_store_slot:
#endif
    :ItemdescPutStoreSlotBody()
#endif


// itemdesc_put_staged — Print staged item name, ego, sensed marker, and stats.
// Uses itemdesc_* fields. Callable from $F000 banked code and $E000 overlays.
#if HAL_PLATFORM_ITEM_DESC_BANKED
itemdesc_put_staged_body:
#else
itemdesc_put_staged:
#endif
    jsr itemdesc_put_qty_prefix
    lda itemdesc_ego
    and #ITEM_PAGE_BIT
    sta item_cur_page
    lda itemdesc_item_id
    jsr item_get_category_a
    cmp #ICAT_DIGGING
    bne !idps_not_tool+
    .assert "Pick and Shovel live on Page 0", ITEM_SHOVEL == ITEM_PICK + 1 && ITEM_PAGE_PICK == 0 && ITEM_PAGE_SHOVEL == 0, true
    bit item_cur_page
    bvs !idps_not_tool+
    lda itemdesc_item_id
    cmp #ITEM_SLOT_PICK
    beq !idps_legacy_tool+
    cmp #ITEM_SLOT_SHOVEL
    bne !idps_not_tool+
!idps_legacy_tool:
    lda itemdesc_ego
    and #EGO_ID_MASK
    beq !idps_not_tool+
    cmp #EGO_TYPE_COUNT
    bcs !idps_not_tool+
    ldx itemdesc_item_id
#if HAL_PLATFORM_ITEM_DESC_BANKED
    jsr tramp_put_tool_ego_prefix
#else
    jsr put_tool_ego_prefix
#endif
    lda itemdesc_item_id
    jsr item_get_name_ptr
    jsr hal_screen_put_string
    jsr itemdesc_put_stats
    jmp itemdesc_put_sensed_suffix
!idps_not_tool:
    lda itemdesc_item_id
    jsr item_get_name_ptr
    jsr hal_screen_put_string
    lda itemdesc_ego
    and #EGO_ID_MASK
    cmp #EGO_TYPE_COUNT
    bcc !idps_valid_ego+
    lda #0
!idps_valid_ego:
#if HAL_PLATFORM_ITEM_DESC_BANKED
    jsr tramp_banked_ego_put_suffix
#else
    jsr banked_ego_put_suffix
#endif
    jsr itemdesc_put_stats
    jmp itemdesc_put_sensed_suffix

itemdesc_put_qty_prefix:
    // Any stack shows its count (food, potions, scrolls, flasks, spikes,
    // ammunition stack in one slot).
    lda itemdesc_qty
    cmp #2
    bcc !idqp_done+
    jsr screen_put_decimal
    lda #$20
    jsr hal_screen_put_char
!idqp_done:
    rts

itemdesc_put_sensed_suffix:
    lda itemdesc_flags
    and #IF_IDENTIFIED | IF_SENSED
    cmp #IF_SENSED
    bne !idps_done+
    lda #<itemdesc_sensed_suffix
    ldy #>itemdesc_sensed_suffix
    jsr screen_put_string_ay
!idps_done:
    rts

itemdesc_put_stats:
    // A light's fuel shows whether identified or not (VMS "with %P5 turns
    // of light", Umoria itemDescription): a burnt-out torch looked like a
    // fresh one until 2026-10-26.
    lda itemdesc_ego
    and #ITEM_PAGE_BIT
    sta item_cur_page
    lda itemdesc_item_id
    jsr item_get_category_a
    cmp #ICAT_LIGHT
    bne !idps_not_light+
    jmp !idps_turns+
!idps_not_light:
    tay
    lda itemdesc_flags
    and #IF_IDENTIFIED
    bne !idps_identified+
    rts
!idps_identified:
    tya
    cmp #ICAT_WEAPON
    beq !idps_weapon+
    cmp #ICAT_CLOAK
    beq !idps_armor_tramp+
    cmp #ICAT_ARMOR
    bcc !idps_not_armor+
    cmp #ICAT_BOOTS + 1
    bcc !idps_armor_tramp+
!idps_not_armor:
    cmp #ICAT_RING
    beq !idps_ring+
    cmp #ICAT_AMULET
    beq !idps_amulet_tramp+
    cmp #ICAT_WAND
    bne !idps_not_wand+
    jmp !idps_charges+
!idps_not_wand:
    cmp #ICAT_STAFF
    bne !idps_not_staff+
    jmp !idps_charges+
!idps_not_staff:
    rts
!idps_armor_tramp:
    jmp !idps_armor+
!idps_amulet_tramp:
    jmp !idps_ring_p1+
!idps_weapon:
    lda itemdesc_to_hit
    ora itemdesc_to_dam
    beq !idps_ring_p1+
!idps_weapon_has_bonus:
    lda #$20
    jsr hal_screen_put_char
    lda #$28
    jsr hal_screen_put_char
    lda itemdesc_to_hit
    jsr itemdesc_put_signed
    lda #$2c
    jsr hal_screen_put_char
    lda itemdesc_to_dam
    jsr itemdesc_put_signed
    lda #$29
    jsr hal_screen_put_char
    jmp !idps_ring_p1+
!idps_ring:
    .assert "All rings live on Page 1", ITEM_PAGE_RING_OF_STRENGTH == ITEM_PAGE_BIT && ITEM_PAGE_RING_OF_SLAYING == ITEM_PAGE_BIT, true
    bit item_cur_page
    bvc !idps_ring_done+
    lda itemdesc_to_ac
    bne !idps_ring_ac_has_bonus+
    lda itemdesc_to_hit
    ora itemdesc_to_dam
    bne !idps_weapon-
    jmp !idps_ring_p1+
!idps_ring_done:
    rts
!idps_ring_ac_has_bonus:
    lda #$20
    jsr hal_screen_put_char
    lda #$1b                    // '[' screen code
    jsr hal_screen_put_char
    lda itemdesc_to_ac
    jsr itemdesc_put_signed
    lda #$1d                    // ']' screen code
    jsr hal_screen_put_char
    jmp !idps_ring_p1+          // Ring of WOE carries both AC and stat penalty; 0 on others
!idps_armor:
    lda #$20
    jsr hal_screen_put_char
    lda #$1b                    // '[' screen code
    jsr hal_screen_put_char
    ldy itemdesc_item_id
    jsr item_get_base_ac
    jsr screen_put_decimal
    lda #$2c
    jsr hal_screen_put_char
    lda itemdesc_to_ac
    jsr itemdesc_put_signed
    lda #$1d                    // ']' screen code
    jsr hal_screen_put_char
    // fall through: a crown of the Magi's INT (VMS "(%P1)"); 0 elsewhere
!idps_ring_p1:
    lda itemdesc_p1
    bne !idps_ring_p1_has_bonus+
    rts
!idps_ring_p1_has_bonus:
    lda #$20
    jsr hal_screen_put_char
    lda #$28
    jsr hal_screen_put_char
    lda itemdesc_p1
    jsr itemdesc_put_signed
    lda #$29
    jmp hal_screen_put_char
!idps_charges:
    lda #<itemdesc_charges_str
    ldy #>itemdesc_charges_str
    jmp itemdesc_put_count_suffix
!idps_turns:
    lda #<itemdesc_turns_str
    ldy #>itemdesc_turns_str
itemdesc_put_count_suffix:
    sta zp_ptr0
    sty zp_ptr0_hi
    lda #$20
    jsr hal_screen_put_char
    lda #$28
    jsr hal_screen_put_char
    lda itemdesc_p1
    jsr screen_put_decimal
    lda #$20
    jsr hal_screen_put_char
    jsr hal_screen_put_string
    lda #$29
    jmp hal_screen_put_char

itemdesc_put_signed:
    sta itemdesc_signed
    bmi !idps_negative+
    lda #$2b
    jsr hal_screen_put_char
    lda itemdesc_signed
    jmp screen_put_decimal
!idps_negative:
    lda #$2d
    jsr hal_screen_put_char
    lda itemdesc_signed
    eor #$ff
    clc
    adc #1
    jmp screen_put_decimal

itemdesc_sensed_suffix: .text " (magik)" ; .byte 0
itemdesc_charges_str: .text "charges" ; .byte 0
itemdesc_turns_str: .text "turns" ; .byte 0
#if HAL_PLATFORM_ITEM_DESC_BANKED
:ItemDescDataSegment()
#endif
itemdesc_item_id: .byte 0
itemdesc_qty:     .byte 0
itemdesc_p1:      .byte 0
itemdesc_to_hit:  .byte 0
itemdesc_to_dam:  .byte 0
itemdesc_to_ac:   .byte 0
itemdesc_flags:   .byte 0
itemdesc_ego:     .byte 0
itemdesc_signed:  .byte 0
#if HAL_PLATFORM_ITEM_DESC_BANKED
:ItemDescCodeRestoreSegment()
#endif
