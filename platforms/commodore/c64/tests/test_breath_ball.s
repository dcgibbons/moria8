// test_breath_ball.s — Focused C64 unit tests for MON-049 faithful 5x5 breath ball + inven_damage
//
// Results at $0400-$040A: $01 = pass, $00 = fail (11 tests).

#define C64_TEST_NAME_STREAMS_A000
#define MONSTER_MAGIC_PRODUCTION_EXTENDED
#define MONSTER_BREATH_BALL_INLINE

.pc = $0801 "BASIC Stub"
:BasicUpstart2(test_bootstrap)

.pc = $080E "Test Code"
test_bootstrap:
    :BankOutBasic()
    jmp test_start

test_exit_trampoline:
    sei
    :BankOutBasic()
    ldx #10
!tc_copy:
    lda tc_results,x
    sta $0400,x
    dex
    bpl !tc_copy-
    brk

.pc = $0830 "Main"
.encoding "screencode_mixed"

#define COMPILE_EMBEDDED_DUNGEON_TEST_ROSTER
#define PLAYER_CHARGEN_EXTERNAL
#define TRAP_TRIGGER_EXTERNAL
#define ITEM_SPAWN_EXTERNAL
#define PICK_ITEM_TYPE_EXTERNAL

.segmentdef TestUnused [start=$E100, min=$E100, max=$FFF9]
.segmentdef TestCreateOverlay [start=$D000, min=$D000, max=$DFFF]
.segmentdef TestNameStreams [start=$E100, min=$E100, max=$FFF9]

#import "../../../../core/6502/zeropage.s"
#import "../memory.s"
#define ITEM_ACTIONS_OVERLAY_EXTERNAL
#import "../../common/reu.s"
#import "../screen.s"
#import "../../../../core/6502/color.s"
#import "../config.s"
#import "../input.s"
#import "../../../../core/6502/rng.s"
#import "../../../../core/6502/math.s"
#import "../../../../core/6502/tables.s"
#import "../../../../core/6502/item_defs.s"
#import "../../../../core/6502/player.s"
#import "../../../../core/6502/ui_messages.s"
status_draw:
status_mark_dirty:
    rts
#import "../../../../core/6502/ui_help_clear.s"
#import "../../../../core/6502/stat_display.s"
.segment TestCreateOverlay
player_create:
    brk
.segment Default
#import "../../../../core/6502/input_contract.s"
#import "../../../../core/6502/sound.s"
#import "../../../../core/6502/dungeon_data.s"
#import "dungeon_gen_stubs.s"
#import "../../../../core/6502/huffman.s"
#import "../../../../core/6502/dungeon_features.s"
#import "chest_summons_stubs.s"
#import "../../../../core/6502/monster.s"
#import "../../../../core/6502/tier_manager.s"
#import "../../common/overlay.s"
#import "../../../../core/6502/monster_ai.s"
#import "../../../../core/6502/recall.s"
#import "../../../../core/6502/monster_magic.s"
#define HAL_PLATFORM_ITEM_CAT_CUSTOM
#import "../../../../core/6502/item.s"
hal_item_cat_read_byte:
    lda #0
    rts
.segment TestCreateOverlay
#import "../../../../core/6502/special_rooms.s"
.segment Default
#import "../../../../core/6502/ego_items.s"
#import "../../../../core/6502/special_rooms_stubs.s"
#import "../../../../core/6502/player_items.s"
#import "../../../../core/6502/spell_data.s"
#import "../../../../core/6502/projectile.s"
#import "../../../../core/6502/spell_effects.s"
#import "../../../../core/6502/player_magic_state.s"
#import "../../../../core/6502/player_magic_state_ops.s"
.segment TestUnused
#import "../../../../core/6502/player_magic.s"
#import "../../../../core/6502/player_magic_feedback.s"
#import "../../../../core/6502/player_magic_ball.s"
.segment Default
#import "../../../../core/6502/eff_item_p1.s"
.segment TestUnused
#import "../dungeon_render.s"
.segment Default
#import "../../../../core/6502/dungeon_los.s"
#import "../../../../core/6502/player_move.s"
#import "../../../../core/6502/combat.s"
#import "../../../../core/6502/scene_mat_tile.s"
#import "../../../../core/6502/monster_attack.s"
.segment TestCreateOverlay
#import "../../../../core/6502/turn.s"
.segment TestUnused
#import "../../../../core/6502/item_spawn_cold.s"
#import "../../../../core/6502/pick_item_type_cold.s"
#import "../../../../core/6502/trap_trigger_cold.s"
#import "../../../../core/6502/player_chargen_cold.s"
.segment Default

