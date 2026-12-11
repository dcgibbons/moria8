#importonce
#if HAL_PLATFORM_MONSTER_CATALOG
#import "recall_defs.s"
// monster_catalog.s — The VMS Moria monster catalog in far memory
// (prototype, docs/MONSTER_CATALOG_DESIGN.md; HAL_PLATFORM_MONSTER_CATALOG).
//
// The whole catalog (tools/build_catalog.py --engine-out) lives in platform
// far memory in the engine's field encoding. Dungeon creature slots
// 0..CAT_SLOTS-1 hold the species met on this level: a pick that names a
// species not yet loaded fetches its fields into a free slot, and decodes its
// Huffman-coded name (the names' own tree) into that slot's entry of the name
// pool. A slot is free when it is empty or no live monster uses it.
// monster_spawn_level empties every slot. The fetch decodes through
// hd_decode_buf: no pick_creature_type caller holds a decoded string across
// the pick (spawn level, special rooms, chest and spell summons, polymorph).
//
// Picks follow VMS 4.8 alloc_monster (misc.inc): 1 in MON_NASTY is out of
// depth, at level dlvl + |randnor(0,4)| + 1 (at most MAX_MONS_LEVEL), with
// VMS's base that lacks + m_level[0]; an out-of-depth pick of a creature this
// port leaves out falls back to the normal pick. The normal pick is uniform
// over the playable creatures of levels 1..dlvl (1..MAX_MONS_LEVEL deeper).
//
// Platform (platforms/shared/catalog/*.s placed by the port's HAL file):
// - catalog_index.s resident, or mapped by :CatalogMap() while picking;
// - catalog_fields.s read by :CatalogFieldRead() = A <- (zp_ptr0),y;
// - catalog_names.s read through the Huffman reads (:HuffDbReadPtr1());
// - the name pool CATALOG_NAME_POOL_BASE, written by :CatalogPoolWrite()
//   = A -> (zp_ptr1),y (A, X, Y and flags kept);
// - :CatalogMap() / :CatalogUnmap() around each pick, fetch or refetch.
// Disk-record ports (HAL_PLATFORM_CATALOG_RECORDS: C64, Plus/4) instead
// provide catalog_fetch_record, which reads creature cat_id's whole record
// (platforms/commodore/common/catalog_records.s) into cat_record from the
// REU or the drive, called unmapped; the names are plain screen codes.

.const CAT_SLOTS     = CATALOG_DUNGEON_CREATURES
.const CAT_NAME_SIZE = 32            // A pool entry: the name and its 0
.const CAT_MON_NASTY = 50            // VMS mon_nasty
.const CAT_WIN_LEVEL = 50            // VMS win_mon_appear
.const CAT_MAX_SIGHT = 20            // VMS max_sight
.const CAT_MALLOC_CHANCE = 160       // VMS max_malloc_chance: 1 in 160 turns a new monster
.const CAT_SUMMON_ADJ = 2            // VMS mon$summon_adj
.const CAT_GEN_RESERVE = 6           // Rows generation and wanderers leave for breeders and summons
.const CAT_LEVELS    = CATALOG_MAX_MONS_LEVEL + 1
.const CAT_AREA_SCALE = round(256 * MAP_COLS * MAP_ROWS / (198 * 66))   // Population scale, /256

.assert "Catalog slots fit the dungeon creature rows", CAT_SLOTS <= MAX_DUNGEON_CREATURES, true
.assert "Catalog slots fit live monster table", CAT_SLOTS <= MAX_MONSTERS, true
.assert "Catalog name pool holds one name per slot", CAT_SLOTS * CAT_NAME_SIZE <= CATALOG_NAME_POOL_END - CATALOG_NAME_POOL_BASE + 1, true
.assert "Catalog names fit a pool entry", CATALOG_NAME_MAX < CAT_NAME_SIZE, true
.assert "Catalog town ids end on an availability byte", CATALOG_TOWN_COUNT & 7, 0
.assert "Catalog playable counts follow the raw counts", cat_level_playable, cat_level_raw + CAT_LEVELS
.assert "Catalog undead bitmap follows playable counts", cat_undead, cat_level_playable + CAT_LEVELS
.assert "Catalog undead bitmap spans 35 bytes", catalog_index_end - cat_undead, floor((CATALOG_COUNT + 7) / 8)
.assert "Catalog fields are the engine's tier fields", CATALOG_SOA_FIELDS, NUM_SOA_FIELDS - 2
.assert "Catalog extended fields count", CATALOG_EXT_FIELDS, 8
.assert "Catalog ids fit 9 bits", CATALOG_COUNT <= 512, true

