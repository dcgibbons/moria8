#define HAL_PLATFORM_LEGAL_VIEWER
// main.s — Resident image & UltiMem 8 MB banked overlay orchestration for VIC-20
//
// Memory map (docs/VIC20_MEMORY_CONTRACT.md):
//   $0600-$09BF : SCREEN_RAM    (vic_char_shadow 40x24)
//   $09C0-$0AFF : spare RAM123  (320 B before VicLowTramp)
//   $0B00-$0EFF : VicLowTramp   (vic.lowtramp — always mapped low RAM123)
//   $2000-$23FF : Catalog Name Pool (32 x 32 B)
//   $2400-$5FFF : Default       (moria8.res.prg — always mapped BLK1..2 SRAM 1..2)
//   $6000-$7FFF : BLK3 8 KB window:
//     Bank 3     : VicBlk3Main    (vic.blk3main — default BLK3 bank + overlay host)
//     Bank 4     : VicBlk3Monster (vic.blk3mon  — swapped only during monster AI/attack)
//     Bank 18    : VicBlk3Aux     (vic.blk3aux  — shared cold engine bank)
//   $A000-$BFFF : BLK5 8 KB window:
//     Bank 5     : VicRuntime  (vic.bank — default OVL_NONE + shared cold bank)
//     Banks 6-15 : Overlays 1..10 (ovl.start .. ovl.chest)
//     Bank 16    : HomeOverlay ($A000-$AFFF) + TitleOverlay ($B000-$BFFF)
//     Bank 17    : StorageOverlay ($A000-$BFFF)
//     Bank 19    : LegalOverlay ($A000-$AFFF) + MONSTER.EXT ($B000-$BFFF Flash)
//     Bank 20    : MAP_BASE ($A000-$AEFF) + VicAuxData ($AF00-$BFFF, vic.auxdata)
//     Bank 21    : VicHuffData (vic.huffdata + catalog_names)
//     Bank 22    : VicCatalog  (monster.cat Flash)
//     Bank 23    : ITEM.CAT    (item.cat Flash)

#define HAL_PLATFORM_MONSTER_CATALOG
#define HAL_PLATFORM_ITEM_CAT_CUSTOM
#define HAL_PLATFORM_RECALL_CUSTOM
#define HAL_PLATFORM_EFF_ITEM_P1_EXTERNAL
#define HAL_PLATFORM_EFF_ITEM_EXTENDED_EXTERNAL
#define PLATFORM_PRODUCT_OVERLAY_RUNTIME
#define STORAGE_STATUS_HELPER
#define HELP_TITLE_EXTERNAL
#define SAVE_IN_STORAGE_OVERLAY
#define MSG_HISTORY_IN_AUX

// Cold evictions matching the 13-overlay product architecture
#define STORE_RUNTIME_DATA_EXTERNAL
#define STORE_INVENTORY_DATA_EXTERNAL
#define SPELL_CLASS_DATA_EXTERNAL
#define SPELL_HELPER_TABLES_EXTERNAL
#define WELCOME_STR_EXTERNAL
#define GAME_LOOP_NAV_STRINGS_EXTERNAL
#define GAME_LOOP_NO_STAIRS_STR_EXTERNAL
#define CMB_WINNER_STR_EXTERNAL
#define PLAYER_CHARGEN_EXTERNAL
#define PLAYER_STAT_HELPERS_EXTERNAL
#define PLAYER_PFLAGS_EXTERNAL
#define UI_CHAR_BG_EXTERNAL
#define UI_CHAR_MODAL_EXTERNAL
#define DOOR_OPEN_CLOSE_EXTERNAL
#define DOOR_PICK_EXTERNAL
#define DOOR_PICK_CO_LOCATED
#define TRAP_TRIGGER_EXTERNAL
#define TRAP_DAMAGE_EXTERNAL
#define CALC_DIG_EXTERNAL
#define CALC_DIG_CO_LOCATED
#define ITEM_SPAWN_EXTERNAL
#define ITEM_DROP_EXTERNAL
#define HAL_PLATFORM_ITEM_PICKUP_OVERLAY
#define PLAYER_ITEM_SELECT_EXTERNAL
#define ITEM_REFRESH_KNOWN_EXTERNAL
#define ITEM_REFRESH_KNOWN_CO_LOCATED
#define HELP_CMD_BODY_EXTERNAL
#define STARTING_KIT_EXTERNAL
#define LOAD_RESUME_RESET_EXTERNAL
#define EFF_FIND_DOORS_EXTERNAL
#define EFF_IDENTIFY_PROMPT_EXTERNAL
#define EFF_DETECT_EVIL_EXTERNAL
#define RECALL_VIEW_OVERLAYED
#define HAL_PLATFORM_MONSTER_TURN_TRAMPOLINE
#define GAME_LOOP_LOW_DATA_EXTERNAL
#define PRESS_KEY_STR_EXTERNAL
#define EFF_FEAR_TIMER_EXTERNAL
#define EFF_DETECT_TIMER_EXTERNAL
#define MAT_SCENE_DIRTY_EXTERNAL
#define HAL_PLATFORM_CHEST_LOOT_RESTORE_OVERLAY
#define HAL_PLATFORM_VP_LOOP_INVALIDATE_OVERLAY
#define LEVELUP_MAGIC_PENDING_EXTERNAL
#define PLAYER_MAGIC_BROWSE_EXTERNAL
#define EFF_FIND_TRAPS_EXTERNAL
#define WIZARD_WALL_WALK_EXTERNAL
#define INV_ADD_EXTERNAL
#define COMBAT_COMMON_HELPERS_EXTERNAL
#define COMBAT_STRINGS_EXTERNAL
#define CMB_IN_WAY_EXTERNAL
#define STORE_CHECK_CAT_DUPLICATED
#define ITEMDESC_STORE_SLOT_DUPLICATED
#define HAL_PLATFORM_ITEM_CAT_BANKED
#define HAL_PLATFORM_MONSTER_CATALOG_BANKED
#define HAL_PLATFORM_PLAYER_CODE_BANKED
#define HAL_PLATFORM_DUNGEON_LOS_BANKED
#define HAL_PLATFORM_RECALL_CODE_BANKED
#define HAL_PLATFORM_ITEM_DESC_BANKED
#if VIC20_P3DCR
#define HAL_PLATFORM_PLAYER_HOT_SEARCH_IN_MAIN
#define HAL_PLATFORM_PLAYER_HOT_COMBAT_IN_MAIN
#define HAL_PLATFORM_RECALL_IN_MAIN
#define HAL_PLATFORM_MONSTER_MAGIC_IN_AUX
#define HAL_PLATFORM_ITEM_PICKUP_IN_MAIN
#define HAL_PLATFORM_STATUS_DRAW_NATIVE
#define HAL_PLATFORM_MSG_NATIVE_WRAP
#define HAL_PLATFORM_MSG_PRINT_BANKED
#define HAL_PLATFORM_MONSTER_STATE_RESIDENT
#define HAL_SCREEN_FULL_CLEAR_USES_BULK
#define HAL_PLATFORM_DUNGEON_LOS_IN_RUNTIME
#define HAL_PLATFORM_ITEM_CAT_IN_MAIN
#define HAL_PLATFORM_ITEM_CAT_NATIVE
#define HAL_PLATFORM_HUFFMAN_NATIVE
#define HAL_PLATFORM_ITEM_DESC_IN_MAIN
#define HAL_PLATFORM_STAT_BONUS_INLINE
#define HAL_PLATFORM_UNDEAD_PICK_BANKED
#define HAL_PLATFORM_MONSTER_AI_SPLIT
#define HAL_PLATFORM_MONSTER_SPAWN_IN_AUX
#define HAL_MEMORY_MAP_ROW_HELPER_ENABLED
#define HAL_LAYOUT_DUNGEON_GEN_ROW_BATCHED_MAP
#define HAL_PLATFORM_GENERATION_BUSY_NATIVE
#define HAL_PLATFORM_SAVE_SLOT_NATIVE_COLS
#define HAL_PLATFORM_RENDER_MOVE_BEFORE_AI
#define HAL_PLATFORM_INPUT_POLL_TICK
#endif

.if (!cmdLineVars.containsKey("OVL_OUT")) {
    .error "OVL_OUT is required; generated files belong under build/"
}
.eval var OVL_OUT = cmdLineVars.get("OVL_OUT")