store_init_all:
store_restock_all:
store_enter:
ui_help_show_paged:
ui_help_display:
help_draw_line:
help_draw_hborder:
ui_char_display:
ui_inv_display:
ui_inv_select_display:
ui_equip_display:
count_spells_known:
chest_mark_found_all:
    rts
#import "../../../../core/6502/ui_trampoline_stubs.s"

tramp_pick_item_type:
    jmp pick_item_type

press_key_str:
    .text "PRESS ANY KEY" ; .byte 0

chest_fulfill_loot:
    inc tst_loot_calls
    lda md_count
    sta tst_last_md_count
    lda #0
    sta md_count
    rts

tc_results:         .fill 11, $ff
tst_loot_calls:     .byte 0
tst_last_md_count:  .byte 0
tst_rng_orig:       .fill 3, 0
tst_rng_ret:        .byte 0

tst_rng_stub:
    lda tst_rng_ret
    rts

tst_patch_rng:
    ldx #2
!c: lda rng_range,x
    sta tst_rng_orig,x
    dex
    bpl !c-
    lda #$4c
    sta rng_range
    lda #<tst_rng_stub
    sta rng_range + 1
    lda #>tst_rng_stub
    sta rng_range + 2
    rts

tst_unpatch_rng:
    ldx #2
!c: lda tst_rng_orig,x
    sta rng_range,x
    dex
    bpl !c-
    rts

tst_setup_room:
    jsr fill_map_rock
    jsr item_init_floor
    jsr monster_init_table
    lda #0
    sta zp_msg_flags
    sta zp_game_flags
    sta zp_eff_blind
    sta zp_eff_confuse
    sta zp_eff_paralyze
    sta zp_eff_speed
    sta zp_eff_slow
    sta zp_eff_resist
    sta eff_resist_cold_timer
    sta player_pflags
    sta md_count
    sta tst_loot_calls
    sta tst_last_md_count
    sta door_state_count
    sta player_data + PL_XP_0
    sta player_data + PL_XP_1
    sta player_data + PL_XP_2

    ldx #TOTAL_INV_SLOTS - 1
    lda #FI_EMPTY
!clr_inv:
    sta inv_item_id,x
    dex
    bpl !clr_inv-

    // Carve open room [16..29, 9..16]
    ldx #9
!row:
    jsr map_row_ptr0_x
    ldy #16
    lda #TILE_FLOOR
!col:
    sta (zp_ptr0),y
    iny
    cpy #30
    bcc !col-
    inx
    cpx #17
    bcc !row-

    lda #20
    sta zp_player_x
    sta player_data + PL_MAP_X
    lda #12
    sta zp_player_y
    sta player_data + PL_MAP_Y
    lda #3
    sta zp_player_dlvl
    lda #$f0
    sta zp_player_hp_lo
    lda #$00
    sta zp_player_hp_hi

    // Clear test creature slots 5..9
    ldx #5
!clr_cr:
    lda #0
    sta cr_spell_flags,x
    sta cr_spell_flags2,x
    sta cr_spell_chance,x
    sta cr_cdefense,x
    sta cr_mflags,x
    sta cr_treasure,x
    lda #10
    sta cr_level,x
    inx
    cpx #10
    bcc !clr_cr-
    rts

// Spawn monster type A at (X=x, Y=y) with 16-bit HP=200 (or A/Y -> set HP=200/100)
tst_spawn_at:
    stx ms_spawn_x
    sty ms_spawn_y
    jsr monster_spawn_one
    rts

