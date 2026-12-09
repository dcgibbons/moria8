#importonce
// memory.s — VIC-20 UltiMem 8 MB memory map and hardware registers.
// Authority: docs/VIC20_MEMORY_CONTRACT.md.

#import "hal/memory_bank_consts.s"
#import "hal/entropy_consts.s"
#import "hal/lifecycle_policy.s"
#import "hal/sound_consts.s"
#import "hal/layout.s"

// ============================================================
// UltiMem Hardware Registers ($9FF0-$9FFF)
// ============================================================
.const ULTIMEM_CFG1         = $9ff1
.const ULTIMEM_CFG2         = $9ff2
.const ULTIMEM_RAM_BANK_LO  = $9ff4
.const ULTIMEM_RAM_BANK_HI  = $9ff5
.const ULTIMEM_BLK1_BANK_LO = $9ff8
.const ULTIMEM_BLK1_BANK_HI = $9ff9
.const ULTIMEM_BLK2_BANK_LO = $9ffa
.const ULTIMEM_BLK2_BANK_HI = $9ffb
.const ULTIMEM_BLK3_BANK_LO = $9ffc
.const ULTIMEM_BLK3_BANK_HI = $9ffd
.const ULTIMEM_BLK5_BANK_LO = $9ffe
.const ULTIMEM_BLK5_BANK_HI = $9fff

// Verified UltiMem 2-bit block modes:
//   %00 = unmapped, %01 = Flash ROM, %10 = R/O SRAM, %11 = R/W SRAM
.const ULTIMEM_CFG1_RUN     = $03   // RAM123 = R/W SRAM; IO2/IO3 unmapped
.const ULTIMEM_CFG2_ROM     = $7f   // BLK1..3 = R/W SRAM; BLK5 = Flash ROM
.const ULTIMEM_CFG2_SRAM    = $ff   // BLK1..3 + BLK5 = R/W SRAM

// ============================================================
// Flash & SRAM Bank Assignments (8 KB windows at $A000-$BFFF)
// ============================================================
.const VIC_BANK_BOOT        = 0     // Flash: 'A0CBM' boot, 4x8 fonts, TITLE, LICENSE, SOURCE-OFFER
.const VIC_BANK_BLK3_MAIN   = 3     // SRAM: VicBlk3Main ($6000-$7FFF default BLK3 bank)
.const VIC_BANK_BLK3_MON    = 4     // Flash/SRAM: VicBlk3Monster ($6000-$7FFF monster-turn bank)
.const VIC_BANK_BLK3_AUX    = 18    // Flash/SRAM: VicBlk3Aux ($6000-$7FFF shared cold engine bank)
.const VIC_BANK_RUNTIME     = 5     // Flash/SRAM: VicRuntime ($A000-$BFFF default OVL_NONE + shared cold bank)
.const VIC_BANK_OVERLAY_BASE = 6    // Flash/SRAM: Overlays 1..10 (Banks 6..15), Home+Title (16), Storage (17)
.const VIC_BANK_LEGAL_EXT   = 19    // Flash: LEGALUI ($A000) + MONSTER.EXT ($B000); SRAM 19: LEGALUI
.const VIC_BANK_AUXDATA     = 20    // Flash/SRAM: VicAuxData
.const VIC_BANK_HUFFDATA    = 21    // Flash/SRAM: VicHuffData + catalog_names
.const VIC_BANK_CATALOG     = 22    // Flash: MONSTER.CAT (read-only)
.const VIC_BANK_ITEM_CAT    = 23    // Flash: ITEM.CAT ('ITM2', read-only)

// Flash Persistence Sectors (independent 64 KB S29GL064N/AM29F040 sectors 3..7)
.const VIC_FLASH_SAVE_BANK_0 = 24   // Sector 3 ($30000): Cart Save Slot 0
.const VIC_FLASH_SAVE_BANK_1 = 32   // Sector 4 ($40000): Cart Save Slot 1
.const VIC_FLASH_SAVE_BANK_2 = 40   // Sector 5 ($50000): Cart Save Slot 2
.const VIC_FLASH_SAVE_BANK_3 = 48   // Sector 6 ($60000): Cart Save Slot 3
.const VIC_FLASH_HOF_BANK    = 56   // Sector 7 ($70000): VC.HALL.FAME

// Dedicated SRAM work banks
.const VIC_SRAM_RECALL      = 24    // Writable recall[279] (1,116 B at $A000-$A45B)
.const VIC_SRAM_SAVEBUF     = 25    // 8 KB Save V3 staging buffer ($A000-$BFFF)

// ============================================================
// Fixed Address Regions ($0000-$FFFF)
// ============================================================
.const FLOOR_ITEM_BASE      = $0400 // RAM123: 42 floor items (256 B)
.const FLOOR_ITEM_END       = $04ff
.const CREATURE_BASE        = $0500 // RAM123: transient scratch (256 B)
.const CREATURE_END         = $05ff
.const DUNGEON_GEN_DOOR_SCAN_BASE    = hal_layout_dungeon_door_scan_base
.const DUNGEON_GEN_DOOR_SCAN_LIMIT   = hal_layout_dungeon_door_scan_limit
.const PLATFORM_HD_DECODE_BUF_BASE   = $0580
.const PLATFORM_HD_DECODE_BUF_LIMIT  = $05c0
.const PLATFORM_ITEM_NAME_DECODE_BUF_BASE = $0200
.const PLATFORM_PIW_VISIBLE_SLOTS_BASE    = $0230
.const PLATFORM_PM_SPELL_LIST_BASE        = $0246
.const PLATFORM_LTB_SCRATCH_BASE          = $024f
.const PLATFORM_CHEST_SCRATCH_BASE        = $0251
.const PLATFORM_COMBAT_MSG_BUF_BASE       = $05c0
.const PLATFORM_NF_DIGIT_BUF_BASE         = $05ea
.const PLATFORM_MD_QUEUE_BASE             = $05f2
.const PLATFORM_CREATURE_NAME_BUF_BASE    = $03ce
.const VIC_CAT_EXT_RECORD_BASE            = $03ee

