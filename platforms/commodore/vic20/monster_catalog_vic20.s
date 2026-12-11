#importonce
// monster_catalog_vic20.s — VIC-20 UltiMem engine-format monster catalog adapter
//
// Flash Bank 22 (MONSTER.CAT) holds catalog_fields.s + catalog_index.s at $A000+.
// Flash Bank 19 ($B000+, MONSTER.EXT) holds 8 x 279 B Phase 5 SoA extension columns.
// Huffman-encoded catalog names reside in SRAM Bank 21 (VicHuffData) after huffman_data.s.

.segment VicCatalog
#import "../../shared/catalog/catalog_fields.s"
#if !VIC20_P3DCR
#import "../../shared/catalog/catalog_index.s"
#endif
catalog_bank_end:

#if VIC20_P3DCR
.segment VicBlk3Aux
#import "../../shared/catalog/catalog_index.s"
#endif

.segment VicCatalogExt
#import "../../shared/catalog/catalog_ext_fields.s"
catalog_ext_end:

.segment Default

.assert "Catalog fields start at BANKED_DATA_BASE", catalog_fields, BANKED_DATA_BASE
.assert "Catalog fields+index fit 8 KB Flash Bank 22", catalog_bank_end - BANKED_DATA_BASE <= $2000, true
.assert "Extended catalog starts at $B000 in Bank 19", catalog_ext_fields, VIC_MONSTER_EXT_BASE
.assert "Extended catalog fits $B000-$BFFF in Bank 19", catalog_ext_end - VIC_MONSTER_EXT_BASE <= $1000, true
.assert "VicCatalogExt holds 8 contiguous CATALOG_COUNT-byte SoA columns from VIC_MONSTER_EXT_BASE",
    cat_atk2_type == VIC_MONSTER_EXT_BASE &&
    cat_atk2_dice - cat_atk2_type == CATALOG_COUNT &&
    cat_atk2_sides - cat_atk2_dice == CATALOG_COUNT &&
    cat_atk3_type - cat_atk2_sides == CATALOG_COUNT &&
    cat_atk3_dice - cat_atk3_type == CATALOG_COUNT &&
    cat_atk3_sides - cat_atk3_dice == CATALOG_COUNT &&
    cat_spell_flags2 - cat_atk3_sides == CATALOG_COUNT &&
    cat_cdefense - cat_spell_flags2 == CATALOG_COUNT, true

.const CATALOG_NAME_POOL_BASE = PLATFORM_TIER_NAME_POOL_BASE
.const CATALOG_NAME_POOL_END  = PLATFORM_TIER_NAME_POOL_END

.macro CatalogWinBegin() {
}
.macro CatalogWinEnd() {
}
#if VIC20_P3DCR
.macro CatalogMap() {
}
.macro CatalogUnmap() {
}
.macro CatalogFieldRead() {
    jsr p3_catalog_read_ptr0
}
.macro CatalogPoolWrite() {
    sta (zp_ptr1),y
}

// Read 1 byte at (zp_ptr0),y from Bank 4 (P3_BANK_MONCAT) in stateless VicBlk3Aux.
// Preserves: X, Y, C, V, D, I, zp_vol_0/1. Sets N/Z from read byte.
.segment VicBlk3Aux
p3_catalog_read_ptr0:
    php
    sei
    lda zp_vol_0
    pha
    lda zp_vol_1
    pha
    tya
    pha
    clc
    adc zp_ptr0
    sta zp_vol_0
    lda zp_ptr0_hi
    adc #0
    sta zp_vol_1
    lda #P3_BANK_MONCAT
    jsr p3_read_byte
    sta vic_aux_tmp
    pla
    tay
    pla
    sta zp_vol_1
    pla
    sta zp_vol_0
    plp
    lda vic_aux_tmp
    rts
.segment Default
#else
.macro CatalogMap() {
    jsr vic_catalog_map
}
.macro CatalogUnmap() {
    jsr vic_catalog_unmap
}
.macro CatalogFieldRead() {
    lda (zp_ptr0),y
}
.macro CatalogPoolWrite() {
    sta (zp_ptr1),y
}

vic_cat_saved_p:    .byte 0
vic_cat_saved_cfg:  .byte 0
vic_cat_saved_bank: .byte 0
vic_cat_save_x:     .byte 0
vic_cat_save_y:     .byte 0

// vic_catalog_map — Save IRQ I bit + BLK5 state, map Flash Bank 22 (MONSTER.CAT)
// Preserves: A, X, Y, flags
vic_catalog_map:
    php
    sei
    sta vic_cat_save_a
    pla
    and #$04
    sta vic_cat_saved_p
    lda vic_blk5_cfg
    sta vic_cat_saved_cfg
    lda vic_blk5_bank
    sta vic_cat_saved_bank
    lda #VIC_BANK_CATALOG
    jsr vic_set_flash_bank
    lda vic_cat_save_a
    rts

// vic_catalog_unmap — Restore caller BLK5 & IRQ I bit (preserves A, X, Y, N/Z/C/V)
vic_catalog_unmap:
    sta vic_cat_save_a
    stx vic_cat_save_x
    sty vic_cat_save_y
    php
    pla
    and #$fb
    ora vic_cat_saved_p
    pha
    ldx vic_cat_saved_cfg
    ldy vic_cat_saved_bank
    jsr vic_restore_blk5_xy
    ldx vic_cat_save_x
    ldy vic_cat_save_y
    lda vic_cat_save_a
    plp
    rts

vic_cat_save_a: .byte 0
#endif

// ============================================================
// Phase 5 Extended Monster Catalog (MONSTER.EXT in Flash Bank 19 $B000+)
// ============================================================
.const CATALOG_EXT_RECORD_SIZE = 8
.label cat_ext_record = VIC_CAT_EXT_RECORD_BASE

// catalog_fetch_ext — Copy cat_id_lo/hi's 8 SoA extended bytes -> cat_ext_record[0..7]
// Preserves: BLK5, P, Y, and all ZP
.segment VicBlk3Aux
catalog_fetch_ext:
    php
    sei
    tya
    pha
    lda zp_vol_0
    pha
    lda zp_vol_1
    pha
#if !VIC20_P3DCR
    lda vic_blk5_cfg
    pha
    lda vic_blk5_bank
    pha
    lda #VIC_BANK_LEGAL_EXT
    jsr vic_set_flash_bank
#endif
    lda cat_id_lo
    sta zp_vol_0
    lda cat_id_hi
    clc
    adc #>VIC_MONSTER_EXT_BASE
    sta zp_vol_1
    ldx #0
!cfe_loop:
#if VIC20_P3DCR
    stx vic_aux_tmp
    lda #P3_BANK_LEGAL
    jsr p3_read_byte
    ldx vic_aux_tmp
#else
    ldy #0
    lda (zp_vol_0),y
#endif
    sta cat_ext_record,x
    lda zp_vol_0
    clc
    adc #<CATALOG_COUNT
    sta zp_vol_0
    lda zp_vol_1
    adc #>CATALOG_COUNT
    sta zp_vol_1
    inx
    cpx #CATALOG_EXT_RECORD_SIZE
    bcc !cfe_loop-
#if !VIC20_P3DCR
    pla
    tay
    pla
    tax
    jsr vic_restore_blk5_xy
#endif
    pla
    sta zp_vol_1
    pla
    sta zp_vol_0
    pla
    tay
    plp
    rts
.segment Default
