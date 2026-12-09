#importonce
// item_cat_p3.s — Native Bank-5 Uncompressed 'ITM2' ITEM.CAT Engine (+3dcr)
//
// Bank 5 holds uncompressed binary tables + 590 x 16-bit string pointers
// at $A000-$BFFF, remaining NUL-terminated strings at $6400-$7FFF, and
// native Bank-5 reader/copier routines in P3Bank5Code ($6000-$63FF).
// Preserves the exact public API & register contracts of core/6502/item_catalog.s.

.const P3_ICAT_BASE      = $a000
.const P3_ICAT_RECORDS   = P3_ICAT_BASE + ITMCAT_OFF_RECORDS
.const P3_ICAT_COSTS     = P3_ICAT_BASE + ITMCAT_OFF_COSTS
.const P3_ICAT_WEIGHTS   = P3_ICAT_BASE + ITMCAT_OFF_WEIGHTS
.const P3_ICAT_DMGS      = P3_ICAT_BASE + ITMCAT_OFF_DMGS
.const P3_ICAT_WDS       = P3_ICAT_BASE + ITMCAT_OFF_WDS
.const P3_ICAT_FLAGS     = P3_ICAT_BASE + ITMCAT_OFF_FLAGS
.const P3_ICAT_BONUSES   = P3_ICAT_BASE + ITMCAT_OFF_BONUSES
.const P3_ICAT_EFFECTS   = P3_ICAT_BASE + ITMCAT_OFF_EFFECTS
.const P3_ICAT_EGOS      = P3_ICAT_BASE + ITMCAT_OFF_EGOS
.const P3_ICAT_STR_PTRS  = P3_ICAT_BASE + ITMCAT_OFF_BLK_INDEX

.assert "icat_flags_0..icat_ego_cost_hi are 11 contiguous bytes", icat_ego_cost_hi - icat_flags_0, 10

// ============================================================
// Bank 0 Public Entrypoints (Default segment)
// ============================================================
.segment Default

p3_icat_save_x: .byte 0
p3_icat_save_y: .byte 0

// Call Bank 5 native routine following JSR (.word target) under SEI.
// Preserves caller X, Y, I-bit, and zp_vol_0/1 across the bank switch.
p3_icat_bank5_call:
    php
    sei
    stx p3_icat_save_x
    sty p3_icat_save_y
    lda zp_vol_0
    pha
    lda zp_vol_1
    pha
    tsx
    lda $0104,x
    sta zp_vol_0
    lda $0105,x
    sta zp_vol_1
    clc
    lda zp_vol_0
    adc #2
    sta $0104,x
    lda zp_vol_1
    adc #0
    sta $0105,x
    ldy #1
    lda (zp_vol_0),y
    tax
    iny
    lda (zp_vol_0),y
    tay
    lda #P3_BANK_ITEMCAT
    jsr p3_call_bank_a
    pla
    sta zp_vol_1
    pla
    sta zp_vol_0
    ldx p3_icat_save_x
    ldy p3_icat_save_y
    plp
    rts

item_cat_select_id:        :BankedBlk3MainCall(item_cat_select_id_body)
item_cat_get_cost:         :BankedBlk3MainCall(item_cat_get_cost_body)
item_cat_get_weight:       :BankedBlk3MainCall(item_cat_get_weight_body)
item_cat_get_dmg_packed:   :BankedBlk3MainCall(item_cat_get_dmg_packed_body)
item_cat_get_effects:      :BankedBlk3MainCall(item_cat_get_effects_body)
item_cat_get_ego:          :BankedBlk3MainCall(item_cat_get_ego_body)
item_cat_decode_item:      :BankedBlk3MainCall(item_cat_decode_item_body)
item_cat_decode_flavour:   :BankedBlk3MainCall(item_cat_decode_flavour_body)
item_cat_decode_ego:       :BankedBlk3MainCall(item_cat_decode_ego_body)

// item_cat_get_missile_type — Pure cached-record read. Output: A = 0, 1..3, $81..$83. Preserves X, Y.
item_cat_get_missile_type:
    lda icat_rec_3
    asl
    rol
    rol
    and #$03
    sta p3_tmp
    lda icat_rec_1
    and #ITMCAT_REC_AMMO_BIT
    ora p3_tmp
    rts

// ============================================================
// Bank 0 Wrappers (VicBlk3Main — 0 copy pages during gameplay)
// ============================================================
.segment VicBlk3Main

item_cat_select_id_body:
    ldy #0
    bit item_cur_page
    bvc !ics_p0+
    clc
    adc #ITEM_PAGE_SIZE
    bcc !ics_p0+
    iny
!ics_p0:
    sta icat_sel_lo
    sty icat_sel_hi
    cmp icat_cached_lo
    bne !ics_load+
    tya
    cmp icat_cached_hi
    bne !ics_load+
    rts