#if VIC20_P3DCR
.segmentdef P3FixedA          [outPrg=OVL_OUT + "/p3.fixeda",   start=$0334, min=$0334, max=$03cd]
.segmentdef P3FixedB          [outPrg=OVL_OUT + "/p3.fixedb",   start=$0293, min=$0293, max=$0313]
.segmentdef VicLowTramp       [outPrg=OVL_OUT + "/vic.lowtramp", start=$09c0, min=$09c0, max=$0fbf]
.segmentdef P3Bank1Code       [outPrg=OVL_OUT + "/p3.bank1",    start=$a000, min=$a000, max=$a7ff]
.segmentdef P3Bank2Code       [outPrg=OVL_OUT + "/p3.bank2",    start=$0900, min=$0900, max=$0fff]
.segmentdef P3Bank3Code       [outPrg=OVL_OUT + "/p3.bank3",    start=$0400, min=$0400, max=$0fff]
.segmentdef P3Bank5Code       [outPrg=OVL_OUT + "/p3.bank5",    start=$6000, min=$6000, max=$63ff]
#else
.segmentdef VicLowTramp       [outPrg=OVL_OUT + "/vic.lowtramp", start=$0b00, min=$0b00, max=$0eff]
#endif
.segmentdef VicBlk3Main       [outPrg=OVL_OUT + "/vic.blk3main", start=$6000, min=$6000, max=$7fff]
.segmentdef VicBlk3Monster    [outPrg=OVL_OUT + "/vic.blk3mon",  start=$6000, min=$6000, max=$7fff]
.segmentdef VicBlk3Aux        [outPrg=OVL_OUT + "/vic.blk3aux",  start=$6000, min=$6000, max=$7fff]
.segmentdef VicRuntime        [outPrg=OVL_OUT + "/vic.bank",     start=$a000, min=$a000, max=$bfff]
.segmentdef StartupOverlay    [outPrg=OVL_OUT + "/ovl.start",    start=$a000, min=$a000, max=$bfff]
.segmentdef TownOverlay       [outPrg=OVL_OUT + "/ovl.town",     start=$a000, min=$a000, max=$bfff]
.segmentdef DeathOverlay      [outPrg=OVL_OUT + "/ovl.death",    start=$a000, min=$a000, max=$bfff]
.segmentdef DungeonGenOverlay [outPrg=OVL_OUT + "/ovl.gen",      start=$a000, min=$a000, max=$bfff]
.segmentdef HelpOverlay       [outPrg=OVL_OUT + "/ovl.help",     start=$a000, min=$a000, max=$bfff]
.segmentdef UiOverlay         [outPrg=OVL_OUT + "/ovl.ui",       start=$a000, min=$a000, max=$bfff]
.segmentdef ItemActionsOverlay[outPrg=OVL_OUT + "/ovl.items",    start=$a000, min=$a000, max=$bfff]
.segmentdef SpellOverlay      [outPrg=OVL_OUT + "/ovl.spell",    start=$a000, min=$a000, max=$bfff]
.segmentdef ModalMiscOverlay  [outPrg=OVL_OUT + "/ovl.modal",    start=$a000, min=$a000, max=$bfff]
.segmentdef ChestOverlay      [outPrg=OVL_OUT + "/ovl.chest",    start=$a000, min=$a000, max=$bfff]
.segmentdef HomeOverlay       [outPrg=OVL_OUT + "/ovl.home",     start=$a000, min=$a000, max=$afff]
.segmentdef StorageOverlay    [outPrg=OVL_OUT + "/ovl.storage",  start=$a000, min=$a000, max=$bfff]
.segmentdef TitleOverlay      [outPrg=OVL_OUT + "/ovl.title",    start=$b000, min=$b000, max=$bfff]
.const LEGAL_BASE  = $a000
.const LEGAL_LIMIT = $b000
.segmentdef LegalOverlay      [outPrg=OVL_OUT + "/legalui",      start=$a000, min=$a000, max=$afff]
.segmentdef VicCatalogExt     [outBin=OVL_OUT + "/monster.ext",  start=$b000, min=$b000, max=$bfff]
.segmentdef VicAuxData        [outPrg=OVL_OUT + "/vic.auxdata",  start=$af00, min=$af00, max=$bfff]
.segmentdef VicHuffData       [outPrg=OVL_OUT + "/vic.huffdata", start=$a000, min=$a000, max=$bfff]
.segmentdef VicCatalog        [outPrg=OVL_OUT + "/monster.cat",  start=$a000, min=$a000, max=$bfff]

#import "../common/save_slot_policy.s"
#import "../../../core/6502/zeropage.s"
#import "memory.s"

// ============================================================
// Banked segment placement macros consumed by core/6502/
// ============================================================
.macro HuffmanDataSegment() {
    .segment VicHuffData
}
.macro AuxDataSegment() {
    .segment VicAuxData
}
.macro MsgHistorySegment() {
    .segment VicAuxData
}
.macro MsgHistoryRestoreSegment() {
    .segment Default
}
.macro PlayerCastSegment() {
    .segment SpellOverlay
}
.macro PlayerCastRestoreResidentSegment() {
    .segment VicBlk3Main
}
.macro PmHelpersSegment() {
    .segment SpellOverlay
}
.macro PmHelpersRestoreSegment() {
    .segment VicBlk3Main
}
.macro ItemInitIdentSegment() {
    .segment StorageOverlay
}
.macro ItemInitIdentRestoreSegment() {
    .segment Default
}
.macro WizardGenExecSegment() {
    .segment ModalMiscOverlay
}
.macro WizardGenExecRestoreSegment() {
    .segment VicBlk3Main
}
.macro RecallViewBodySegment() {
    .segment DeathOverlay
}
.macro RecallViewBodyRestoreSegment() {
    .segment VicBlk3Main
}
.macro ChestRouteSegment() {
    .segment VicBlk3Main
}
.macro ChestRouteRestoreSegment() {
    .segment VicBlk3Main
}
.macro ResidentItemsSegment() {
    .segment Default
}
.macro ResidentWorldSegment() {
    .segment Default
}
.macro ResidentPlaySegment() {
    .segment VicBlk3Main
}
#define REPEAT_PARSE_SEGMENT_CUSTOM
.macro RepeatParseSegment() {
    .segment StartupOverlay
}
.macro RepeatParseRestoreSegment() {
    .segment VicBlk3Main
}
#define REPEAT_ARM_SEGMENT_CUSTOM
#define REPEAT_ARM_USE_TRAMPOLINE
.macro RepeatArmSegment() {
    .segment SpellOverlay
}
.macro RepeatArmRestoreSegment() {
    .segment StartupOverlay
}
.macro BankedBlk3Call(target) {
    jsr vic_call_blk3_aux
    .word target
    rts
}
.macro BankedBlk3MainCall(target) {
    jsr vic_call_blk3_main
    .word target
    rts
}
.macro BankedRuntimeCall(target) {
    jsr vic_call_runtime
    .word target
    rts
}
#if VIC20_P3DCR
.macro ItemCatCodeSegment()        { .segment VicBlk3Main }
.macro ItemCatCodeRestoreSegment() { .segment Default }
.macro MonsterCatalogCodeSegment()        { .segment VicBlk3Aux }
.macro MonsterCatalogCodeRestoreSegment() { .segment Default }
.macro PlayerDataSegment()        { .segment Default }
.macro PlayerCodeSegment()        { .segment VicBlk3Aux }
.macro PlayerHotSearchSegment()   { .segment VicBlk3Main }
.macro PlayerCodeRestoreSegment() { .segment Default }
.macro DungeonLosCodeSegment()    { .segment VicRuntime }
.macro DungeonLosCodeRestoreSegment() { .segment Default }
.macro RecallCodeSegment()        { .segment VicBlk3Main }
.macro RecallViewCodeSegment()    { .segment VicBlk3Aux }
.macro RecallCodeRestoreSegment() { .segment Default }
.macro ItemDescCodeSegment()        { .segment VicBlk3Main }
.macro ItemDescDataSegment()        { .segment Default }
.macro ItemDescCodeRestoreSegment() { .segment Default }
#else
.macro ItemCatCodeSegment()        { .segment VicBlk3Aux }
.macro ItemCatCodeRestoreSegment() { .segment Default }
.macro MonsterCatalogCodeSegment()        { .segment VicBlk3Aux }
.macro MonsterCatalogCodeRestoreSegment() { .segment Default }
.macro PlayerDataSegment()        { .segment Default }
.macro PlayerCodeSegment()        { .segment VicBlk3Aux }
.macro PlayerCodeRestoreSegment() { .segment Default }
.macro DungeonLosCodeSegment()    { .segment VicBlk3Aux }
.macro DungeonLosCodeRestoreSegment() { .segment Default }
.macro RecallCodeSegment()        { .segment VicBlk3Aux }
.macro RecallCodeRestoreSegment() { .segment Default }
.macro ItemDescCodeSegment()        { .segment VicBlk3Aux }
.macro ItemDescDataSegment()        { .segment Default }
.macro ItemDescCodeRestoreSegment() { .segment Default }
#endif

// ============================================================
// Resident Entry at $2400 (boot.s unpacks VicResident and jumps here)
// ============================================================
.pc = VIC_RESIDENT_BASE "Program"

entry_bootstrap:
    jmp entry_main

// ============================================================
// Core ZP, Banking, Legal, Storage, Screen, Input
// ============================================================
.encoding "screencode_mixed"

#if VIC20_P3DCR
#import "memory_bank_p3.s"
#else
#import "memory_bank.s"
#endif
.segment VicBlk3Main
#import "legal.s"
#import "storage.s"
#import "hal/storage.s"
#import "config.s"
.segment Default
#import "screen.s"
#import "../../../core/6502/color.s"
#import "services.s"
#import "input.s"
#import "../../../core/6502/math.s"
#import "../../../core/6502/rng.s"
#import "../../../core/6502/tables.s"
#import "../../../core/6502/item_defs.s"
#import "../../../core/6502/recall_defs.s"
.macro PflagsSegment() {
    .segment ModalMiscOverlay
}
.macro PflagsRestoreSegment() {
    .segment VicBlk3Aux
}
#define PLAYER_GAIN_STAT_HELPERS_EXTERNAL
#import "../../../core/6502/player.s"
#undef PLAYER_GAIN_STAT_HELPERS_EXTERNAL
#import "../../../core/6502/ui_messages.s"
.segment VicRuntime
#define STATUS_TEXT_SEGMENT_CUSTOM
.macro StatusTextSegment() { .segment VicBlk3Main }
.macro StatusTextRestoreSegment() { .segment VicRuntime }
#import "../../../core/6502/ui_status.s"
#if VIC20_P3DCR
.segment VicLowTramp
#import "../../../core/6502/generation_busy_api.s"
#endif
.segment Default
#import "../../../core/6502/generation_busy.s"
#if VIC20_P3DCR
.segment VicLowTramp
#else
.segment VicBlk3Main
#endif
#import "../../../core/6502/stat_display.s"
.segment Default
#import "sound.s"
#import "../../../core/6502/huffman.s"
.segment VicHuffData
#if HAL_PLATFORM_MONSTER_CATALOG
#import "../../shared/catalog/catalog_names.s"
#endif
vic_huffdata_end:
.assert "VicHuffData fits 8 KB Bank 21", vic_huffdata_end - BANKED_DATA_BASE <= $2000, true
.segment Default

