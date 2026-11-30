// config.s — Plus/4 configuration

.const KERNAL_REV = $ff80

#import "hal/entropy_consts.s"
#import "hal/lifecycle_policy.s"
#import "hal/storage_title_name.s"

.const PLATFORM_COMBAT_MSG_BUF_SIZE = 42
#if PLUS4_PRODUCT_OVERLAY_RUNTIME
// The product parks the item-name decode buffer, the inventory picker's slot
// list and the spell list in BASIC's line-input buffer $0200-$0258 (BASIC is
// gone after startup; the game never reads keyboard lines through CHRIN) to
// free bytes below MAP_BASE.
#define PLATFORM_ITEM_NAME_BUF_LOW
#define PLATFORM_LIST_BUFS_LOW
#define PLATFORM_SCRATCH_BUFS_IN_PAGE2
#define PLATFORM_NF_DIGIT_BUF_EXTERNAL
#endif
.const PLATFORM_ITEM_NAME_DECODE_BUF_BASE = $0200
.const PLATFORM_PIW_VISIBLE_SLOTS_BASE = PLATFORM_ITEM_NAME_DECODE_BUF_BASE + 48
.const PLATFORM_PM_SPELL_LIST_BASE = PLATFORM_PIW_VISIBLE_SLOTS_BASE + 22
.assert "Low scratch buffers stay in $0200-$0258", PLATFORM_PM_SPELL_LIST_BASE + 9 <= $0259, true
// High-RAM scratch in Plus4HighBss ($DF7F-$DFE4, 102 B, visible in play under
// $FF3F and zeroed at boot by plus4_high_bss_init), after the 127 B disk item
// catalog window/index ($DF00-$DF7E), leaving $DFE5-$DFFF (27 B) spare.
.const PLUS4_HIGH_SCRATCH_BASE         = $df7f
.const PLATFORM_COMBAT_MSG_BUF_BASE    = PLUS4_HIGH_SCRATCH_BASE
.const PLATFORM_CREATURE_NAME_BUF_BASE = PLATFORM_COMBAT_MSG_BUF_BASE + PLATFORM_COMBAT_MSG_BUF_SIZE
.const PLATFORM_LTB_SCRATCH_BASE       = PLATFORM_CREATURE_NAME_BUF_BASE + 32
.const PLATFORM_MD_QUEUE_BASE          = PLATFORM_LTB_SCRATCH_BASE + 2
.const PLATFORM_CHEST_SCRATCH_BASE     = PLATFORM_MD_QUEUE_BASE + 1 + 3 * 4
.const PLATFORM_NF_DIGIT_BUF_BASE      = PLATFORM_CHEST_SCRATCH_BASE + 5
.const PLUS4_HIGH_SCRATCH_END          = PLATFORM_NF_DIGIT_BUF_BASE + 8
.assert "Plus/4 high-RAM scratch stays in $DF00-$DFFF", PLUS4_HIGH_SCRATCH_BASE >= $df00 && PLUS4_HIGH_SCRATCH_END <= $e000, true
#define PLATFORM_GET_INFRA_RANGE_INLINE
#define PLATFORM_COPY_DEATH_SOURCE
#if !PLUS4_CARTRIDGE
#define PLATFORM_REQUIRES_MEDIA_PROBE
#endif
.const PLATFORM_RESIDENT_PLAY = "Default"
.const PLATFORM_HD_DECODE_BUF_BASE = $033c
.const PLATFORM_HD_DECODE_BUF_LIMIT = $0400

.const MACHINE_C64  = $00
.const MACHINE_C128 = $80
.const MACHINE_PLUS4 = $40

.const COLUMNS_40 = $00
.const COLUMNS_80 = $80

detect_machine:
    lda #MACHINE_PLUS4
    sta zp_machine_type
    lda #COLUMNS_40
    sta zp_column_mode
    rts

#if PLUS4_CARTRIDGE
#import "cartridge_copy.s"
.label hal_asset_load_prg_header = cart_load_prg
.label hal_asset_load_title = cart_load_title
#else
kernal_load:
    jmp $ffd5

.label hal_asset_load = kernal_load

.macro AssetLoad() {
    jsr hal_asset_load
}

hal_asset_load_prg_header:
    jsr plus4_kernal_setnam
    lda #2
    ldx program_device
    ldy #1                  // Use PRG header address
    jsr plus4_kernal_setlfs
    lda #0
    ldx #$00
    ldy #$e0
    jsr plus4_kernal_load
    php
    lda #2
    jsr plus4_kernal_close
    jsr plus4_kernal_clrchn
    plp
    php
    pla
    sta asset_load_save_p
    lda asset_load_save_p
    pha
    plp
    rts

hal_asset_load_title:
    lda #hal_storage_title_name_len
    ldx #<hal_storage_title_name
    ldy #>hal_storage_title_name
    jsr plus4_kernal_setnam
    lda #2
    ldx program_device
    ldy #0                  // Use caller destination at MAP_BASE
    jsr plus4_kernal_setlfs
    lda #0
    ldx #<MAP_BASE
    ldy #>MAP_BASE
    jsr plus4_kernal_load
    php
    lda #2
    jsr plus4_kernal_close
    jsr plus4_kernal_clrchn
    plp
    php
    pla
    sta asset_load_save_p
    lda asset_load_save_p
    pha
    plp
    rts

hal_asset_close_channel:
    :EnterKernal()
    lda #2
    jsr $ffc3               // CLOSE
    jsr $ffcc               // CLRCHN
    :ExitKernal()
    rts

asset_load_save_p: .byte 0
#endif

.const DEATH_ALIVE   = $00
.const DEATH_CHEST_NEEDLE = $F7
.const DEATH_CHEST_EXPLOSION = $F8
.const DEATH_TRAP_PIT      = $F9
.const DEATH_TRAP_ARROW    = $FA
.const DEATH_TRAP_DART     = $FB
.const DEATH_TRAP_ROCKFALL = $FC
.const DEATH_CURSED  = $FD
.const DEATH_POISON  = $FE
.const DEATH_STARVE  = $FF

mmu_safe_map_read_ptr0:
    lda (zp_ptr0),y
    rts

mmu_safe_map_write_ptr0:
    sta (zp_ptr0),y
    rts

mmu_safe_map_read_ptr1:
    lda (zp_ptr1),y
    rts

mmu_safe_map_write_ptr1:
    sta (zp_ptr1),y
    rts

mmu_safe_db_read_ptr0:
    lda (zp_ptr0),y
    rts

mmu_safe_db_write_ptr0:
    sta (zp_ptr0),y
    rts

mmu_safe_db_read_ptr1:
    lda (zp_ptr1),y
    rts

mmu_safe_db_write_ptr1:
    sta (zp_ptr1),y
    rts

db_bulk_enter:
    rts

db_bulk_exit:
    rts