!ics_load:
    lda icat_sel_lo
    sta icat_cached_lo
    sta p3_arg0
    lda icat_sel_hi
    sta icat_cached_hi
    sta p3_arg1
    jsr p3_icat_bank5_call
    .word p3_b5_select_rec
    ldy #3
!ics_cp:
    lda p3_arg0,y
    sta icat_rec_0,y
    dey
    bpl !ics_cp-
    rts

item_cat_get_cost_body:
    lda icat_rec_0
    and #ITMCAT_REC_COST_MASK
    sta p3_arg0
    jsr p3_icat_bank5_call
    .word p3_b5_get_cost
    lda p3_arg0
    sta icat_cost_lo
    ldy p3_arg1
    sty icat_cost_hi
    rts

item_cat_get_weight_body:
    lda icat_rec_1
    and #ITMCAT_REC_WD_MASK
    sta p3_arg0
    jsr p3_icat_bank5_call
    .word p3_b5_get_weight
    lda p3_arg0
    sta icat_weight_lo
    ldy p3_arg1
    sty icat_weight_hi
    rts

item_cat_get_dmg_packed_body:
    lda icat_rec_1
    and #ITMCAT_REC_WD_MASK
    sta p3_arg0
    jsr p3_icat_bank5_call
    .word p3_b5_get_dmg
    lda p3_arg0
    sta icat_dmg_dice
    ldy p3_arg1
    sty icat_dmg_sides
    asl
    asl
    asl
    asl
    sta p3_tmp
    tya
    and #$0f
    ora p3_tmp
    rts

item_cat_get_effects_body:
    lda icat_rec_2
    sta p3_arg0
    php
    sei
    jsr p3_icat_bank5_call
    .word p3_b5_get_effects
    ldy #8
!icge_cp:
    lda P3_STACK_BUF,y
    sta icat_flags_0,y
    dey
    bpl !icge_cp-
    plp
    rts

item_cat_get_ego_body:
    cmp #0
    beq !icgeo_zero+
    cmp #EGO_COUNT + 1
    bcs !icgeo_zero+
    sec
    sbc #1
    sta p3_arg0
    php
    sei
    jsr p3_icat_bank5_call
    .word p3_b5_get_ego
    ldy #10
!icgeo_cp:
    lda P3_STACK_BUF,y
    sta icat_flags_0,y
    dey
    bpl !icgeo_cp-
    plp
    rts
!icgeo_zero:
    lda #0
    ldy #10
!icgeo_clr:
    sta icat_flags_0,y
    dey
    bpl !icgeo_clr-
    rts

item_cat_decode_item_body:
    ldy #0
    bit item_cur_page
    bvc !icdi_go+
    clc
    adc #ITEM_PAGE_SIZE
    bcc !icdi_go+
    iny
!icdi_go:
    sta p3_arg0
    sty p3_arg1
    jmp !icde_call+

item_cat_decode_ego_body:
    sec
    sbc #1
    cmp #EGO_COUNT
    bcc !icde_ok+
    lda #0
    sta item_name_decode_buf
    beq !icde_ptr+
!icde_ok:
    clc
    adc #<ITMCAT_STR_BASE_EGO
    sta p3_arg0
    lda #>ITMCAT_STR_BASE_EGO
    adc #0
    sta p3_arg1
    jmp !icde_call+

item_cat_decode_flavour_body:
    clc
    adc #<ITMCAT_STR_BASE_FLAV
    sta p3_arg0
    lda #>ITMCAT_STR_BASE_FLAV
    adc #0
    sta p3_arg1
!icde_call:
    jsr p3_icat_bank5_call
    .word p3_b5_decode_str
!icde_ptr:
    lda #<item_name_decode_buf
    sta zp_ptr0
    lda #>item_name_decode_buf
    sta zp_ptr0_hi
    rts

// ============================================================
// Bank 5 Native Engine ($6000-$63FF): Direct Table & String Readers
// Bank 5 $6400-$7FFF + $A000-$BFFF active. Touches only Bank 5, ZP, $0100-$03FF.
// ============================================================
.segment P3Bank5Code

.macro B5Ptr2(base16) {
    ldy #0
    sty zp_vol_1
    asl
    rol zp_vol_1
    clc
    adc #<base16
    sta zp_vol_0
    lda zp_vol_1
    adc #>base16
    sta zp_vol_1
}

// p3_b5_select_rec: p3_arg0/1 = 9-bit id -> p3_arg0..3 = 4 record bytes
p3_b5_select_rec:
    lda p3_arg1
    sta zp_vol_1
    lda p3_arg0
    asl
    rol zp_vol_1
    asl
    rol zp_vol_1
    clc
    adc #<P3_ICAT_RECORDS
    sta zp_vol_0
    lda zp_vol_1
    adc #>P3_ICAT_RECORDS
    sta zp_vol_1
    ldy #3