// Species table: the catalog id in each slot; id hi $FF = empty. Saved as
// one block (save.s door-state table), so the two arrays stay adjacent.
cat_slot_id_lo: .fill CAT_SLOTS, 0
cat_slot_id_hi: .fill CAT_SLOTS, $ff
cat_slot_id_end:
cat_id_lo:  .byte 0
cat_id_hi:  .byte 0
cat_slot:   .byte 0
cat_tmp:    .byte 0
cat_level:  .byte 0
cat_level_adj: .byte 0          // 0; CAT_SUMMON_ADJ a summon; $ff any level (polymorph)
cat_rcl_id_lo:  .byte 0
cat_rcl_id_hi:  .byte 0
cat_rcl_rem_lo: .byte 0
cat_rcl_rem_hi: .byte 0
cat_rcl_field:  .byte 0
cat_rcl_out:    .byte 0

#if HAL_PLATFORM_MONSTER_CATALOG_BANKED
catalog_reset_slots:        :BankedBlk3Call(catalog_reset_slots_body)
catalog_refetch_slots:      :BankedBlk3Call(catalog_refetch_slots_body)
catalog_population:         :BankedBlk3Call(catalog_population_body)
catalog_place_win_creature: :BankedBlk3Call(catalog_place_win_creature_body)
catalog_place_wanderer:     :BankedBlk3Call(catalog_place_wanderer_body)
catalog_slot_for_id:        :BankedBlk3Call(catalog_slot_for_id_body)
catalog_slot_is_balrog:     :BankedBlk3Call(catalog_slot_is_balrog_body)
pick_creature_type:         :BankedBlk3Call(pick_creature_type_body)
pick_any_creature_type:     :BankedBlk3Call(pick_any_creature_type_body)
pick_summon_creature_type:  :BankedBlk3Call(pick_summon_creature_type_body)
:MonsterCatalogCodeSegment()
#endif

// catalog_reset_slots — Empty every species slot (a new level).
// Clobbers: A, X
#if HAL_PLATFORM_MONSTER_CATALOG_BANKED
catalog_reset_slots_body:
#else
catalog_reset_slots:
#endif
    ldx #CAT_SLOTS - 1
    lda #$ff
!crs_loop:
    sta cat_slot_id_hi,x
    dex
    bpl !crs_loop-
    lda #0
    sta active_dungeon_count
    rts

// pick_creature_type — Pick a creature for the current dungeon level.
// pick_summon_creature_type — The same for a summoned creature: VMS misc.inc
// summon_monster picks from levels 1 to dlvl + mon$summon_adj (at most
// max_mons_level) with no out-of-depth roll (scrolls, staffs, monster
// spells, summoning traps and chests).
// In town (VMS dun_level 0: randint(m_level[0])) either is a townsperson.
// pick_any_creature_type — Any level 1-40, at any depth, town included (VMS
// spells.inc poly_monster / mass_poly: randint(m_level[max_mons_level]) +
// m_level[0]): cat_level_adj = $ff saturates cat_pick_id to max_mons_level.
// Output: A = creature slot
// Clobbers: X, Y, zp_temp3, zp_temp4
#if HAL_PLATFORM_MONSTER_CATALOG_BANKED
pick_any_creature_type_body:
#else
pick_any_creature_type:
#endif
    lda #$ff
    sta cat_level_adj
    bne !pct_dungeon+
#if HAL_PLATFORM_MONSTER_CATALOG_BANKED
pick_summon_creature_type_body:
#else
pick_summon_creature_type:
#endif
    lda #CAT_SUMMON_ADJ
    .byte $2c                   // BIT abs: skip lda #0
#if HAL_PLATFORM_MONSTER_CATALOG_BANKED
pick_creature_type_body:
#else
pick_creature_type:
#endif
    lda #0
    sta cat_level_adj
    lda zp_player_dlvl
    bne !pct_dungeon+
    lda #TOWN_CREATURE_COUNT
    jsr rng_range
    clc
    adc #TOWN_CREATURE_BASE
    rts
!pct_dungeon:
    jsr cat_save_zp
    :CatalogMap()
    jsr cat_pick_id
    jmp cat_slot_mapped

// catalog_slot_for_id — The slot of catalog creature cat_id_lo/hi, fetched
// on first use (the win creatures, wizard summons).
// Output: A = creature slot
// Clobbers: X, Y, zp_temp3, zp_temp4
#if HAL_PLATFORM_MONSTER_CATALOG_BANKED
catalog_slot_for_id_body:
#else
catalog_slot_for_id:
#endif
    jsr cat_save_zp
    :CatalogMap()
