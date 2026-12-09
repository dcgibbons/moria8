#importonce
// config.s — VIC-20 UltiMem configuration, scratch layout, and ROM asset loader

#import "hal/entropy_consts.s"
#import "hal/lifecycle_policy.s"
#import "hal/storage_title_name.s"

.const PLATFORM_COMBAT_MSG_BUF_SIZE = 42
#define PLATFORM_ITEM_NAME_BUF_LOW
#define PLATFORM_LIST_BUFS_LOW
#define PLATFORM_SCRATCH_BUFS_IN_PAGE2
#define PLATFORM_NF_DIGIT_BUF_EXTERNAL
#define PLATFORM_GET_INFRA_RANGE_INLINE
#define PLATFORM_COPY_DEATH_SOURCE

.assert "Page-2 scratch fits $0200-$0258", PLATFORM_CHEST_SCRATCH_BASE + 5 <= $0259, true
.assert "Cassette-tail creature scratch fits $03CE-$03FF", PLATFORM_CREATURE_NAME_BUF_BASE >= $0340 && VIC_CAT_EXT_RECORD_BASE + 8 <= $0400, true
.assert "RAM123 scratch fits $0580-$05FF", PLATFORM_MD_QUEUE_BASE + 13 <= $0600, true

.const MACHINE_VIC20 = $20

.const COLUMNS_40 = $00

detect_machine:
    lda #MACHINE_VIC20
    sta zp_machine_type
    lda #COLUMNS_40
    sta zp_column_mode
    rts

#if !VIC20_P3DCR
// ============================================================
// Cartridge Asset & Title Loader HAL (Flash Bank 0 -> RAM)
// ============================================================
hal_asset_load:
hal_asset_load_prg_header:
hal_asset_close_channel:
    clc
    rts

// Load 1,024 B title art stream from Flash Bank 0 $B000 -> SRAM Bank 20 MAP_BASE ($A000)
// Output: C = 0 (always succeeds). Preserves: caller BLK5 & IRQ mask. Clobbers: A, X, Y.
hal_asset_load_title:
    php
    sei
    lda vic_blk5_cfg
    pha
    lda vic_blk5_bank
    pha
    ldx #0
!halt_loop:
    txa
    clc
    adc #>VIC_TITLE_ART_BASE
    sta !halt_rd+ + 2
    lda #VIC_BANK_BOOT
    jsr vic_set_flash_bank
    ldy #0
!halt_rd:
    lda $b000,y
    sta VIC_BOUNCE_BUF_BASE,y
    iny
    bne !halt_rd-
    txa
    clc
    adc #>MAP_BASE
    sta !halt_wr+ + 2
    lda #VIC_BANK_AUXDATA
    jsr vic_set_sram_bank
    ldy #0
!halt_wr_src:
    lda VIC_BOUNCE_BUF_BASE,y
!halt_wr:
    sta $a000,y
    iny
    bne !halt_wr_src-
    inx
    cpx #4
    bcc !halt_loop-
    pla
    tay
    pla
    tax
    jsr vic_restore_blk5_xy
    plp
    clc
    rts
#endif

.const DEATH_ALIVE           = $00
.const DEATH_CHEST_NEEDLE    = $f7
.const DEATH_CHEST_EXPLOSION = $f8
.const DEATH_TRAP_PIT        = $f9
.const DEATH_TRAP_ARROW      = $fa
.const DEATH_TRAP_DART       = $fb
.const DEATH_TRAP_ROCKFALL   = $fc
.const DEATH_CURSED          = $fd
.const DEATH_POISON          = $fe
.const DEATH_STARVE          = $ff

// DB accessors (memory_bank.s owns mmu_safe_map_* for SRAM Bank 20)
.label mmu_safe_db_read_ptr1  = mmu_safe_map_read_ptr1
.label mmu_safe_db_write_ptr1 = mmu_safe_map_write_ptr1