#import "../../../core/6502/dungeon_data.s"
#define CMD_JAM_EXTERNAL
#define CMD_JAM_SEGMENT_CUSTOM
.macro CmdJamSegment() {
    .segment ChestOverlay
}
.macro CmdJamRestoreSegment() {
    .segment Default
}
.macro DoorPickSegment() {
    .segment ChestOverlay
}
.macro DoorPickRestoreSegment() {
    .segment Default
}
#define DISARM_COMMAND_EXTERNAL
#define DISARM_HELPERS_EXTERNAL
.macro ChestSearchSegment() {
    .segment VicBlk3Main
}
.macro ChestSearchRestoreSegment() {
    .segment Default
}
#define CHEST_ROUTING_ENABLED
#define PLACE_SECRETS_EXTERNAL
#define PICKER_IN_CHEST_OVERLAY
#define PICK_ITEM_TYPE_DIRECT_ONLY
#import "../../../core/6502/dungeon_features.s"
#import "../../../core/6502/chest_search.s"
#undef DISARM_HELPERS_EXTERNAL
#undef DISARM_COMMAND_EXTERNAL
#import "../../../core/6502/monster.s"

// Monster catalog (Flash Bank 22 fields+index, Flash Bank 19 MONSTER.EXT, SRAM Bank 21 names)
#import "monster_catalog_vic20.s"
#define CATALOG_RECALL_EXTERNAL
#define CATALOG_RECALL_SEGMENT_CUSTOM
.macro CatalogRecallSegment() {
    .segment VicBlk3Aux
}
.macro CatalogRecallRestoreSegment() {
    .segment VicBlk3Aux
}
#import "../../../core/6502/monster_catalog.s"
#undef CATALOG_RECALL_SEGMENT_CUSTOM
#import "../../../core/6502/tier_manager.s"

// Overlay constants matching UltiMem Banks 6..17 (overlay_load in memory_bank.s; Bank 16 splits Home/Title)
.const OVL_NONE        = 0
.const OVL_STARTUP     = 1
.const OVL_TOWN        = 2
.const OVL_DEATH       = 3
.const OVL_DUNGEON_GEN = 4
.const OVL_HELP        = 5
.const OVL_UI          = 6
.const OVL_ITEMS       = 7
.const OVL_SPELL       = 8
.const OVL_MODAL_MISC  = 9
.const OVL_CHEST       = 10
.const OVL_HOME        = 11
.const OVL_STORAGE     = 12
.const OVL_TITLE       = 13

overlay_invalidate:
    lda #OVL_NONE
    jmp overlay_load_no_kernal

.segment Default
#import "../../../core/6502/player_save.s"
#import "../../../core/6502/element_resist.s"
#import "../../../core/6502/tohit_roll.s"
#if VIC20_P3DCR
.segment VicRuntime
#else
.segment VicBlk3Monster
#endif
#import "../../../core/6502/monster_ai.s"
.segment Default
#import "../../../core/6502/scene_dirty.s"
#import "../../../core/6502/scene_mat_tile.s"
#import "../../../core/6502/scene_force.s"
.segment Default
#import "../../../core/6502/recall.s"
#import "../../../core/6502/los_trace.s"

#if VIC20_P3DCR
.segment VicBlk3Aux
#else
.segment VicBlk3Monster
#endif
#define MONSTER_BREATH_OVERLAY
#define MONSTER_BREATH_SPLIT
#define MONSTER_BREATH_TWO_STEP
#define BREATH_FLOOR_VULN_TRAMPOLINE
#define MONSTER_BREATH_INVEN_USES_VULN_TRAMP
#define UNDEAD_PICK_SEGMENT_CUSTOM
#if VIC20_P3DCR
.macro UndeadPickWrapperSegment() { .segment Default }
.macro UndeadPickSegment() { .segment VicBlk3Aux }
.macro UndeadPickRestoreSegment() { .segment VicBlk3Aux }
.macro MonsterStateResidentSegment() { .segment VicLowTramp }
.macro MonsterMagicStateRestore()    { .segment VicBlk3Aux }
#else
.macro UndeadPickSegment() { .segment Default }
.macro UndeadPickRestoreSegment() { .segment VicBlk3Monster }
#endif
#import "../../../core/6502/monster_magic.s"
#undef UNDEAD_PICK_SEGMENT_CUSTOM
.segment Default

.macro ChestSummonsSegment() {
#if VIC20_P3DCR
    .segment VicLowTramp
#else
    .segment VicBlk3Main
#endif
}
.macro ChestSummonsRestoreSegment() {
    .segment Default
}
#define ROLL_ENCHANTMENT_SEGMENT_CUSTOM
.macro RollEnchantmentSegment() {
    .segment ChestOverlay
}
.macro RollEnchantmentRestoreSegment() {
    .segment Default
}
#define RE_EQUIP_SEGMENT_CUSTOM
.macro ReEquipSegment() {
    .segment ChestOverlay
}
.macro ReEquipRestoreSegment() {
    .segment Default
}
.macro ItemPickupSegment() {
#if VIC20_P3DCR
    .segment VicRuntime
#else
    .segment ItemActionsOverlay
#endif
}
.macro ItemPickupRestoreSegment() {
    .segment Default
}
.label re_equip_entry = re_equip
#import "../../../core/6502/item.s"
#if VIC20_P3DCR
#import "item_cat_p3.s"
#endif

.segment VicBlk3Main
#import "../../../core/6502/chest_summons.s"
.segment Default
.macro ChestLootSegment() {
    .segment ChestOverlay
}
.macro ChestLootRestoreSegment() {
    .segment Default
}
.macro ChestFixtureSegment() {
    .segment UiOverlay
}
.macro ChestFixtureRestoreSegment() {
    .segment Default
}
#import "../../../core/6502/chest_loot.s"
.segment VicBlk3Main
#define PLAYER_ITEM_COMMANDS_EXTERNAL
#define ITEM_ACTIONS_OVERLAY_EXTERNAL
#import "../../../core/6502/player_items.s"
#undef PLAYER_ITEM_COMMANDS_EXTERNAL
#import "../../../core/6502/spell_data.s"
#define SPELL_EFFECTS_INCLUDE_IDENTIFY
#define EFF_SCALE_ELEM_SEGMENT_CUSTOM
.macro EffScaleElemSegment() {
    .segment Default
}
.macro EffScaleElemRestoreSegment() {
    .segment VicBlk3Main
}
#define WALL_TO_MUD_SEGMENT_CUSTOM
.macro WallToMudSegment() {
    .segment SpellOverlay
}
.macro WallToMudRestoreSegment() {
    .segment VicBlk3Main
}
#import "../../../core/6502/spell_effects.s"
#undef WALL_TO_MUD_SEGMENT_CUSTOM
#undef EFF_SCALE_ELEM_SEGMENT_CUSTOM
#undef SPELL_EFFECTS_INCLUDE_IDENTIFY
#import "../../../core/6502/player_magic_state.s"
#import "../../../core/6502/player_magic_state_ops.s"
#import "../../../core/6502/player_magic.s"
.segment Default

#if VIC20_P3DCR
.segment VicRuntime
#import "dungeon_render.s"
.segment Default
old_view_x:   .byte 0
old_view_y:   .byte 0
old_player_x: .byte 0
old_player_y: .byte 0
viewport_update:
    jsr vic_call_runtime
    .word vic_viewport_update_rt
    rts
render_viewport:
    jsr vic_call_runtime
    .word vic_render_viewport_rt
    rts
render_single_tile:
    jsr vic_call_runtime
    .word vic_render_single_tile_rt
    rts
render_local_area:
    jsr vic_call_runtime
    .word vic_render_local_area_rt
    rts
#else
.segment VicBlk3Monster
#import "dungeon_render.s"
.segment Default
old_view_x:   .byte 0
old_view_y:   .byte 0
old_player_x: .byte 0
old_player_y: .byte 0
viewport_update:
    jsr vic_call_runtime
    .word vic_viewport_update_rt
    rts
render_viewport:
    jsr vic_call_blk3_mon
    .word vic_render_viewport_rt
    rts
render_single_tile:
    jsr vic_call_blk3_mon
    .word vic_render_single_tile_rt
    rts
render_local_area:
    jsr vic_call_blk3_mon
    .word vic_render_local_area_rt
    rts
#endif
.segment Default
#import "../../../core/6502/dungeon_los.s"
.segment VicBlk3Main
.macro PlayerMoveRestoreResidentSegment() {
    .segment VicBlk3Main
}
#define WALKABLE_TABLE_SEGMENT_CUSTOM
.macro PlayerMoveWalkableSegment() {
    .segment Default
}
.macro PlayerMoveLookSegment() {
#if VIC20_P3DCR
    .segment VicRuntime
#else
    .segment ModalMiscOverlay
#endif
}
#if VIC20_P3DCR
#define PLAYER_LOOK_SEGMENT_CUSTOM
#else
#define PLAYER_LOOK_EXTERNAL
#endif
#import "../../../core/6502/player_move.s"
#undef PLAYER_LOOK_SEGMENT_CUSTOM
#undef WALKABLE_TABLE_SEGMENT_CUSTOM
.segment VicRuntime
#import "../../../core/6502/player_run.s"
.segment Default
#define PMU_TURN_FEEDBACK_EXTERNAL
#import "../../../core/6502/combat.s"
#undef PMU_TURN_FEEDBACK_EXTERNAL
levelup_magic_pending: .byte 0
cmb_the_str:           .text " the " ; .byte 0
cmb_period:            .byte $2e, 0
cmb_in_way_str:        .text " is in your way!" ; .byte 0
cmb_the_cap_str:       .text "The " ; .byte 0
combat_msg_monster_in_way:           :BankedBlk3MainCall(combat_msg_monster_in_way_body)
combat_calc_melee_total_tohit_bonus: :BankedBlk3MainCall(combat_calc_melee_total_tohit_bonus_body)
combat_add_damage_bonus:             :BankedBlk3MainCall(combat_add_damage_bonus_body)
combat_append_blow_summary:          :BankedBlk3MainCall(combat_append_blow_summary_body)
.segment VicBlk3Main
cmb_you_str:           .text "You " ; .byte 0
cmb_hit_str:           .text "hit" ; .byte 0
cmb_miss_str:          .text "miss" ; .byte 0
cmb_kill_str:          .text "have slain" ; .byte 0
cmb_shudders_str:      .text " shudders." ; .byte 0
cmb_dissolves_str:     .text " dissolves!" ; .byte 0
combat_msg_monster_in_way_body:
    jsr monster_get_ptr
    ldy #MX_TYPE
    lda (zp_ptr0),y
    sta cmb_type
    lda #<cmb_in_way_str
    ldy #>cmb_in_way_str
    jmp combat_msg_monster_suffix