cat_slot_mapped:
    jsr cat_find_slot           // X = slot; C = 1: the species must be fetched
    stx cat_slot
    bcc !csm_done+
    jsr cat_fetch
!csm_done:
    :CatalogUnmap()
!csm_restore:
    pla
    sta zp_ptr1_hi
    pla
    sta zp_ptr1
    pla
    sta zp_ptr0_hi
    pla
    sta zp_ptr0
    pla
    sta zp_temp2
    pla
    sta zp_temp1
    pla
    sta zp_temp0
    lda cat_slot
    rts

cat_restore_zp_keep_c:
    pla
    sta zp_ptr1_hi
    pla
    sta zp_ptr1
    pla
    sta zp_ptr0_hi
    pla
    sta zp_ptr0
    pla
    sta zp_temp2
    pla
    sta zp_temp1
    pla
    sta zp_temp0
    rts

// cat_save_zp — Push the zero page the catalog routines use beyond the
// picker contract (zp_temp0-2, zp_ptr0, zp_ptr1) under the caller's return.
// Clobbers: A, X
cat_save_zp:
    pla
    tax                         // Own return address lo
    pla
    sta cat_tmp                 // Own return address hi
    lda zp_temp0
    pha
    lda zp_temp1
    pha
    lda zp_temp2
    pha
    lda zp_ptr0
    pha
    lda zp_ptr0_hi
    pha
    lda zp_ptr1
    pha
    lda zp_ptr1_hi
    pha
    lda cat_tmp
    pha
    txa
    pha
    rts

// catalog_refetch_slots — Reload every occupied slot's species (after a
// saved game restores the species table). Recall is kept: it was saved.
// Clobbers: A, X, Y, zp_ptr0, zp_ptr1
#if HAL_PLATFORM_MONSTER_CATALOG_BANKED
catalog_refetch_slots_body:
#else
catalog_refetch_slots:
#endif
    lda #0
    sta active_dungeon_count
    :CatalogMap()
    ldx #0
!crf_loop:
    stx cat_slot
    lda cat_slot_id_hi,x
    bmi !crf_next+
    sta cat_id_hi
    lda cat_slot_id_lo,x
    sta cat_id_lo
    jsr cat_fetch
!crf_next:
    ldx cat_slot
    inx
    cpx #CAT_SLOTS
    bcc !crf_loop-
    :CatalogUnmap()
    rts

// cat_find_slot — The slot holding cat_id, else a free one.
// Output: X = slot; C = 0 loaded, C = 1 free (fetch needed)
// Clobbers: A, Y, zp_ptr0
cat_find_slot:
    ldx #CAT_SLOTS - 1
!cfs_loop:
    lda cat_slot_id_lo,x
    cmp cat_id_lo
    bne !cfs_next+
    lda cat_slot_id_hi,x
    cmp cat_id_hi
    beq !cfs_loaded+
!cfs_next:
    dex
    bpl !cfs_loop-
    inx                         // X = 0
!cfs_free:
    lda cat_slot_id_hi,x
    bmi !cfs_fresh+             // Empty
    jsr cat_slot_in_use
    bcc !cfs_fresh+
    inx
    cpx #CAT_SLOTS
    bcc !cfs_free-
    // Every slot holds a live species; reuse the last slot so slot 0
    // (seeded first for DL50+ win creature) is not cloned.
    ldx #CAT_SLOTS - 1
!cfs_loaded:
    clc
    rts
!cfs_fresh:
    sec
    rts

// cat_slot_in_use — C = 1 when a live monster is of slot X.
// Clobbers: A, Y, zp_ptr0 (X preserved)
cat_slot_in_use:
    stx cat_tmp
    ldx #MAX_MONSTERS - 1
!csiu_loop:
    jsr monster_get_ptr
    ldy #MX_TYPE
    lda (zp_ptr0),y
    cmp cat_tmp
    beq !csiu_used+
    dex
    bpl !csiu_loop-
    ldx cat_tmp
    clc
    rts
!csiu_used:
    ldx cat_tmp
    sec
    rts

// cat_fetch — Copy catalog creature cat_id into slot cat_slot, and decode
// its name into the slot's pool entry (cr_name_lo/hi point there).
// Clobbers: A, X, Y, zp_ptr0, zp_ptr1
cat_fetch:
    ldx cat_slot
    lda cat_id_lo
    sta cat_slot_id_lo,x
    lda cat_id_hi
    sta cat_slot_id_hi,x
    inx
    cpx active_dungeon_count
    bcc !cf_count_ok+
    stx active_dungeon_count