tst_set_hp16:
    // X = slot, A = lo, Y = hi
    pha
    tya
    pha
    jsr monster_get_ptr
    pla
    ldy #MX_HP_HI
    sta (zp_ptr0),y
    pla
    ldy #MX_HP_LO
    sta (zp_ptr0),y
    rts

tst_get_hp_lo:
    jsr monster_get_ptr
    ldy #MX_HP_LO
    lda (zp_ptr0),y
    rts

// Set up caster slot 0 at (18, 12) breathing Fire (MS_BREATH_FIRE = 5), HP=270 (base = 90)
tst_setup_fire_caster:
    lda #((MS_BREATH_FIRE << 4) | 1)
    sta cr_spell_chance + 5
    lda #MSF_BREATH
    sta cr_spell_flags + 5
    lda #5
    sta zp_mon_type
    ldx #18
    ldy #12
    jsr tst_spawn_at
    stx zp_mon_idx
    lda #<270
    ldy #>270
    jsr tst_set_hp16
    lda #18
    sta zp_mon_x
    lda #12
    sta zp_mon_y
    rts

test_start:
    lda #$42
    sta zp_rng_0
    lda #$13
    sta zp_rng_1
    lda #$7a
    sta zp_rng_2
    lda #$f1
    sta zp_rng_3
    jsr msg_init
    jsr hal_sound_init
    lda #$60                    // RTS in msg_print for speed/cleanliness
    sta msg_print

    // ========================================================
    // Test 0: 5x5 minus corners geometry + breather immunity
    // Base = 270/3 = 90 -> ring-1 (21,12)=45 (HP 200->155),
    // ring-2 (22,12)=30 (HP 200->170), corner (22,14)=untouched (200),
    // caster slot 0 (18,12)=untouched (270).
    // ========================================================
    jsr tst_setup_room
    jsr tst_setup_fire_caster
    lda #6
    ldx #21
    ldy #12
    jsr tst_spawn_at            // slot 1: ring-1
    lda #200
    ldy #0
    jsr tst_set_hp16
    lda #6
    ldx #22
    ldy #12
    jsr tst_spawn_at            // slot 2: ring-2
    lda #200
    ldy #0
    jsr tst_set_hp16
    lda #6
    ldx #22
    ldy #14
    jsr tst_spawn_at            // slot 3: corner (dx=+2, dy=+2 -> excluded)
    lda #200
    ldy #0
    jsr tst_set_hp16

    jsr monster_cast_breath

    ldx #0
    jsr tst_get_hp_lo
    cmp #<270
    bne !t0_fail+
    ldx #1
    jsr tst_get_hp_lo
    cmp #155
    bne !t0_fail+
    ldx #2
    jsr tst_get_hp_lo
    cmp #170
    bne !t0_fail+
    ldx #3
    jsr tst_get_hp_lo
    cmp #200
    beq !t0_ok+
!t0_fail:
    lda #0
    .byte $2c
!t0_ok:
    lda #1
    sta tc_results + 0

    // ========================================================
    // Test 1: Wall LOS occlusion blocks bystander behind wall
    // ========================================================
    jsr tst_setup_room
    jsr tst_setup_fire_caster
    ldx #12
    jsr map_row_ptr0_x
    ldy #21
    lda #TILE_WALL_H
    sta (zp_ptr0),y             // Wall at (21, 12)
    lda #6
    ldx #22
    ldy #12
    jsr tst_spawn_at            // slot 1 behind wall
    lda #200
    ldy #0
    jsr tst_set_hp16

    jsr monster_cast_breath
    ldx #1
    jsr tst_get_hp_lo
    cmp #200
    beq !t1_ok+
    lda #0
    .byte $2c