combat_calc_melee_total_tohit_bonus_body:
    lda player_data + PL_TOHIT
    sta cmb_total_tohit
    lda inv_item_id + EQUIP_WEAPON
    cmp #FI_EMPTY
    beq !ccmt_unarmed+
    lda wield_missile_type
    bne !ccmt_done+
    lda wield_weight_lo
    ora wield_weight_hi
    beq !ccmt_unarmed+
    lda player_data + PL_STR_CUR
    ldx #15
    jsr math_multiply
    lda zp_math_a
    sec
    sbc wield_weight_lo
    tay
    lda zp_math_b
    sbc wield_weight_hi
    bcs !ccmt_done+
    cmp #$ff
    bne !ccmt_cap_pen+
    tya
    bmi !ccmt_apply_pen+
!ccmt_cap_pen:
    lda #$80
!ccmt_apply_pen:
    clc
    adc cmb_total_tohit
    sta cmb_total_tohit
    rts
!ccmt_unarmed:
    lda cmb_total_tohit
    sec
    sbc #3
    sta cmb_total_tohit
!ccmt_done:
    rts
combat_add_damage_bonus_body:
    lda player_data + PL_TODMG
    bmi !cadb_neg+
    clc
    adc cmb_damage
    bcc !cadb_store+
    lda #255
    bne !cadb_store+
!cadb_neg:
    clc
    adc cmb_damage
    bpl !cadb_store+
    lda #0
!cadb_store:
    sta cmb_damage
    rts
combat_append_blow_summary_body:
    lda cmb_blow_count
    cmp #2
    bcs !cabs_do+
    rts
!cabs_do:
    lda cmb_buf_idx
    beq !cabs_append+
    dec cmb_buf_idx
!cabs_append:
    lda #$20
    jsr combat_append_char
    lda #$28
    jsr combat_append_char
    lda cmb_hit_count
    jsr combat_append_decimal
    lda #$2f
    jsr combat_append_char
    lda cmb_blow_count
    jsr combat_append_decimal
    lda #$29
    jsr combat_append_char
    lda #$2e
    jsr combat_append_char
    jsr combat_clamp_msg_idx
    ldx cmb_buf_idx
    lda #0
    sta combat_msg_buf,x
    rts
.segment VicBlk3Main
#import "../../../core/6502/projectile.s"
.macro MonsterAttackRestoreSegment() { .segment VicBlk3Monster }
.segment VicBlk3Monster
#import "../../../core/6502/monster_attack.s"
.segment Default
#import "../../../core/6502/turn_render_state.s"
#import "../../../core/6502/turn_data.s"
.segment VicRuntime
#import "../../../core/6502/turn.s"
.segment VicBlk3Main
#import "../../../core/6502/inv_add.s"
#import "../../../core/6502/store_data.s"
#import "../../../core/6502/store_hot_data.s"
#import "../../../core/6502/runtime_ui_strings.s"
#import "../common/compat/io_kernal_consts.s"
#define SAVE_STATE_SEGMENT_CUSTOM
.macro SaveStateResidentSegment() { .segment VicBlk3Main }
.macro SaveStateRestoreSegment() { .segment StorageOverlay }
#define SAVE_PROBE_SEGMENT_CUSTOM
.macro SaveProbeResidentSegment() { .segment VicBlk3Main }
.macro SaveProbeRestoreSegment() { .segment StorageOverlay }
.segment StorageOverlay
#import "../../shared/save.s"
#import "../common/save_slot_menu.s"
.segment VicBlk3Main
#import "hal/storage_policy.s"
#import "../../../core/6502/wizard.s"
.const RECALL_VIEW_OVL = OVL_DEATH
#define DISARM_COMMAND_EXTERNAL
#define ROLL_TOOL_EGO_SEGMENT_CUSTOM
.macro RollToolEgoSegment() {
    .segment VicRuntime
}
.macro RollToolEgoRestoreSegment() {
    .segment VicBlk3Main
}
#if VIC20_P3DCR
#define GAME_LOOP_RELOC_SEGMENT_CUSTOM
.macro GameLoopRelocSegment() {
    .segment Default
}
.macro GameLoopRelocRestoreSegment() {
    .segment VicBlk3Main
}
#endif
#import "../../../core/6502/game_loop.s"
#if VIC20_P3DCR
#undef GAME_LOOP_RELOC_SEGMENT_CUSTOM
#endif
#undef ROLL_TOOL_EGO_SEGMENT_CUSTOM
#undef DISARM_COMMAND_EXTERNAL

// Resident cold item description formatter (called from multiple $A000 overlays)
.segment Default
#import "../../../core/6502/item_desc_banked.s"

// Externalized low data required across Default + VicBlk3Monster + Overlays
.segment Default
eff_fear_timer:          .byte 0
eff_detect_timer:        .byte 0
mat_scene_dirty:         .byte 0
mat_force_new_dirty:     .byte 0
light_tick_counter:      .byte 0
wizard_wall_walk_enabled: .byte 0
wizard_wall_walk_active:
    lda zp_game_flags
    and #GAME_FLAG_WIZARD
    beq !wwa_off+
    lda wizard_wall_walk_enabled
    rts
!wwa_off:
    lda #0
    rts

press_key_str:           .text "Press any key" ; .byte 0
winner_save_blocked_str: .text "Winner: Shift+Q to claim victory." ; .byte 0
slain_str:               .text "You have been slain." ; .byte 0
death_source_saved:      .byte 0
recall_prompt_str:       .text "Recall which? " ; .byte 0
recall_query_sc:         .byte 0
recall_last_sc:          .byte 0
recall_last_idx:         .byte 0
run_input_armed:         .byte 0
auto_rest_active:        .byte 0
ptep_temp:               .byte 0
ego_tool_prefix_gnomish: .text "Gnomish " ; .byte 0
ego_tool_prefix_orcish:  .text "Orcish " ; .byte 0
ego_tool_prefix_dwarven: .text "Dwarven " ; .byte 0
tool_ego_prefix_lo:
    .byte <ego_tool_prefix_orcish,  <ego_tool_prefix_dwarven
    .byte <ego_tool_prefix_gnomish, <ego_tool_prefix_dwarven
tool_ego_prefix_hi:
    .byte >ego_tool_prefix_orcish,  >ego_tool_prefix_dwarven
    .byte >ego_tool_prefix_gnomish, >ego_tool_prefix_dwarven

// Cross-bank BLK3 bridges (Default <-> VicBlk3Main Bank 3 <-> VicBlk3Monster Bank 4)
tramp_monster_ai_tick:
#if VIC20_P3DCR
    jsr vic_call_runtime
#else
    jsr vic_call_blk3_mon
#endif
    .word monster_ai_tick
    rts
#if VIC20_P3DCR
mon_ai_can_cast_bridge:
    ldx zp_mon_type
    lda cr_spell_chance,x
    and #MS_FREQ_MASK
    beq !tmcc_no+
    jsr vic_call_blk3_aux
    .word monster_can_cast
    rts
!tmcc_no:
    clc
    rts
mon_ai_pick_spell_bridge:
    jsr vic_call_blk3_aux
    .word monster_pick_spell
    rts
mon_ai_attack_player_bridge:
    jsr vic_call_blk3_mon
    .word monster_attack_player
    rts
#endif
tramp_mon_atk_apply_damage_16:
    jsr vic_call_blk3_mon
    .word mon_atk_apply_damage_16
    rts
tramp_player_death_check:
    jsr vic_call_blk3_mon
    .word player_death_check
    rts
tramp_mon_atk_acid_armour:
    jsr vic_call_blk3_mon
    .word mon_atk_acid_armour
    rts
.label tramp_tile_is_walkable = tile_is_walkable
tramp_eff_teleport_apply_target:
    jsr vic_call_blk3_main
    .word eff_teleport_apply_target
    rts
tramp_status_mark_dirty:
    jsr vic_call_runtime
    .word status_mark_dirty
    rts
// Invoked from VicBlk3Monster (ATK_STEAL_GOLD) where BLK3=Bank 4; main_loop calls status_draw directly.
// Must map VicBlk3Main (Bank 3) before VicRuntime because status_draw calls VicBlk3Main screen/status helpers.
tramp_status_draw:
    jsr vic_call_blk3_main
    .word vic_status_draw_blk3
    rts
vic_status_draw_blk3:
    jsr vic_call_runtime
    .word status_draw
    rts
#if VIC20_P3DCR
hal_msg_print_cached_tramp:
    jsr vic_call_blk3_main
    .word msg_print_cached_body
    rts
#endif
tramp_player_update_hunger_state:
    jsr vic_call_runtime
    .word player_update_hunger_state
    rts