!cf_count_ok:
#if HAL_PLATFORM_CATALOG_RECORDS
    // The whole record at once: the drive reads by sector, not by field.
    :CatalogUnmap()
    jsr catalog_fetch_record
    jsr catalog_fetch_ext
    jsr cat_store_ext_slot
    :CatalogMap()
    ldx #0
!cf_field:
    lda ltb_dst_lo,x
    sta zp_ptr1
    lda ltb_dst_hi,x
    sta zp_ptr1_hi
    lda cat_record + 2,x        // After the record's id
    ldy cat_slot
    sta (zp_ptr1),y
    inx
    cpx #CATALOG_SOA_FIELDS
    bne !cf_field-
    jsr cat_pool_entry
    ldy #$ff
!cf_name:
    iny
    lda cat_record + CATALOG_RECORD_NAME,y
    :CatalogPoolWrite()
    bne !cf_name-
    rts
.assert "Catalog records hold the engine fields after the id", CATALOG_RECORD_NAME, 2 + CATALOG_SOA_FIELDS
.assert "Catalog record names fit a pool entry", CATALOG_RECORD_SIZE - CATALOG_RECORD_NAME <= CAT_NAME_SIZE, true
#else
    clc                         // Field 0 of creature cat_id
    lda #<catalog_fields
    adc cat_id_lo
    sta zp_ptr0
    lda #>catalog_fields
    adc cat_id_hi
    sta zp_ptr0_hi
    ldx #0
!cf_field:
    lda ltb_dst_lo,x
    sta zp_ptr1
    lda ltb_dst_hi,x
    sta zp_ptr1_hi
    ldy #0
    :CatalogFieldRead()
    ldy cat_slot
    sta (zp_ptr1),y
    clc                         // The creature's next field
    lda zp_ptr0
    adc #<CATALOG_COUNT
    sta zp_ptr0
    lda zp_ptr0_hi
    adc #>CATALOG_COUNT
    sta zp_ptr0_hi
    inx
    cpx #CATALOG_SOA_FIELDS
    bne !cf_field-

    // The name: its stream from cat_name_lo/hi[id], decoded with the names' tree.
    clc
    lda #<cat_name_lo
    adc cat_id_lo
    sta zp_ptr1
    lda #>cat_name_lo
    adc cat_id_hi
    sta zp_ptr1_hi
    ldy #0
    :HuffDbReadPtr1()
    pha                         // Stream lo
    clc
    lda zp_ptr1
    adc #<CATALOG_COUNT
    sta zp_ptr1
    lda zp_ptr1_hi
    adc #>CATALOG_COUNT
    sta zp_ptr1_hi
    :HuffDbReadPtr1()
    sta zp_ptr0_hi
    pla
    sta zp_ptr0
    ldx #3
!cf_tree:
    lda cat_names_tree,x
    sta hd_tree_left_ptr,x
    dex
    bpl !cf_tree-
    jsr huff_decode_from_ptr    // hd_decode_buf
    ldx #3
!cf_corpus:
    lda cat_corpus_tree,x
    sta hd_tree_left_ptr,x
    dex
    bpl !cf_corpus-
    jsr cat_pool_entry
    ldy #$ff
!cf_name:
    iny
    lda hd_decode_buf,y
    :CatalogPoolWrite()
    lda hd_decode_buf,y
    bne !cf_name-
    :CatalogUnmap()
    jsr catalog_fetch_ext
    jsr cat_store_ext_slot
    :CatalogMap()
    rts
.assert "hd_tree_right_ptr follows hd_tree_left_ptr", hd_tree_right_ptr, hd_tree_left_ptr + 2

// The decoder's tree pointers: the names' tree, then the corpus's back.
cat_names_tree:  .word catn_tree_left, catn_tree_right
cat_corpus_tree: .word huff_tree_left, huff_tree_right
#endif

// cat_store_ext_slot — Copy cat_ext_record[0..7] into slot cat_slot of
// contiguous cr_atk2_type..cr_cdefense.
// Clobbers: A, X, Y, zp_ptr1
cat_store_ext_slot:
    lda #<cr_atk2_type
    sta zp_ptr1
    lda #>cr_atk2_type
    sta zp_ptr1_hi
    ldy cat_slot
    ldx #0
!cses_loop:
    lda cat_ext_record,x
    sta (zp_ptr1),y
    lda zp_ptr1
    clc
    adc #MAX_CREATURES
    sta zp_ptr1
    bcc !+
    inc zp_ptr1_hi