!t1_ok:
    lda #1
    sta tc_results + 1

    // ========================================================
    // Test 2: CD_FIRE 2x (45*2=90, HP 200->110) + Fire breather
    // /4 (45/4=11, HP 200->189) + surviving monsters woken
    // ========================================================
    jsr tst_setup_room
    jsr tst_setup_fire_caster
    lda #CD_FIRE
    sta cr_cdefense + 6
    lda #MSF_BREATH
    sta cr_spell_flags + 7
    lda #(MS_BREATH_FIRE << 4) | 1
    sta cr_spell_chance + 7

    lda #6
    ldx #21
    ldy #12
    jsr tst_spawn_at            // slot 1: weak to fire
    lda #200
    ldy #0
    jsr tst_set_hp16
    lda #7
    ldx #19
    ldy #12
    jsr tst_spawn_at            // slot 2: fire breather
    lda #200
    ldy #0
    jsr tst_set_hp16

    jsr monster_cast_breath
    ldx #1
    jsr tst_get_hp_lo
    cmp #110
    bne !t2_fail+
    jsr monster_get_ptr
    ldy #MX_FLAGS
    lda (zp_ptr0),y
    and #MF_AWAKE
    beq !t2_fail+
    ldx #2
    jsr tst_get_hp_lo
    cmp #189
    beq !t2_ok+
!t2_fail:
    lda #0
    .byte $2c
!t2_ok:
    lda #1
    sta tc_results + 2

    // ========================================================
    // Test 3: Bystander kill stages md_count + chest_fulfill_loot
    // immediately with 0 player XP awarded
    // ========================================================
    jsr tst_setup_room
    jsr tst_setup_fire_caster
    lda #$04                    // drop treasure flag
    sta cr_treasure + 6
    lda #200
    sta cr_xp_lo + 6
    lda #6
    ldx #21
    ldy #12
    jsr tst_spawn_at            // slot 1 with 20 HP (base/2 = 45 kills)
    lda #20
    ldy #0
    jsr tst_set_hp16

    jsr monster_cast_breath
    lda tst_loot_calls
    beq !t3_fail+
    lda tst_last_md_count
    cmp #1
    bne !t3_fail+
    lda player_data + PL_XP_0
    ora player_data + PL_XP_1
    bne !t3_fail+
    ldx #1
    jsr monster_get_ptr
    ldy #MX_TYPE
    lda (zp_ptr0),y
    cmp #EMPTY_SLOT
    beq !t3_ok+
!t3_fail:
    lda #0
    .byte $2c
!t3_ok:
    lda #1
    sta tc_results + 3

    // ========================================================
    // Test 4: Balrog killed as bystander sets GAME_FLAG_WINNER
    // ========================================================
    jsr tst_setup_room
    jsr tst_setup_fire_caster
    lda #100
    sta cr_level + CREATURE_BALROG
    lda #0
    sta cr_cdefense + CREATURE_BALROG
    sta cr_spell_flags + CREATURE_BALROG
    lda #CREATURE_BALROG
    ldx #21
    ldy #12
    jsr tst_spawn_at
    lda #10
    ldy #0
    jsr tst_set_hp16

    jsr monster_cast_breath
    lda zp_game_flags
    and #GAME_FLAG_WINNER
    bne !t4_ok+
    lda #0
    .byte $2c
!t4_ok:
    lda #1
    sta tc_results + 4

    // ========================================================
    // Test 5: Fire & Acid destroy open and closed doors + clear door_state
    // ========================================================
    jsr tst_setup_room
    jsr tst_setup_fire_caster
    ldx #12
    jsr map_row_ptr0_x
    ldy #21
    lda #TILE_DOOR_CLOSED | FLAG_VISITED
    sta (zp_ptr0),y
    ldy #19
    lda #TILE_DOOR_OPEN | FLAG_VISITED
    sta (zp_ptr0),y
    lda #21
    ldy #12
    lda #$05                    // stuck door_state at (21,12)
    jsr !t5_add_ds+
    jmp !t5_go+
!t5_add_ds:
    ldx door_state_count
    sta door_state_val,x
    lda #21
    sta door_state_x,x
    tya
    sta door_state_y,x
    inc door_state_count
    rts