.label tramp_recall_inc_attacks_slot = recall_inc_attacks_slot
.label tramp_recall_inc_deaths_slot  = recall_inc_deaths_slot
.label tramp_recall_or_spell_slot    = recall_or_spell_slot
tramp_put_tool_ego_prefix:
    jsr vic_call_blk3_main
    .word put_tool_ego_prefix
    rts
tramp_banked_ego_put_suffix:
    jsr vic_call_blk3_main
    .word banked_ego_put_suffix
    rts
#if !VIC20_P3DCR
vic_call_storage_file_exists:
    jsr vic_call_blk3_main
    .word storage_file_exists
    rts
#endif

// Resident-visible trampolines invoked from VicBlk3Monster (or overlays)
.label tramp_sr_epilogue = vic_sr_epilogue
tramp_monster_breath_player:
    lda #<monster_cast_breath_ovl
    ldy #>monster_cast_breath_ovl
    jmp vic_disp_death
tramp_monster_breath:
    lda #<mbb_finish_and_ball
    ldy #>mbb_finish_and_ball
    jmp vic_disp_chest
tramp_monster_pack_damage:
    lda #<mbb_inven_damage
    ldy #>mbb_inven_damage
    jmp vic_disp_town

.segment VicBlk3Main

// ============================================================
// Entry Point, Preload & Title Menu
// ============================================================
#if VIC20_P3DCR
entry_main:
    jsr vic_call_blk3_aux
    .word entry_main_body
    jmp restart_entry
.segment VicBlk3Aux
entry_main_body:
#else
entry_main:
#endif
    sei
#if VIC20_P3DCR
    lda P3_BOOT_DEV_HANDOFF
    cmp #8
    bcc !p3_def_dev+
    cmp #12
    bcc !p3_dev_ok+
!p3_def_dev:
    lda #8
!p3_dev_ok:
    sta p3_boot_dev
#endif
    jsr hal_platform_init_early
    // Seed initial RNG/entropy from VIC-20 VIA1 Timer 1 ($9114/$9115)
    lda $9114
    eor $9115
    sta zp_entropy

#if !VIC20_P3DCR
    // Preload SRAM shadow banks: VicBlk3Monster (4), VicBlk3Aux (18), VicRuntime (5), VicAuxData (20), VicHuffData (21)
    lda #VIC_BANK_BLK3_MON
    jsr vic_copy_flash_to_sram_bank
    lda #VIC_BANK_BLK3_AUX
    jsr vic_copy_flash_to_sram_bank
    lda #VIC_BANK_RUNTIME
    jsr vic_copy_flash_to_sram_bank
    lda #VIC_BANK_AUXDATA
    jsr vic_copy_flash_to_sram_bank
    lda #VIC_BANK_HUFFDATA
    jsr vic_copy_flash_to_sram_bank

    // Clear writable recall SRAM bank (Bank 24) and probe S29GL064N / AM29F040 Flash
    jsr recall_clear_all
    jsr vic_flash_probe_id
#else
    // Penultimate+3dcr: loader_p3 populated Banks 1..6 & Bank 0 BLK3/BLK5.
    jsr recall_clear_all
#endif

    jsr generation_busy_install
    jsr vic_platform_services_install
    jsr platform_services_assert_installed
#if VIC20_P3DCR
    jsr vic_storage_init_body
#else
    jsr vic_storage_init
#endif
    jsr hal_screen_init

#if !VIC20_P3DCR
    lda #OVL_NONE
    jsr overlay_load_no_kernal      // Maps VicRuntime (Bank 5) into BLK5
#endif
#if VIC20_P3DCR
    rts
.segment VicBlk3Main
#endif

restart_entry:
    jsr detect_machine
    lda #0
    sta vic_caller_ovl_restore
    jsr tier_init
    jsr hal_sound_init
    jsr rng_seed

title_enter_menu:
    lda #$ff
    sta save_slot_index
    lda #COL_LGREY
    sta zp_text_color
    jsr tramp_title_load_and_draw

title_menu_loop:
    jsr input_get_key
    cmp #$4e                        // 'N' — new game
    bne !not_n+
    jmp game_new_start
!not_n:
    cmp #$4c                        // 'L' — load game
    bne !not_l+
    lda disk_setup_done
    bne !load_now+
    jsr tramp_disk_setup
    bcc !load_now+
    jmp title_enter_menu
!load_now:
    jmp title_load_game
!not_l:
    cmp #$41                        // 'A' — About / Legal
    bne !not_a+
    jsr tramp_ui_legal_display
    jmp title_enter_menu
!not_a:
    cmp #$44                        // 'D' — Disk / Persistence setup
    bne title_menu_loop
    jsr tramp_disk_setup
    jmp title_enter_menu

title_load_game:
    jsr rng_seed
    lda #SFX_PICKUP
    jsr hal_sound_play
#if !BYPASS_SLOT_PROMPT
    jsr save_prepare_slot_prompt
    bcs !title_load_fail+
#endif
#if VIC20_P3DCR
    jsr vic_screen_clear_native
#else
    jsr ui_clear_full_screen_safe
#endif
    jsr ui_reset_message_state
#if !BYPASS_SLOT_PROMPT
    jsr save_select_slot_prompt
#endif
    jsr load_game
    bcc !title_load_fail+
    jmp load_resume_game
!title_load_fail:
    jsr input_get_modal_dismiss_key
    jmp title_enter_menu

// Resident-visible trampolines & shared AUX string reader ($2400-$5FFF Default)
.segment Default
vic_caller_ovl_restore: .byte 0
vic_rt_arg_a:           .byte 0
vic_rt_ret_a:           .byte 0

vic_sr_epilogue:
    php
    jsr overlay_invalidate
    jsr vic_platform_runtime_resync
    plp
    rts

// Dispatch overlay X, routine A/Y, exit through tramp_sr_epilogue (preserving C/N/Z)
vic_disp_gen:     ldx #OVL_DUNGEON_GEN ; .byte $2c
vic_disp_ui:      ldx #OVL_UI          ; .byte $2c
vic_disp_spell:   ldx #OVL_SPELL       ; .byte $2c
vic_disp_start:   ldx #OVL_STARTUP     ; .byte $2c
vic_disp_death:   ldx #OVL_DEATH       ; .byte $2c
vic_disp_town:    ldx #OVL_TOWN        ; .byte $2c
vic_disp_items:   ldx #OVL_ITEMS       ; .byte $2c
vic_disp_help:    ldx #OVL_HELP        ; .byte $2c
vic_disp_title:   ldx #OVL_TITLE       ; .byte $2c
vic_disp_modal:   ldx #OVL_MODAL_MISC  ; .byte $2c
vic_disp_storage: ldx #OVL_STORAGE     ; .byte $2c
vic_disp_chest:   ldx #OVL_CHEST
vic_ovl_sr_dispatch:
    sta !vosd_jsr+ + 1
    sty !vosd_jsr+ + 2
    txa
    jsr overlay_load_no_kernal
!vosd_jsr:
    jsr $0000
    jmp tramp_sr_epilogue

// Dispatch overlay X, routine A/Y preserving caller overlay for ? selectors
vic_ovl_caller_dispatch:
    sta !vocd_jsr+ + 1
    sty !vocd_jsr+ + 2
    stx vic_caller_ovl_restore
    txa
    jsr overlay_load_no_kernal
!vocd_jsr:
    jsr $0000
    php
    lda #0
    sta vic_caller_ovl_restore
    jsr overlay_invalidate
    jsr vic_platform_runtime_resync
    plp
    rts

vic_ovl_caller_epilogue:
    lda vic_caller_ovl_restore
    jsr overlay_load_no_kernal
    jmp vic_platform_runtime_resync

// Resident find_special_room so DungeonGenOverlay and Default callers share it
#import "../../../core/6502/special_rooms_find.s"
.label tramp_find_special_room = find_special_room

tramp_trap_trigger:
    lda #OVL_CHEST
    jsr overlay_load_no_kernal
    ldx df_disarm_trap_idx
    jsr trap_trigger
    jmp tramp_sr_epilogue

tramp_ego_apply_damage:
    jsr vic_call_runtime
    .word ego_apply_damage
    rts

tramp_ego_get_ac_bonus:
    jsr vic_call_runtime
    .word ego_get_ac_bonus
    rts

tramp_ego_append_suffix:
    tax
    beq !teas_done+
    cmp #EGO_TYPE_COUNT
    bcs !teas_done+
    jsr item_cat_decode_ego
    ldx cmb_buf_idx
    ldy #0
!teas_loop:
    lda (zp_ptr0),y
    beq !teas_end+
    sta combat_msg_buf,x
    inx
    iny
    cpx #COMBAT_MSG_BUF_LAST
    bcs !teas_end+
    bcc !teas_loop-
!teas_end:
    stx cmb_buf_idx
!teas_done:
    rts

tramp_roll_ego_type:
    jsr vic_call_runtime
    .word roll_ego_type
    rts

roll_enchantment:
    sta vic_rt_arg_a
    lda #<roll_enchantment_body
    ldy #>roll_enchantment_body
    ldx #OVL_CHEST
    jmp vic_ovl_swap_dispatch_x

tramp_level_generate:
    sei
    lda #OVL_DUNGEON_GEN
    jsr overlay_load_no_kernal
    jsr level_generate
    jmp tramp_sr_epilogue

tramp_spawn_nest_gold:
    lda #RT_NEST
    jsr tramp_find_special_room
    bcc !sng_done+
    lda current_overlay
    pha
    lda #OVL_DUNGEON_GEN
    jsr overlay_load_no_kernal
    jsr spawn_nest_gold
    pla
    jsr overlay_load_no_kernal
!sng_done:
    rts

tramp_item_wear:
    lda #<item_wear
    ldy #>item_wear
    ldx #OVL_ITEMS
    jmp vic_ovl_caller_dispatch