!:  inx
    cpx #CATALOG_EXT_FIELDS
    bcc !cses_loop-
    rts

// cat_pool_entry — zp_ptr1 = slot cat_slot's name pool entry,
// CATALOG_NAME_POOL_BASE + slot * 32, and cr_name_lo/hi point there.
// Clobbers: A, X
cat_pool_entry:
    lda cat_slot
    lsr
    lsr
    lsr
    sta zp_ptr1_hi
    lda cat_slot
    asl
    asl
    asl
    asl
    asl
    clc
    adc #<CATALOG_NAME_POOL_BASE
    sta zp_ptr1
    ldx cat_slot
    sta cr_name_lo,x
    lda zp_ptr1_hi
    adc #>CATALOG_NAME_POOL_BASE
    sta zp_ptr1_hi
    sta cr_name_hi,x
    rts
.assert "Catalog slot name entries are 32 bytes", CAT_NAME_SIZE, 32

// cat_pick_id — VMS alloc_monster's creature for zp_player_dlvl > 0, or
// summon_monster's for cat_level_adj = CAT_SUMMON_ADJ, or poly_monster's
// (any level, any depth) for cat_level_adj = $ff.
// Fields bank mapped. Output: cat_id_lo/hi
// Clobbers: A, X, Y, zp_temp0-zp_temp4
cat_pick_id:
    lda zp_player_dlvl
    clc
    adc cat_level_adj
    bcs !cpi_deep+
    cmp #CAT_LEVELS
    bcc !cpi_in_range+
!cpi_deep:
    lda #CATALOG_MAX_MONS_LEVEL     // Deeper than the catalog: no out-of-depth roll
    sta cat_level
    bne !cpi_normal+
!cpi_in_range:
    sta cat_level
    ldx cat_level_adj
    bne !cpi_normal+            // A summon: no out-of-depth roll
    lda #CAT_MON_NASTY
    jsr rng_range
    bne !cpi_normal+
    // Out of depth: T = dlvl + |randnor(0,4)| + 1. The sum of four rolls of
    // 0-6 less 12 has mean 0 and standard deviation 4.
    lda #<-12
    sta cat_tmp
    ldy #4
!cpi_nor:
    lda #7
    jsr rng_range               // Preserves Y
    clc
    adc cat_tmp
    sta cat_tmp
    dey
    bne !cpi_nor-
    lda cat_tmp
    bpl !cpi_abs+
    eor #$ff
    clc
    adc #1
!cpi_abs:
    sec                         // + 1
    adc cat_level
    cmp #CAT_LEVELS
    bcc !cpi_t_ok+
    lda #CATALOG_MAX_MONS_LEVEL
!cpi_t_ok:
    sta cat_tmp                 // T
    // id = base + randint(count[T]), base = m_level[T-1] as VMS sums it:
    // the town count for T = 1, else levels 1..T-1 without the town (VMS
    // misc.inc alloc_monster lacks + m_level[0]).
    tay
    dey
    jsr cat_sum_levels          // zp_temp0/1 = raw count of levels 1..T-1
    lda cat_tmp
    cmp #1
    bne !cpi_base+
    lda #CATALOG_TOWN_COUNT
    sta zp_temp0
!cpi_base:
    ldx cat_tmp
    lda cat_level_raw,x
    jsr rng_range
    clc
    adc zp_temp0
    sta cat_id_lo
    lda zp_temp1
    adc #0
    sta cat_id_hi
    rts
!cpi_normal:
    // Uniform over levels 1..L (all 279 catalog species are playable in Phase 5).
    ldy cat_level
    jsr cat_sum_levels          // zp_temp0/1 = raw count of levels 1..L
    jsr rng_range_word          // zp_temp2/3 = r in [0, count - 1]
    lda zp_temp2
    clc
    adc #CATALOG_TOWN_COUNT
    sta cat_id_lo
    lda zp_temp3
    adc #0
    sta cat_id_hi
    rts

// cat_sum_levels — zp_temp0/1 = sum of cat_level_raw[1 .. Y].
// Clobbers: A, X, Y
cat_sum_levels:
    ldx #0
    stx zp_temp0
    stx zp_temp1
    cpy #0
    beq !csl_done+
!csl_loop:
    inx
    lda cat_level_raw,x
    clc
    adc zp_temp0
    sta zp_temp0
    bcc !csl_next+
    inc zp_temp1
!csl_next:
    dey
    bne !csl_loop-
!csl_done:
    rts