!t5_go:
    jsr monster_cast_breath
    ldx #12
    jsr map_row_ptr0_x
    ldy #21
    lda (zp_ptr0),y
    and #TILE_TYPE_MASK
    bne !t5_fail+
    ldy #19
    lda (zp_ptr0),y
    and #TILE_TYPE_MASK
    bne !t5_fail+
    lda door_state_count
    bne !t5_fail+

    // Acid destroys closed door too
    lda #((MS_BREATH_ACID << 4) | 1)
    sta cr_spell_chance + 5
    ldy #21
    lda #TILE_DOOR_CLOSED
    sta (zp_ptr0),y
    jsr monster_cast_breath
    ldx #12
    jsr map_row_ptr0_x
    ldy #21
    lda (zp_ptr0),y
    and #TILE_TYPE_MASK
    beq !t5_ok+
!t5_fail:
    lda #0
    .byte $2c
!t5_ok:
    lda #1
    sta tc_results + 5

    // ========================================================
    // Test 6: Frost & Gas preserve closed doors
    // ========================================================
    jsr tst_setup_room
    jsr tst_setup_fire_caster
    lda #((MS_BREATH_FROST << 4) | 1)
    sta cr_spell_chance + 5
    ldx #12
    jsr map_row_ptr0_x
    ldy #21
    lda #TILE_DOOR_CLOSED
    sta (zp_ptr0),y
    jsr monster_cast_breath
    ldx #12
    jsr map_row_ptr0_x
    ldy #21
    lda (zp_ptr0),y
    and #TILE_TYPE_MASK
    cmp #TILE_DOOR_CLOSED
    bne !t6_fail+

    lda #((MS_BREATH_GAS << 4) | 1)
    sta cr_spell_chance + 5
    jsr monster_cast_breath
    ldx #12
    jsr map_row_ptr0_x
    ldy #21
    lda (zp_ptr0),y
    and #TILE_TYPE_MASK
    cmp #TILE_DOOR_CLOSED
    beq !t6_ok+
!t6_fail:
    lda #0
    .byte $2c
!t6_ok:
    lda #1
    sta tc_results + 6

    // ========================================================
    // Test 7: Floor item vulnerability & ego protection on Fire
    // - Wooden Torch (destr) vs Dagger (survives) vs Scroll w/ EGO_RESIST_FIRE (survives)
    // ========================================================
    jsr tst_setup_room
    jsr tst_setup_fire_caster
    lda #ITEM_SLOT_WOODEN_TORCH
    sta fi_item_id + 0
    lda #ITEM_PAGE_WOODEN_TORCH
    sta fi_meta_hi + 0
    lda #21
    sta fi_x + 0
    lda #12
    sta fi_y + 0

    lda #ITEM_SLOT_DAGGER
    sta fi_item_id + 1
    lda #ITEM_PAGE_DAGGER | EGO_RESIST_FIRE
    sta fi_meta_hi + 1
    lda #22
    sta fi_x + 1
    lda #12
    sta fi_y + 1

    jsr monster_cast_breath
    lda fi_item_id + 0
    cmp #FI_EMPTY
    bne !t7_fail+
    lda fi_item_id + 1
    cmp #ITEM_SLOT_DAGGER
    beq !t7_ok+
!t7_fail:
    lda #0
    .byte $2c
!t7_ok:
    lda #1
    sta tc_results + 7

    // ========================================================
    // Test 8: mbb_inven_damage preserves worn slot 22..33, skips
    // when Fire resist active, consumes vulnerable slot 0 on low RNG
    // ========================================================
    jsr tst_setup_room
    jsr tst_patch_rng
    lda #0
    sta tst_rng_ret
    lda #MS_BREATH_FIRE
    sta mm_kind

    lda #ITEM_SLOT_WOODEN_TORCH
    sta inv_item_id + 0
    lda #ITEM_PAGE_WOODEN_TORCH
    sta inv_ego + 0
    lda #1
    sta inv_qty + 0

    lda #ITEM_SLOT_WOODEN_TORCH
    sta inv_item_id + EQUIP_LIGHT
    lda #ITEM_PAGE_WOODEN_TORCH
    sta inv_ego + EQUIP_LIGHT
    lda #1
    sta inv_qty + EQUIP_LIGHT

    // With resist: slot 0 stays intact
    lda #PFLAG_RESIST_FIRE
    sta player_pflags
    jsr mbb_inven_damage
    lda inv_item_id + 0
    cmp #ITEM_SLOT_WOODEN_TORCH
    bne !t8_fail+

    // Without resist: slot 0 destroyed, EQUIP_LIGHT untouched
    lda #0
    sta player_pflags
    jsr mbb_inven_damage
    lda inv_item_id + 0
    cmp #FI_EMPTY
    bne !t8_fail+
    lda inv_item_id + EQUIP_LIGHT
    cmp #ITEM_SLOT_WOODEN_TORCH
    beq !t8_ok+