.const SCREEN_RAM           = $0600 // vic_char_shadow (40x24 = 960 B)
.const SCREEN_SHADOW_END    = $09bf
#if VIC20_P3DCR
.const VIC_LOW_TRAMP_BASE   = $09c0 // VicLowTramp ($09C0-$0FBF = 1,536 B on +3dcr)
.const VIC_LOW_TRAMP_LIMIT  = $0fc0
.const VIC_BOUNCE_BUF_BASE  = $0fc0 // 64 B bounce ($0FC0-$0FFF)
#else
.const VIC_LOW_TRAMP_BASE   = $0b00 // VicLowTramp ($0B00-$0EFF = 1,024 B)
.const VIC_LOW_TRAMP_LIMIT  = $0f00
.const VIC_BOUNCE_BUF_BASE  = $0f00 // 256-byte page bounce buffer
#endif

// Internal VIC-20 Video RAM ($1000-$1FFF) & Color RAM ($9400-$94EF)
.const VIC_SCREEN_MATRIX    = $1000 // 20x12 = 240 B ($10..$FF)
.const VIC_BITMAP_BASE      = $1100 // 240 x 16 B = 3,840 B (160x192 bitmap)
.const DUNGEON_GEN_SCAN_SCRATCH_BASE = VIC_BITMAP_BASE
.const DUNGEON_GEN_SCAN_SCRATCH_SIZE = 1024
.const DUNGEON_GEN_SCAN_SCRATCH_END  = DUNGEON_GEN_SCAN_SCRATCH_BASE + DUNGEON_GEN_SCAN_SCRATCH_SIZE - 1
.const VIC_HW_COLOR_RAM     = $9400 // 240 nibbles ($9400-$94EF)
.const VIC_KERNAL_STATUS    = $90   // KERNAL serial I/O ST status byte
.const VIC_KERNAL_LA        = $b8   // KERNAL active logical file number (LA)
.const VIC_KERNAL_BLNSW     = $cc   // KERNAL cursor blink disable flag

// Permanently mapped BLK1..3 ($2000-$7FFF)
.const PLATFORM_TIER_NAME_POOL_BASE = $2000 // 32 x 32 B = 1,024 B active species names
.const PLATFORM_TIER_NAME_POOL_END  = $23ff
.const VIC_RESIDENT_BASE    = $2400 // Default resident image ($2400-$5FFF = 15,360 B)
.const VIC_RESIDENT_LIMIT   = $6000
.const VIC_BLK3_BASE        = $6000 // Banked BLK3 window ($6000-$7FFF = 8,192 B, Banks 3, 4, 18)
.const VIC_BLK3_LIMIT       = $8000

// Banked BLK5 windows ($A000-$BFFF)
.const BANKED_DATA_BASE     = $a000
.const BANKED_DATA_END      = $bfff
.const MAP_BASE             = $a000 // SRAM Bank 20: 80x48 = 3,840 B ($A000-$AEFF)
.const MAP_END              = $aeff
.const VIC_AUXDATA_BASE     = $af00 // SRAM Bank 20: VicAuxData ($AF00-$BFFF = 4,352 B)
.const VIC_AUXDATA_LIMIT    = $c000
.const VIC_MONSTER_EXT_BASE = $b000 // Inside Flash Bank 19

// Bank 0 fixed asset offsets
.const VIC_FONT_LEFT_BASE   = $a800
.const VIC_FONT_RIGHT_BASE  = $ac00
.const VIC_TITLE_ART_BASE   = $b000
.const VIC_LICENSE_BASE     = $b400
.const VIC_SRCOFFER_BASE    = $b600
.const VIC_BOOT_DESC_BASE   = $b900

// Compatibility no-op macros for shared Commodore/6502 code
.macro BankOutKernal() {}
.macro BankInKernal() {}

// Shared memory-layout assertions
.assert "SCREEN_RAM starts after CREATURE_BASE", SCREEN_RAM, CREATURE_END + 1
.assert "VicLowTramp starts after SCREEN_RAM", VIC_LOW_TRAMP_BASE >= SCREEN_SHADOW_END + 1, true
.assert "VicLowTramp fits before bounce buffer", VIC_LOW_TRAMP_BASE < VIC_LOW_TRAMP_LIMIT && VIC_LOW_TRAMP_LIMIT == VIC_BOUNCE_BUF_BASE, true
.assert "Catalog name pool starts at $2000", PLATFORM_TIER_NAME_POOL_BASE, $2000
.assert "VicResident starts right after catalog name pool", VIC_RESIDENT_BASE, PLATFORM_TIER_NAME_POOL_END + 1
.assert "Banked MAP_BASE + VicAuxData pack Bank 20 ($A000-$BFFF)", MAP_BASE == BANKED_DATA_BASE && VIC_AUXDATA_BASE == MAP_END + 1 && VIC_AUXDATA_LIMIT == BANKED_DATA_END + 1, true
.assert "Floor items fit 256 bytes", FLOOR_ITEM_END - FLOOR_ITEM_BASE + 1, 256
.assert "Door scan stays below Huffman decode scratch", DUNGEON_GEN_DOOR_SCAN_BASE == CREATURE_BASE && DUNGEON_GEN_DOOR_SCAN_LIMIT <= PLATFORM_HD_DECODE_BUF_BASE, true
.assert "Dungeon-gen scan scratch fits VIC bitmap", DUNGEON_GEN_SCAN_SCRATCH_END <= $1fff, true