// catalog_population — VMS's monster count for a new level:
// randint(8) + 14 + alloc_level, alloc_level = dlvl / 3 within 2..10,
// scaled by map area on ports smaller than VMS's 198x66.
// Output: A = count
// Clobbers: X, Y, zp_temp3, zp_temp4, zp_math_a/b
#if HAL_PLATFORM_MONSTER_CATALOG_BANKED
catalog_population_body:
#else
catalog_population:
#endif
    lda zp_player_dlvl
    sta zp_math_a
    lda #0
    sta zp_math_b
    ldx #3
    jsr math_div_16x8
    lda zp_math_a
    cmp #2
    bcs !cp_lo_ok+
    lda #2
!cp_lo_ok:
    cmp #11
    bcc !cp_hi_ok+
    lda #10
!cp_hi_ok:
    sta cat_tmp
    lda #8
    jsr rng_range
    sec                         // randint(8) = rng_range(8) + 1
    adc #14
    adc cat_tmp
.if (MAP_COLS * MAP_ROWS != 198 * 66) {
    // Scaled by map area against VMS's 198x66 (maintainer, 2026-11-02):
    // count * CAT_AREA_SCALE / 256, rounded; 5-9 on 80x48.
    ldx #CAT_AREA_SCALE
    jsr math_multiply           // zp_math_a/b = count * scale
    cmp #$80                    // A = lo: C = round up
    lda zp_math_b
    adc #0
}
    rts
.assert "Catalog area scale is a fraction", CAT_AREA_SCALE > 0 && CAT_AREA_SCALE <= 256, true
.assert "Recall count matches catalog creature count", RECALL_COUNT, CATALOG_COUNT

// catalog_recall_match_and_fill — Find next encountered species (0..CATALOG_COUNT-1)
// whose display char matches recall_query_sc, populate recall_view_* and
// creature_name_buf without modifying active level slots.
// Output: C = 1 found (recall_view_* & creature_name_buf populated), C = 0 none.
// Clobbers: everything except preserved caller ZP (zp_temp0-2, zp_ptr0, zp_ptr1)
#if CATALOG_RECALL_SEGMENT_CUSTOM
    :CatalogRecallSegment()
#endif
crl_field_idx:
    .byte 0, 1, 3, 4, 5, 6, 7, 12, 13, 14, 15, 16, 17, 18, 19
crl_field_idx_end:
.assert "Recall view field table matches view struct", crl_field_idx_end - crl_field_idx, recall_view_spell_flags - recall_view_display + 1

catalog_recall_match_and_fill:
    jsr cat_save_zp
    lda recall_query_sc
    cmp recall_last_sc
    bne !crl_start_zero+
    clc
    lda recall_last_cat_lo
    adc #1
    sta cat_rcl_id_lo
    lda recall_last_cat_hi
    adc #0
    sta cat_rcl_id_hi
    cmp #>CATALOG_COUNT
    bcc !crl_start_ok+
    bne !crl_start_zero+
    lda cat_rcl_id_lo
    cmp #<CATALOG_COUNT
    bcc !crl_start_ok+
!crl_start_zero:
    lda #0
    sta cat_rcl_id_lo
    sta cat_rcl_id_hi
!crl_start_ok:
    lda #<CATALOG_COUNT
    sta cat_rcl_rem_lo
    lda #>CATALOG_COUNT
    sta cat_rcl_rem_hi
!crl_loop:
    lda cat_rcl_id_lo
    sta recall_cat_id_lo
    lda cat_rcl_id_hi
    sta recall_cat_id_hi
    jsr recall_load_view_counters
    bne !crl_check_disp+
    jmp !crl_next+
!crl_check_disp:
    lda cat_rcl_id_lo
    sta cat_id_lo
    lda cat_rcl_id_hi
    sta cat_id_hi
#if HAL_PLATFORM_CATALOG_RECORDS
    jsr catalog_fetch_record
    lda cat_record + 2
    cmp recall_query_sc
    beq !crl_rec_hit+
    jmp !crl_next+
!crl_rec_hit:
    ldx #0
!crl_rec_fields:
    ldy crl_field_idx,x
    lda cat_record + 2,y
    sta recall_view_display,x
    inx
    cpx #15
    bcc !crl_rec_fields-
    ldy #$ff
!crl_rec_name:
    iny
    cpy #31
    bcs !crl_rec_name_nul+
    lda cat_record + CATALOG_RECORD_NAME,y
    sta creature_name_buf,y
    bne !crl_rec_name-
    beq !crl_found+