tramp_item_takeoff:
    lda #<item_takeoff
    ldy #>item_takeoff
    ldx #OVL_ITEMS
    jmp vic_ovl_caller_dispatch
tramp_item_eat:
    lda #<item_eat
    ldy #>item_eat
    ldx #OVL_ITEMS
    jmp vic_ovl_caller_dispatch
tramp_item_quaff:
    lda #<item_quaff
    ldy #>item_quaff
    ldx #OVL_ITEMS
    jmp vic_ovl_caller_dispatch
tramp_item_drop:
    lda #<item_drop
    ldy #>item_drop
    ldx #OVL_HELP
    jmp vic_ovl_caller_dispatch
tramp_help_cmd_body:
    lda #<vic_help_cmd_body
    ldy #>vic_help_cmd_body
    ldx #OVL_HELP
    jmp vic_ovl_caller_dispatch

tramp_ui_inv_select_display:
    lda piw_return_overlay
    bne !tuisd_go+
    lda vic_caller_ovl_restore
    sta piw_return_overlay
!tuisd_go:
    lda #OVL_UI
    jsr overlay_load_no_kernal
    jsr ui_inv_select_display
    jmp tramp_sr_epilogue

tramp_ui_equip_select_display:
    lda #OVL_HELP
    jsr overlay_load_no_kernal
    jsr ui_equip_select_display
    jmp vic_ovl_caller_epilogue

tramp_ui_view_restore_spell_overlay:
    jsr ui_view_restore_modal_overlay
    lda #OVL_SPELL
    jmp overlay_load_no_kernal

tramp_ui_view_restore_items_overlay:
    jsr ui_view_restore_modal_overlay
    lda #OVL_ITEMS
    jmp overlay_load_no_kernal

tramp_eff_ext_eat:
    lda #OVL_DEATH
    jsr overlay_load_no_kernal
    jsr eff_ext_eat_piw
    jmp vic_ovl_caller_epilogue

tramp_eff_ext_quaff:
    lda #OVL_DEATH
    jsr overlay_load_no_kernal
    jsr eff_ext_quaff_piw
    jmp vic_ovl_caller_epilogue

tramp_mbb_vuln_floor:
    lda #<mbb_item_vulnerable_floor
    ldy #>mbb_item_vulnerable_floor
    bne !tmvf_go+
tramp_mbb_vuln_inv:
    lda #<mbb_scan_inv_vuln
    ldy #>mbb_scan_inv_vuln
!tmvf_go:
    ldx #OVL_ITEMS
    jmp vic_ovl_swap_dispatch_x

item_spawn_level:
    jsr item_init_floor
    lda zp_player_dlvl
    beq !isl_done+
    lda #OVL_CHEST
    jsr overlay_load_no_kernal
    jsr item_spawn_level_gen
    jmp tramp_sr_epilogue
!isl_done:
    rts

// Generic BLK5-preserving overlay swap dispatcher (overlay X, entry A/Y).
// Saves/restores current_overlay, vic_blk5_cfg, and vic_blk5_bank safely even from VicRuntime.
vic_ovl_swap_dispatch_x:
    sta !vosdx_jsr+ + 1
    sty !vosdx_jsr+ + 2
    php
    sei
    pla
    and #$04
    pha                             // saved caller I bit
    lda vic_blk5_cfg
    pha
    lda vic_blk5_bank
    pha
    lda current_overlay
    pha
    txa
    jsr overlay_load_no_kernal
    lda vic_rt_arg_a
!vosdx_jsr:
    jsr $0000
    php
    sei
    sta vic_rt_ret_a
    pla
    and #$fb
    sta vic_save_p
    pla
    sta current_overlay
    pla
    tay
    pla
    tax
    jsr vic_restore_blk5_xy
    pla                             // saved caller I bit
    ora vic_save_p
    pha
    lda vic_rt_ret_a
    plp
    rts

hal_player_recalc_pflags:
    sta vic_rt_arg_a
    lda #<player_recalc_pflags_equipment
    ldy #>player_recalc_pflags_equipment
    ldx #OVL_MODAL_MISC
    jmp vic_ovl_swap_dispatch_x

tramp_item_recalc:
    sta vic_rt_arg_a
    lda #<player_recalc_equipment
    ldy #>player_recalc_equipment
    ldx #OVL_ITEMS
    jmp vic_ovl_swap_dispatch_x

eff_find_doors:
    lda #<eff_find_doors_impl
    ldy #>eff_find_doors_impl
    ldx #OVL_HELP
    jmp vic_ovl_swap_dispatch_x

eff_destroy_traps_doors:
    lda #<eff_destroy_traps_doors_impl
    ldy #>eff_destroy_traps_doors_impl
    ldx #OVL_HELP
    jmp vic_ovl_swap_dispatch_x

tramp_inv_add_carried:
    lda current_overlay
    pha
    cmp #OVL_ITEMS
    beq !tiac_go+
    lda #OVL_ITEMS
    jsr overlay_load_no_kernal
!tiac_go:
    jsr inv_add_carried_items
    php
    stx !tiac_x+ + 1
    tsx
    lda $0102,x
    cmp #OVL_ITEMS
    beq !tiac_ret+
    jsr overlay_load_no_kernal
!tiac_ret:
    plp
    pla
!tiac_x:
    ldx #0
    rts

tramp_spell_list_display:
    sta vic_rt_arg_a
    lda #<spell_list_display
    ldy #>spell_list_display
    ldx #OVL_SPELL
    jmp vic_ovl_swap_dispatch_x

tramp_spell_execute_selected:
    sta vic_rt_arg_a
    lda #<spell_execute_selected
    ldy #>spell_execute_selected
    ldx #OVL_SPELL
    jmp vic_ovl_swap_dispatch_x

tramp_catalog_recall_match_and_fill:
    jsr vic_call_blk3_aux
    .word catalog_recall_match_and_fill
    rts

// Compact NMOS 6502 stat adjustment helpers (PLAYER_STAT_HELPERS_EXTERNAL)
player_str_tohit_adj:
#if VIC20_P3DCR
    jsr vic_call_blk3_aux
#else
    jsr vic_call_runtime
#endif
    .word vic_player_str_tohit_adj_rt
    rts
player_str_damage_adj:
#if VIC20_P3DCR
    jsr vic_call_blk3_aux
#else
    jsr vic_call_runtime
#endif
    .word vic_player_str_damage_adj_rt
    rts
player_dex_tohit_adj:
#if VIC20_P3DCR
    jsr vic_call_blk3_aux
#else
    jsr vic_call_runtime
#endif
    .word vic_player_dex_tohit_adj_rt
    rts
player_dex_ac_adj:
#if VIC20_P3DCR
    jsr vic_call_blk3_aux
#else
    jsr vic_call_runtime
#endif
    .word vic_player_dex_ac_adj_rt
    rts
player_con_hp_adj:
#if VIC20_P3DCR
    jsr vic_call_blk3_aux
#else
    jsr vic_call_runtime
#endif
    .word vic_player_con_hp_adj_rt
    rts

#if VIC20_P3DCR
.segment VicBlk3Aux
#else
.segment VicRuntime
#endif
vic_player_str_tohit_adj_rt:
    sta vic_padj_a
    txa
    pha
    ldx #0
    tya
    pha
    ldy #3
    bpl !padj_go+
vic_player_str_damage_adj_rt:
    sta vic_padj_a
    txa
    pha
    ldx #8
    tya
    pha
    ldy #10
    bpl !padj_go+
vic_player_dex_tohit_adj_rt:
    sta vic_padj_a
    txa
    pha
    ldx #17
    tya
    pha
    ldy #20
    bpl !padj_go+
vic_player_dex_ac_adj_rt:
    sta vic_padj_a
    txa
    pha
    ldx #26
    tya
    pha
    ldy #30
    bpl !padj_go+
vic_player_con_hp_adj_rt:
    cmp #7
    bcs !con7+
    sec
    sbc #7
    rts
!con7:
    sta vic_padj_a
    txa
    pha
    ldx #36
    tya
    pha
    ldy #36
!padj_go:
    lda vic_padj_a
    cmp #$ff
    bcc !padj_lp+
    lda #$fe
!padj_lp:
    cmp vic_padj_tbl,x
    bcc !padj_done+
    inx
    bne !padj_lp-
!padj_done:
    sty padj_sub + 1
    txa
    sec
padj_sub:
    sbc #$00
    sta vic_padj_a
    pla
    tay
    pla
    tax
    lda vic_padj_a
    rts
vic_padj_a: .byte 0
vic_padj_tbl:
    .byte 4, 5, 7, 18, 94, 109, 117, $ff
    .byte 4, 5, 16, 17, 18, 94, 109, 117, $ff
    .byte 4, 6, 8, 16, 17, 18, 69, 118, $ff
    .byte 4, 5, 6, 7, 15, 18, 59, 94, 117, $ff
    .byte 17, 18, 94, 117, $ff

.segment Default

// Copy NUL-terminated VicRuntime string at (zp_ptr0) into bounce buffer and print
hal_msg_print_indirect_aux:
    ldy #$ff
!hmpia_loop:
    iny
    jsr mmu_safe_runtime_read_ptr0
    sta VIC_BOUNCE_BUF_BASE,y
    bne !hmpia_loop-
    lda #<VIC_BOUNCE_BUF_BASE
    sta zp_ptr0
    lda #>VIC_BOUNCE_BUF_BASE
    sta zp_ptr0_hi
    jmp msg_print

.segment VicBlk3Main
// Persistence & storage overlay dispatch trampolines

tramp_load_resume_reset:
    lda #OVL_STORAGE
    jsr overlay_load_no_kernal
    jsr load_resume_reset
    jmp tramp_sr_epilogue

