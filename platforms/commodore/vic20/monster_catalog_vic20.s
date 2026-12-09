#importonce
// monster_catalog_vic20.s — VIC-20 UltiMem engine-format monster catalog adapter
//
// Flash Bank 22 (MONSTER.CAT) holds catalog_fields.s + catalog_index.s at $A000+.
// Flash Bank 19 ($B000+, MONSTER.EXT) holds 279 x 8 B Phase 5 extension records.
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

// catalog_fetch_ext — Copy cat_id_lo/hi's 8 extended bytes -> cat_ext_record[0..7]
// Preserves: BLK5, P, Y, and all ZP
.segment VicBlk3Aux
catalog_fetch_ext:
    php
    sei
    tya
    pha
#if VIC20_P3DCR
    lda zp_vol_0
    pha
    lda zp_vol_1
    pha
    lda cat_id_hi
    sta zp_vol_1
    lda cat_id_lo
    asl
    rol zp_vol_1
    asl
    rol zp_vol_1
    asl
    rol zp_vol_1
    sta zp_vol_0
    lda zp_vol_1
    ora #>VIC_MONSTER_EXT_BASE
    sta zp_vol_1
    ldx #0
!cfe_p3_loop:
    stx vic_aux_tmp
    lda #P3_BANK_LEGAL
    jsr p3_read_byte
    ldx vic_aux_tmp
    sta cat_ext_record,x
    inc zp_vol_0
    inx
    cpx #CATALOG_EXT_RECORD_SIZE
    bcc !cfe_p3_loop-
    pla
    sta zp_vol_1
    pla
    sta zp_vol_0
    pla
    tay
    plp
    rts
#else
    lda vic_blk5_cfg
    pha
    lda vic_blk5_bank
    pha
    lda #VIC_BANK_LEGAL_EXT
    jsr vic_set_flash_bank
    lda cat_id_hi
    sta !cfe_lda+ + 2
    lda cat_id_lo
    asl
    rol !cfe_lda+ + 2
    asl
    rol !cfe_lda+ + 2
    asl
    rol !cfe_lda+ + 2
    sta !cfe_lda+ + 1
    lda !cfe_lda+ + 2
    ora #>VIC_MONSTER_EXT_BASE
    sta !cfe_lda+ + 2
    ldx #CATALOG_EXT_RECORD_SIZE - 1
!cfe_copy:
!cfe_lda:
    lda VIC_MONSTER_EXT_BASE,x
    sta cat_ext_record,x
    dex
    bpl !cfe_copy-
    pla
    tay
    pla
    tax
    jsr vic_restore_blk5_xy
    pla
    tay
    plp
    rts
#endif
.segment Default