!crl_rec_name_nul:
    lda #0
    sta creature_name_buf,y
    beq !crl_found+
#else
    :CatalogMap()
    clc
    lda #<catalog_fields
    adc cat_id_lo
    sta zp_ptr0
    lda #>catalog_fields
    adc cat_id_hi
    sta zp_ptr0_hi
    ldy #0
    :CatalogFieldRead()
    cmp recall_query_sc
    beq !crl_fld_hit+
    :CatalogUnmap()
    jmp !crl_next+
!crl_fld_hit:
    lda #0
    sta cat_rcl_field
    sta cat_rcl_out
!crl_fld_loop:
    ldx cat_rcl_out
    lda cat_rcl_field
    cmp crl_field_idx,x
    bne !crl_fld_skip+
    ldy #0
    :CatalogFieldRead()
    ldx cat_rcl_out
    sta recall_view_display,x
    inc cat_rcl_out
    lda cat_rcl_out
    cmp #15
    bcs !crl_fld_name+
!crl_fld_skip:
    clc
    lda zp_ptr0
    adc #<CATALOG_COUNT
    sta zp_ptr0
    lda zp_ptr0_hi
    adc #>CATALOG_COUNT
    sta zp_ptr0_hi
    inc cat_rcl_field
    bne !crl_fld_loop-
!crl_fld_name:
    clc
    lda #<cat_name_lo
    adc cat_id_lo
    sta zp_ptr1
    lda #>cat_name_lo
    adc cat_id_hi
    sta zp_ptr1_hi
    ldy #0
    :HuffDbReadPtr1()
    pha
    clc
    lda zp_ptr1
    adc #<CATALOG_COUNT
    sta zp_ptr1
    lda zp_ptr1_hi
    adc #>CATALOG_COUNT
    sta zp_ptr1_hi
    :HuffDbReadPtr1()
    sta zp_ptr0_hi
    pla
    sta zp_ptr0
    ldx #3
!crl_ntree:
    lda cat_names_tree,x
    sta hd_tree_left_ptr,x
    dex
    bpl !crl_ntree-
    jsr huff_decode_from_ptr
    ldx #3
!crl_ctree:
    lda cat_corpus_tree,x
    sta hd_tree_left_ptr,x
    dex
    bpl !crl_ctree-
    :CatalogUnmap()
    ldy #$ff
!crl_cpname:
    iny
    cpy #31
    bcs !crl_cpname_nul+
    lda hd_decode_buf,y
    sta creature_name_buf,y
    bne !crl_cpname-
    beq !crl_found+
!crl_cpname_nul:
    lda #0
    sta creature_name_buf,y
#endif
!crl_found:
    jsr catalog_fetch_ext
    ldx #CATALOG_EXT_FIELDS - 1
!crl_ext_copy:
    lda cat_ext_record,x
    sta recall_view_atk2_type,x
    dex
    bpl !crl_ext_copy-
    lda cat_rcl_id_lo
    sta recall_last_cat_lo
    sta recall_last_idx
    lda cat_rcl_id_hi
    sta recall_last_cat_hi
    lda recall_query_sc
    sta recall_last_sc
    sec
    jmp cat_restore_zp_keep_c
!crl_next:
    inc cat_rcl_id_lo
    bne !+
    inc cat_rcl_id_hi
!:  lda cat_rcl_id_hi
    cmp #>CATALOG_COUNT
    bcc !crl_id_ok+
    bne !crl_id_wrap+
    lda cat_rcl_id_lo
    cmp #<CATALOG_COUNT
    bcc !crl_id_ok+
!crl_id_wrap:
    lda #0
    sta cat_rcl_id_lo
    sta cat_rcl_id_hi
!crl_id_ok:
    lda cat_rcl_rem_lo
    bne !+
    dec cat_rcl_rem_hi
!:  dec cat_rcl_rem_lo
    lda cat_rcl_rem_lo
    ora cat_rcl_rem_hi
    beq !crl_miss+
    jmp !crl_loop-
!crl_miss:
    lda #0
    sta recall_last_sc
    clc
    jmp cat_restore_zp_keep_c
#if CATALOG_RECALL_SEGMENT_CUSTOM
    :CatalogRecallRestoreSegment()
#endif