tramp_ui_recall:
    sta vic_rt_arg_a
    lda #<ui_recall_display
    ldy #>ui_recall_display
    ldx #OVL_DEATH
    jmp vic_ovl_swap_dispatch_x

chest_dispatch:
    sta !cd_jmp+ + 1
    sty !cd_jmp+ + 2
    lda #OVL_CHEST
    jsr overlay_load_no_kernal
!cd_jmp:
    jmp $0000

tramp_disk_setup:
    lda #OVL_STORAGE
    jsr overlay_load_no_kernal
    jsr disk_setup_run
    jmp tramp_sr_epilogue

tramp_disk_prepare_selected:
    sta vic_rt_arg_a
    lda #<disk_setup_prepare_selected
    ldy #>disk_setup_prepare_selected
    ldx #OVL_STORAGE
    jmp vic_ovl_swap_dispatch_x

tramp_store_enter:
    lda zp_store_idx
    cmp #STORE_HOME
    beq !tse_home+
    lda #<store_enter
    ldy #>store_enter
    ldx #OVL_TOWN
    bne !tse_go+
!tse_home:
    lda #<home_enter
    ldy #>home_enter
    ldx #OVL_HOME
!tse_go:
    jmp vic_ovl_sr_dispatch

tramp_player_create:
    lda #<player_create
    ldy #>player_create
    ldx #OVL_STARTUP
    jmp vic_ovl_sr_dispatch

#if !BYPASS_SLOT_PROMPT
save_prepare_slot_prompt:
    lda #OVL_STORAGE
    jmp overlay_load_no_kernal

save_select_slot_prompt:
    jsr save_select_slot_prompt_impl
    jmp vic_platform_runtime_resync
#endif

save_game:
    lda #<save_game_impl
    ldy #>save_game_impl
    bne !sg_go+
load_game:
    lda #<load_game_impl
    ldy #>load_game_impl
!sg_go:
    sta !sg_jsr+ + 1
    sty !sg_jsr+ + 2
    lda #OVL_STORAGE
    jsr overlay_load_no_kernal
!sg_jsr:
    jsr $0000
    jmp vic_sr_epilogue

tramp_game_over_disk_setup:
    jsr tramp_game_over_prepare
    jsr tramp_disk_setup
    bcs !tgods_done+
    lda #OVL_DEATH
    jsr overlay_load_no_kernal
    clc
!tgods_done:
    rts

tramp_winner_royal:
    lda #OVL_MODAL_MISC
    jsr overlay_load_no_kernal
    jsr winner_apply_retirement_bonus_overlay
    jsr royal_screen
    jmp tramp_sr_epilogue

title_overlay_preamble:
    lda #OVL_TITLE
    jmp overlay_load_no_kernal

#import "../../../core/6502/ui_help_clear.s"
#if !VIC20_P3DCR
#import "look_trampoline.s"
tramp_item_pickup:
    lda #<item_pickup
    ldy #>item_pickup
    jmp vic_disp_items
#endif
#import "../../../build/trampolines/vic20_trampolines.inc"

game_over_prompt:
    jmp restart_entry

.segment Default
// Monster breath ball: co-located across Chest/Death/Items/Town overlays
#define BREATH_BALL_SEGMENT_CUSTOM
#define BREATH_BALL_TABLE_CUSTOM
#define BREATH_PLAYER_SEGMENT_CUSTOM
#define BREATH_PACK_SEGMENT_CUSTOM
#define BREATH_INVEN_SEGMENT_CUSTOM
.macro BreathBallSegment()        { .segment ChestOverlay }
.macro BreathBallRestoreSegment() { .segment Default }
.macro BreathBallTableSegment()   { .segment Default }
.macro BreathBallTableRestoreSegment() { .segment ChestOverlay }
.macro BreathPlayerSegment()      { .segment DeathOverlay }
.macro BreathPlayerRestoreSegment()    { .segment ChestOverlay }
.macro BreathPackSegment()        { .segment ItemActionsOverlay }
.macro BreathPackRestoreSegment() { .segment Default }
.macro BreathInvenSegment()       { .segment TownOverlay }
.macro BreathInvenRestoreSegment(){ .segment Default }
#import "../../../core/6502/monster_breath_ball.s"

program_end:
.print "Default Resident ($2400-$5FFF): " + (program_end - VIC_RESIDENT_BASE) + " bytes at $" + toHexString(VIC_RESIDENT_BASE) + "-$" + toHexString(program_end)
.assert "Default Resident fits $2400-$5FFF", program_end <= VIC_RESIDENT_LIMIT, true

// ============================================================
// VicBlk3Main (Bank 3 SRAM, $6000-$7FFF — default BLK3 bank)
// ============================================================
.segment VicBlk3Main
vic_blk3main_end:
.print "VicBlk3Main (Bank 3): " + (vic_blk3main_end - VIC_BLK3_BASE) + " bytes at $6000-$" + toHexString(vic_blk3main_end)
.assert "VicBlk3Main fits 8 KB Bank 3", vic_blk3main_end <= VIC_BLK3_LIMIT, true

// ============================================================
// VicBlk3Monster (Bank 4 SRAM, $6000-$7FFF — monster AI/attack bank)
// ============================================================
.segment VicBlk3Monster
vic_blk3mon_end:
.print "VicBlk3Monster (Bank 4): " + (vic_blk3mon_end - VIC_BLK3_BASE) + " bytes at $6000-$" + toHexString(vic_blk3mon_end)
.assert "VicBlk3Monster fits 8 KB Bank 4", vic_blk3mon_end <= VIC_BLK3_LIMIT, true

// ============================================================
// VicBlk3Aux (Bank 18 SRAM, $6000-$7FFF — shared cold engine bank)
// ============================================================
.segment VicBlk3Aux
vic_blk3aux_end:
.print "VicBlk3Aux (Bank 18): " + (vic_blk3aux_end - VIC_BLK3_BASE) + " bytes at $6000-$" + toHexString(vic_blk3aux_end)
.assert "VicBlk3Aux fits 8 KB Bank 18", vic_blk3aux_end <= VIC_BLK3_LIMIT, true

// ============================================================
// VicRuntime (Bank 5 SRAM, $A000-$BFFF — OVL_NONE + shared cold helpers)
// ============================================================
.segment VicRuntime
    #import "../../../core/6502/ego_items.s"
welcome_str:
    .text "Welcome to Moria! ?=help. Shift+Q=quit." ; .byte 0
search_mode_on_str:
    .text "Search mode on." ; .byte 0
search_mode_off_str:
    .text "Search mode off." ; .byte 0
descend_str:
    .text "You descend the staircase." ; .byte 0
ascend_str:
    .text "You ascend the staircase." ; .byte 0
at_surface_str:
    .text "You are already at the surface." ; .byte 0
no_stairs_str:
    .text "You see no stairs here." ; .byte 0
cmb_winner_str:
    .text "You have won! Shift+Q to claim victory." ; .byte 0
vic_runtime_end:
.print "VicRuntime (Bank 5): " + (vic_runtime_end - $a000) + " bytes at $A000-$" + toHexString(vic_runtime_end)
.assert "VicRuntime fits 8 KB Bank 5", vic_runtime_end <= $c000, true

// ============================================================
// 13 Overlays (Banks 6..17 SRAM, $A000-$BFFF; Bank 16 splits Home/Title)
// ============================================================
.segment TownOverlay
    #import "../../../core/6502/store.s"
    #import "../../../core/6502/ui_store.s"
inv_add_carried:
    :InvAddCarriedBody()
ovl_town_end:
.assert "Town overlay fits 8 KB", ovl_town_end <= $c000, true

.segment StartupOverlay
    #import "../../../core/6502/background_data.s"
    #import "../../../core/6502/player_create.s"
    #import "../../../core/6502/player_chargen_cold.s"
ovl_start_end:
.assert "Startup overlay fits 8 KB", ovl_start_end <= $c000, true

.segment DeathOverlay
    #import "../../../core/6502/score_io.s"
    #import "../../../core/6502/score.s"
    #import "../../../core/6502/ui_recall.s"
    #import "../../../core/6502/eff_item_extended.s"
tramp_game_over_run:
    jsr score_calculate
    jsr hiscore_load
    lda zp_game_flags
    and #GAME_FLAG_WIZARD
    bne !tgo_skip_hiscore+
    jsr hiscore_insert
    jsr hiscore_save
!tgo_skip_hiscore:
    lda death_source_saved
    sta zp_death_source
    jmp score_death_screen
ovl_death_end:
.assert "Death overlay fits 8 KB", ovl_death_end <= $c000, true

.segment ModalMiscOverlay
winner_apply_retirement_bonus_overlay:
    lda player_data + PL_LEVEL
    cmp #41
    bcs !gold+
    clc
    adc #40
    sta player_data + PL_LEVEL
    sta zp_player_lvl
!gold:
    lda player_data + PL_GOLD_0
    clc
    adc #$90
    sta player_data + PL_GOLD_0
    lda player_data + PL_GOLD_1
    adc #$d0
    sta player_data + PL_GOLD_1
    lda player_data + PL_GOLD_2
    adc #$03
    sta player_data + PL_GOLD_2
    :GoldCapOnCarry()
    lda player_data + PL_XP_0
    clc
    adc #$40
    sta player_data + PL_XP_0
    lda player_data + PL_XP_1
    adc #$4b
    sta player_data + PL_XP_1
    lda player_data + PL_XP_2
    adc #$4c
    sta player_data + PL_XP_2
    rts
    #import "../../../core/6502/royal.s"
    #import "../../../core/6502/ui_wizard.s"
wizard_prompt_clear_digits:
    lda #0
    sta wizard_num_digits
    lda #5
    sta zp_cursor_row
    lda wizard_prompt_input_col
    sta zp_cursor_col
    ldx #3