!pb5_sr:
    lda (zp_vol_0),y
    sta p3_arg0,y
    dey
    bpl !pb5_sr-
    rts

// p3_b5_get_cost: p3_arg0 = cost_idx -> p3_arg0/1 = 16-bit cost
p3_b5_get_cost:
    lda p3_arg0
    :B5Ptr2(P3_ICAT_COSTS)
p3_b5_read_2:
    ldy #0
    lda (zp_vol_0),y
    sta p3_arg0
    iny
    lda (zp_vol_0),y
    sta p3_arg1
    rts

// p3_b5_get_weight: p3_arg0 = wd_idx -> p3_arg0/1 = weight
p3_b5_get_weight:
    lda p3_arg0
    :B5Ptr2(P3_ICAT_WDS)
    ldy #0
    lda (zp_vol_0),y
    :B5Ptr2(P3_ICAT_WEIGHTS)
    jmp p3_b5_read_2

// p3_b5_get_dmg: p3_arg0 = wd_idx -> p3_arg0/1 = dice, sides
p3_b5_get_dmg:
    lda p3_arg0
    :B5Ptr2(P3_ICAT_WDS)
    ldy #1
    lda (zp_vol_0),y
    :B5Ptr2(P3_ICAT_DMGS)
    jmp p3_b5_read_2

// p3_b5_get_ego: p3_arg0 = ego_id - 1 (0..54) -> P3_STACK_BUF[0..10]
p3_b5_get_ego:
    lda p3_arg0
    asl
    clc
    adc p3_arg0
    tax
    lda P3_ICAT_EGOS,x
    sta p3_arg0
    lda P3_ICAT_EGOS + 1,x
    sta P3_STACK_BUF + 9
    lda P3_ICAT_EGOS + 2,x
    sta P3_STACK_BUF + 10
    // Fall through into p3_b5_get_effects

// p3_b5_get_effects: p3_arg0 = eff_idx -> P3_STACK_BUF[0..8]
p3_b5_get_effects:
    lda p3_arg0
    :B5Ptr2(P3_ICAT_EFFECTS)
    ldy #0
    lda (zp_vol_0),y
    tax                             // flags_idx
    iny
    lda (zp_vol_0),y
    sta p3_arg1                     // bonus_idx

    lda #0
    sta zp_vol_1
    txa
    asl
    rol zp_vol_1
    asl
    rol zp_vol_1
    clc
    adc #<P3_ICAT_FLAGS
    sta zp_vol_0
    lda zp_vol_1
    adc #>P3_ICAT_FLAGS
    sta zp_vol_1
    ldy #3
!pb5_fl:
    lda (zp_vol_0),y
    sta P3_STACK_BUF,y
    dey
    bpl !pb5_fl-

    lda #0
    sta zp_vol_1
    lda p3_arg1
    asl
    rol zp_vol_1
    asl
    rol zp_vol_1
    clc
    adc p3_arg1
    bcc !pb5_bnc+
    inc zp_vol_1
    clc
!pb5_bnc:
    adc #<P3_ICAT_BONUSES
    sta zp_vol_0
    lda zp_vol_1
    adc #>P3_ICAT_BONUSES
    sta zp_vol_1
    ldy #4
!pb5_bn:
    lda (zp_vol_0),y
    sta P3_STACK_BUF + 4,y
    dey
    bpl !pb5_bn-
    rts

// p3_b5_decode_str: p3_arg0/1 = str_id (0..589) -> NUL string in item_name_decode_buf ($0200-$022F)
p3_b5_decode_str:
    lda p3_arg1
    sta zp_vol_1
    lda p3_arg0
    asl
    rol zp_vol_1
    clc
    adc #<P3_ICAT_STR_PTRS
    sta zp_vol_0
    lda zp_vol_1
    adc #>P3_ICAT_STR_PTRS
    sta zp_vol_1
    ldy #0
    lda (zp_vol_0),y
    tax
    iny
    lda (zp_vol_0),y
    sta zp_vol_1
    stx zp_vol_0
    ldy #0
!pb5_ds_lp:
    lda (zp_vol_0),y
    sta item_name_decode_buf,y
    beq !pb5_ds_done+
    iny
    cpy #ITEM_NAME_DECODE_BUF_SIZE - 1
    bcc !pb5_ds_lp-
    lda #0
    sta item_name_decode_buf,y
!pb5_ds_done:
    rts

p3_bank5_end:
.assert "P3Bank5Code fits $6000-$63FF", p3_bank5_end <= $6400, true