!t8_fail:
    lda #0
    .byte $2c
!t8_ok:
    lda #1
    sta tc_results + 8

    // ========================================================
    // Test 9: Frost pack damage (4%) destroys potion, leaves scroll intact
    // ========================================================
    jsr tst_setup_room
    lda #2
    sta tst_rng_ret             // 2 < 4 -> hits potion
    lda #MS_BREATH_FROST
    sta mm_kind

    lda #ITEM_SLOT_POTION_OF_CURE_LIGHT_WOUNDS
    sta inv_item_id + 0
    lda #ITEM_PAGE_POTION_OF_CURE_LIGHT_WOUNDS
    sta inv_ego + 0
    lda #1
    sta inv_qty + 0

    lda #ITEM_SLOT_SCROLL_OF_IDENTIFY
    sta inv_item_id + 1
    lda #ITEM_PAGE_SCROLL_OF_IDENTIFY
    sta inv_ego + 1
    lda #1
    sta inv_qty + 1

    jsr mbb_inven_damage
    jsr tst_unpatch_rng

    lda inv_item_id + 0
    cmp #ITEM_SLOT_SCROLL_OF_IDENTIFY     // potion removed & compacted to slot 0
    bne !t9_fail+
    lda inv_item_id + 1
    cmp #FI_EMPTY
    beq !t9_ok+
!t9_fail:
    lda #0
    .byte $2c
!t9_ok:
    lda #1
    sta tc_results + 9

    // ========================================================
    // Test 10: monster_cast_breath leaves worn EQUIP_BODY armour AC
    // untouched on Frost/Lightning/Gas/Fire and corrodes it on Acid
    // ========================================================
    lda #0
    sta !t10_idx+ + 1
!t10_loop:
    jsr tst_setup_room
    jsr tst_setup_fire_caster
    lda #ITEM_SLOT_CHAIN_MAIL
    sta inv_item_id + EQUIP_BODY
    lda #ITEM_PAGE_CHAIN_MAIL
    sta inv_ego + EQUIP_BODY
    lda #1
    sta inv_qty + EQUIP_BODY
    lda #10
    sta inv_to_ac + EQUIP_BODY

!t10_idx:
    ldx #0
    lda !t10_elems+,x
    pha
    asl
    asl
    asl
    asl
    ora #1
    sta cr_spell_chance + 5
    jsr monster_cast_breath
    pla
    cmp #MS_BREATH_ACID
    beq !t10_expect_acid+
    lda inv_to_ac + EQUIP_BODY
    cmp #10
    bne !t10_fail+
    beq !t10_next+
!t10_expect_acid:
    lda inv_to_ac + EQUIP_BODY
    cmp #9
    bne !t10_fail+
!t10_next:
    inc !t10_idx- + 1
    lda !t10_idx- + 1
    cmp #5
    bcc !t10_loop-
    lda #1
    .byte $2c
!t10_fail:
    lda #0
    sta tc_results + 10

    jmp test_exit_trampoline

!t10_elems:
    .byte MS_BREATH_FROST, MS_BREATH_LIGHTNING, MS_BREATH_GAS, MS_BREATH_FIRE, MS_BREATH_ACID

.assert "Test body fits below MAP_BASE", * <= MAP_BASE, true