// catalog_place_win_creature — From VMS win_mon_appear on, until the game is
// won, an awake Evil Iggy or Balrog lands beyond sight of the player (VMS
// misc.inc place_win_monster), at level generation.
// catalog_place_wanderer — The turn's new monster (VMS moria.inc: 1 in
// max_malloc_chance turns, alloc_monster(floor_set, 1, max_sight, false);
// Umoria monsterPlaceNewWithinDistance): an awake creature of the level's
// mix (a townsperson in town) beyond sight of the player, while the table
// keeps CAT_GEN_RESERVE rows for breeders and summons.
// catalog_place_far — Either: C = 1 the win creature, C = 0 a wanderer.
// "Beyond sight" is Chebyshev distance > max_sight, as Moria8 measures
// monster distance. A port short of resident room places these with
// :CatalogWinBegin()/:CatalogWinEnd() (the C64's $F000 runtime) and calls
// them through tramp_catalog_place_win / tramp_catalog_place_wanderer.
// Clobbers: everything
    :CatalogWinBegin()
#if !HAL_PLATFORM_CATALOG_WIN_TRAMPOLINE
#if HAL_PLATFORM_MONSTER_CATALOG_BANKED
catalog_place_win_creature_body:
#else
catalog_place_win_creature:
#endif
    sec
    .byte $24                   // BIT zp: skip the clc
#if HAL_PLATFORM_MONSTER_CATALOG_BANKED
catalog_place_wanderer_body:
#else
catalog_place_wanderer:
#endif
    clc
#endif
catalog_place_far:
    bcs !cpw_win_due+
    lda zp_mon_count
    cmp #MAX_MONSTERS - CAT_GEN_RESERVE
    bcc !cpw_start+             // C = 0: a wanderer
    rts
!cpw_win_due:
    lda zp_player_dlvl
    cmp #CAT_WIN_LEVEL
    bcc !cpw_done+
    lda zp_game_flags
    and #GAME_FLAG_WINNER       // C = 1 kept: the win creature
    bne !cpw_done+
!cpw_start:
    php                         // C = which creature
    lda #32
    sta cat_level               // Placement tries
!cpw_try:
    jsr find_monster_floor
    bcc !cpw_retry+
    lda ms_spawn_x
    sec
    sbc zp_player_x
    bcs !cpw_dx+
    eor #$ff
    adc #1
!cpw_dx:
    cmp #CAT_MAX_SIGHT + 1
    bcs !cpw_place+
    lda ms_spawn_y
    sec
    sbc zp_player_y
    bcs !cpw_dy+
    eor #$ff
    adc #1
!cpw_dy:
    cmp #CAT_MAX_SIGHT + 1
    bcs !cpw_place+
!cpw_retry:
    dec cat_level
    bne !cpw_try-
    plp
!cpw_done:
    rts
!cpw_place:
    plp
    bcs !cpw_win+
    inc zp_dirty_count          // A turn's spawn redraws (TURN_RENDER_CONTRACT); never fails below the reserve
#if HAL_PLATFORM_MONSTER_CATALOG_BANKED
    jsr pick_creature_type_body // A townsperson in town
#else
    jsr pick_creature_type      // A townsperson in town
#endif
    jmp !cpw_spawn+
!cpw_win:
    lda #2
    jsr rng_range
    clc
    adc #<CATALOG_IGGY_ID
    sta cat_id_lo
    lda #>CATALOG_IGGY_ID
    sta cat_id_hi
#if HAL_PLATFORM_MONSTER_CATALOG_BANKED
    jsr catalog_slot_for_id_body
#else
    jsr catalog_slot_for_id
#endif
!cpw_spawn:
    jmp monster_spawn_awake
    :CatalogWinEnd()
.assert "Wanderers leave rows free", CAT_GEN_RESERVE > 0 && CAT_GEN_RESERVE < MAX_MONSTERS, true
.assert "Catalog win creatures are adjacent", CATALOG_BALROG_ID, CATALOG_IGGY_ID + 1
.assert "Catalog win ids share a high byte", >CATALOG_IGGY_ID, >CATALOG_BALROG_ID

// catalog_slot_is_balrog — Z = 1 when slot X holds the Balrog.
// Clobbers: A
#if HAL_PLATFORM_MONSTER_CATALOG_BANKED
catalog_slot_is_balrog_body:
#else
catalog_slot_is_balrog:
#endif
    cpx #CAT_SLOTS
    bcs !csib_no+
    lda cat_slot_id_lo,x
    cmp #<CATALOG_BALROG_ID
    bne !csib_no+
    lda cat_slot_id_hi,x
    cmp #>CATALOG_BALROG_ID
    rts
!csib_no:
    lda #1                      // Z = 0
    rts
#if HAL_PLATFORM_MONSTER_CATALOG_BANKED
:MonsterCatalogCodeRestoreSegment()
#endif
#endif