!wpcd_clr:
    lda #$20
    jsr hal_screen_put_char
    dex
    bne !wpcd_clr-
    lda #5
    sta zp_cursor_row
    lda wizard_prompt_input_col
    sta zp_cursor_col
    rts
wizard_prompt_bad_value:
    lda #<wizard_bad_value_str
    ldy #>wizard_bad_value_str
    jsr msg_print_ay
    jmp wizard_prompt_clear_digits
wizard_bad_value_str: .text "BAD" ; .byte 0
    #import "../../../core/6502/player_destroy_area.s"
    #import "../../../core/6502/player_pflags_cold.s"
    #import "../../../core/6502/player_magic_earthquake.s"
ovl_modal_misc_end:
.assert "Modal-misc overlay fits 8 KB", ovl_modal_misc_end <= $c000, true

.segment SpellOverlay
    #define PMX_EARTHQUAKE_EXTERNAL
    #define PMX_DETECT_EFFECTS_EXTERNAL
    #define PMX_DESTROY_AREA_EXTERNAL
    #define PMX_MAP_AREA_EXTERNAL
    #define PMX_MAP_AREA_TRAMPOLINE
    #import "../../../core/6502/player_magic_slow_runtime.s"
    #define PMU_TURN_FEEDBACK_ONLY
    #import "../../../core/6502/player_magic_turn_banked.s"
    #undef PMU_TURN_FEEDBACK_ONLY
    #import "../../../core/6502/player_magic_execute_overlay.s"
    #undef PMX_MAP_AREA_TRAMPOLINE
    #undef PMX_MAP_AREA_EXTERNAL
    #undef PMX_DESTROY_AREA_EXTERNAL
    #undef PMX_DETECT_EFFECTS_EXTERNAL
    #undef PMX_EARTHQUAKE_EXTERNAL
    #import "../../../core/6502/player_magic_display.s"
    #define EFF_DESTROY_TRAPS_DOORS_EXTERNAL
    #import "../../../core/6502/spell_effects_overlay.s"
    #undef EFF_DESTROY_TRAPS_DOORS_EXTERNAL
    #import "../../../core/6502/eff_identify_prompt_cold.s"
    #import "../../../core/6502/eff_detect_evil_cold.s"
    #import "../../../core/6502/player_magic_levelup.s"
    #import "../../../core/6502/player_magic_tail.s"
    #import "../../../core/6502/player_magic_select_overlay.s"
    #import "../../../core/6502/player_gain_spell_impl.s"
    #import "../../../core/6502/player_magic_browse_cold.s"
    #import "../../../core/6502/eff_find_traps_cold.s"
    #import "../../../core/6502/player_magic_learn_op.s"
    #define SCROLL_P3_EXISTING_OWNER
    #define SCROLL_P3_NEW_OWNER
    #define HAL_PLATFORM_EFF_EARTHQUAKE_USE_TRAMPOLINE
    #import "../../../core/6502/scroll_effects_p3.s"
    #undef HAL_PLATFORM_EFF_EARTHQUAKE_USE_TRAMPOLINE
    #undef SCROLL_P3_NEW_OWNER
    #undef SCROLL_P3_EXISTING_OWNER
ovl_spell_end:
.assert "Spell overlay fits 8 KB", ovl_spell_end <= $c000, true

.segment HelpOverlay
    #import "../../../core/6502/ui_help_title.s"
    #import "../../../core/6502/ui_help_data.s"
    #import "../../../core/6502/ui_help_page2_data.s"
    #import "../../../core/6502/ui_help_page3_data.s"
    #import "../../../core/6502/ui_help.s"
    #import "../../../core/6502/ui_equipment.s"
vic_help_cmd_body:
    lda #<help_pages
    sta help_pages_src_lo
    lda #>help_pages
    sta help_pages_src_hi
    #import "../../../core/6502/ui_help_cmd_cold.s"
    #import "../../../core/6502/item_drop_cold.s"
    #import "../../../core/6502/starting_kit_cold.s"
    #import "../../../core/6502/eff_doors_traps_cold.s"
ovl_help_end:
.assert "Help overlay fits 8 KB", ovl_help_end <= $c000, true

.segment UiOverlay
    #import "../../../core/6502/ui_inventory.s"
ovl_ui_end:
.assert "UI overlay fits 8 KB", ovl_ui_end <= $c000, true

.segment ItemActionsOverlay
    #define SCROLL_P3_ROUTER_ENABLED
    #import "../../../core/6502/item_actions_overlay.s"
    #import "../../../core/6502/item_exchange.s"
    #import "../../../core/6502/ranged_fire.s"
    #import "../../../core/6502/throw.s"
    #import "../../../core/6502/player_item_commands.s"
    #import "../../../core/6502/player_gain_stat_helpers.s"
    #import "../../../core/6502/player_adjust_equipment_stat.s"
inv_add_carried_items:
    :InvAddCarriedBody()
ovl_items_end:
.assert "Items overlay fits 8 KB", ovl_items_end <= $c000, true

.segment DungeonGenOverlay
    #import "../../../core/6502/special_rooms.s"
    #import "../../../core/6502/dungeon_gen.s"
ovl_gen_end:
.assert "DungeonGen overlay fits 8 KB", ovl_gen_end <= $c000, true

.segment ChestOverlay
    #import "../../../core/6502/chest.s"
    #import "../../../core/6502/store_restock_overlay.s"
    #import "../../../core/6502/item_spawn_cold.s"
    #import "../../../core/6502/disarm.s"
    #import "../../../core/6502/disarm_helpers.s"
    #import "../../../core/6502/trap_trigger_cold.s"
    #import "../../../core/6502/trap_damage_cold.s"
    #import "../../../core/6502/door_open_close_cold.s"
ovl_chest_end:
.assert "Chest overlay fits 8 KB", ovl_chest_end <= $c000, true

.segment HomeOverlay
    #import "../../../core/6502/ui_home_text.s"
    #import "../../../core/6502/ui_home.s"
    #import "../../../core/6502/eff_item_p1.s"
ovl_home_end:
.assert "Home overlay fits 4 KB Bank 16 lo", ovl_home_end <= $b000, true

.segment StorageOverlay
    #import "disk_setup_vic20.s"
    #import "../../../core/6502/load_resume_reset_cold.s"
    #import "../../../core/6502/item_refresh_known_cold.s"
ovl_storage_end:
.assert "Storage overlay fits 8 KB", ovl_storage_end <= $c000, true

.segment VicAuxData
    #import "../../../core/6502/store_inventory_data.s"
    #define STORE_HOT_DATA_EXTERNAL
    #import "../../../core/6502/store_runtime_data.s"
    #undef STORE_HOT_DATA_EXTERNAL
    #import "../../../core/6502/spell_class_data.s"
    #import "../../../core/6502/spell_helper_tables.s"
    #import "../../../core/6502/spell_names.s"
vic_auxdata_end:
.print "VicAuxData (Bank 20 hi): " + (vic_auxdata_end - VIC_AUXDATA_BASE) + " bytes at $AF00-$" + toHexString(vic_auxdata_end)
.assert "VicAuxData fits Bank 20 $AF00-$BFFF", vic_auxdata_end <= VIC_AUXDATA_LIMIT, true

.segment TitleOverlay
    #import "../common/title_screen.s"
title_str: .text "MORIA8 VIC-20" ; .byte 0
vic_title_load_menu_ovl:
#if VIC20_P3DCR
    jsr vic_screen_clear_native
#endif
    jsr title_load_and_draw
    jsr msg_init
    lda #COL_WHITE
    sta zp_text_color
#if VIC20_P3DCR
    lda #18
    sta zp_cursor_row
    lda #(24 - (title_menu_row1_end - title_menu_row1)) / 2
    sta zp_cursor_col
    lda #<title_menu_row1
    sta zp_ptr0
    lda #>title_menu_row1
    sta zp_ptr0_hi
    jsr screen_put_string
    lda #19
    sta zp_cursor_row
    lda #(24 - (title_menu_row2_end - title_menu_row2)) / 2
    sta zp_cursor_col
    lda #<title_menu_row2
    sta zp_ptr0
    lda #>title_menu_row2
    sta zp_ptr0_hi
    jmp screen_put_string

title_menu_row1: .text "N)ew      L)oad"
title_menu_row1_end: .byte 0
title_menu_row2: .text "D)isk Setup   A)bout"
title_menu_row2_end: .byte 0
#else
    lda #18
    sta zp_cursor_row
    lda #(SCREEN_COLS - (title_menu_str_end - title_menu_str)) / 2
    sta zp_cursor_col
    lda #<title_menu_str
    sta zp_ptr0
    lda #>title_menu_str
    sta zp_ptr0_hi
    jmp screen_put_string
#endif
    #import "../../../core/6502/ui_character.s"
    #import "../../../core/6502/player_bg_draw_cold.s"
    #import "../../../core/6502/bash.s"
    #import "../../../core/6502/tunnel.s"
    #import "../../../core/6502/calc_dig_cold.s"
    #import "../../../core/6502/player_magic_map.s"
ovl_title_end:
.assert "Title overlay fits 4 KB Bank 16 hi", ovl_title_end <= $c000, true

.segment LegalOverlay
    #import "../../../core/6502/ui_legal.s"
    #import "../../../core/6502/ui_legal_sysinfo.s"
    #import "legal_sysinfo.s"
    #import "legal_stream.s"
legal_code_end:
.assert "Legal code stays below modal workspace", legal_code_end <= legal_zp_save, true
.assert "Legal ZP snapshot stays below input cache", legal_zp_save + $8e <= legal_input_cache, true
.segment Default

#if VIC20_P3DCR
.segment VicLowTramp
vic_low_tramp_final_end:
.assert "P3DCR VicLowTramp final end fits $09C0-$0FBF", vic_low_tramp_final_end <= VIC_LOW_TRAMP_LIMIT, true
.segment Default
#endif
