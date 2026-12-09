#importonce
// recall.s — Monster recall data structures and tracking
//
// Legacy non-catalog builds use 4 SoA arrays x MAX_CREATURES.
// Catalog builds (HAL_PLATFORM_MONSTER_CATALOG) use persistent
// recall[RECALL_COUNT][4] interleaved [kills, deaths, attacks, spells] per
// catalog species 0..278 accessed through hal_recall_read_byte /
// hal_recall_write_byte with recall_off_lo/hi.

#import "recall_defs.s"
#import "mmu_macros.s"
#if HAL_PLATFORM_AUX_PERSISTENT_DATA && !HAL_MMU_SAW_RECALL_AUX
    .error "HAL_PLATFORM_AUX_PERSISTENT_DATA must be defined before importing mmu_macros.s"
#endif

#if !RECALL_ARRAY_DATA_EXTERNAL && !HAL_PLATFORM_RECALL_CUSTOM
#import "recall_array_data.s"
#endif

// HAL byte-offset interface for persistent recall[RECALL_COUNT][4]
recall_off_lo: .byte 0
recall_off_hi: .byte 0

#if HAL_PLATFORM_MONSTER_CATALOG
recall_cat_id_lo:   .byte 0
recall_cat_id_hi:   .byte 0
recall_last_cat_lo: .byte 0
recall_last_cat_hi: .byte 0
recall_tmp:         .byte 0
recall_tmp2:        .byte 0
recall_tmp3:        .byte 0

#if HAL_PLATFORM_RECALL_CODE_BANKED
#if HAL_PLATFORM_RECALL_IN_MAIN
recall_inc_kills_slot:     :BankedBlk3MainCall(recall_inc_kills_slot_body)
recall_inc_deaths_slot:    :BankedBlk3MainCall(recall_inc_deaths_slot_body)
recall_inc_attacks_slot:   :BankedBlk3MainCall(recall_inc_attacks_slot_body)
recall_or_spell_slot:      :BankedBlk3MainCall(recall_or_spell_slot_body)
#else
recall_inc_kills_slot:     :BankedBlk3Call(recall_inc_kills_slot_body)
recall_inc_deaths_slot:    :BankedBlk3Call(recall_inc_deaths_slot_body)
recall_inc_attacks_slot:   :BankedBlk3Call(recall_inc_attacks_slot_body)
recall_or_spell_slot:      :BankedBlk3Call(recall_or_spell_slot_body)
#endif
:RecallCodeSegment()
#endif

#if !HAL_PLATFORM_RECALL_CUSTOM
// Default RAM/aux-segment accessors over recall_data_start + recall_off_lo/hi.
// hal_recall_read_byte — Input: recall_off_lo/hi. Output: A. Clobbers: A, Y (preserves X, ZP).
hal_recall_read_byte:
    lda zp_ptr1
    pha
    lda zp_ptr1_hi
    pha
    clc
    lda #<recall_data_start
    adc recall_off_lo
    sta zp_ptr1
    lda #>recall_data_start
    adc recall_off_hi
    sta zp_ptr1_hi
    ldy #0
    :RecallRead_ptr1_y()
    tay
    pla
    sta zp_ptr1_hi
    pla
    sta zp_ptr1
    tya
    rts

// hal_recall_write_byte — Input: recall_off_lo/hi, A = byte. Clobbers: A, Y (preserves X, ZP).
hal_recall_write_byte:
    tay
    lda zp_ptr1
    pha
    lda zp_ptr1_hi
    pha
    tya
    pha
    clc
    lda #<recall_data_start
    adc recall_off_lo
    sta zp_ptr1
    lda #>recall_data_start
    adc recall_off_hi
    sta zp_ptr1_hi
    pla
    ldy #0
    :RecallWrite_ptr1_y()
    pla
    sta zp_ptr1_hi
    pla
    sta zp_ptr1
    rts
#endif

// recall_slot_to_cat_id — Resolve active creature slot X to 16-bit catalog ID.
// Input: X = creature slot (0..MAX_CREATURES-1).
// Output: recall_cat_id_lo/hi; C = 1 valid, C = 0 empty/out-of-range.
// Clobbers: A (preserves X, Y)
recall_slot_to_cat_id:
    cpx #TOWN_CREATURE_BASE
    bcc !rstc_dungeon+
    cpx #MAX_CREATURES
    bcs !rstc_invalid+
    txa
    sec
    sbc #TOWN_CREATURE_BASE
    sta recall_cat_id_lo
    lda #0
    sta recall_cat_id_hi
    sec
    rts
!rstc_dungeon:
    cpx #CAT_SLOTS
    bcs !rstc_invalid+
    lda cat_slot_id_hi,x
    bmi !rstc_invalid+
    sta recall_cat_id_hi
    lda cat_slot_id_lo,x
    sta recall_cat_id_lo
    sec
    rts
!rstc_invalid:
    clc
    rts

// recall_set_offset_cat — Compute recall_off_lo/hi = recall_cat_id * 4 + Y.
// Input: recall_cat_id_lo/hi, Y = RECALL_FIELD_* (0..3).
// Clobbers: A (preserves X, Y)
recall_set_offset_cat:
    lda recall_cat_id_lo
    asl
    pha
    lda recall_cat_id_hi
    rol
    sta recall_off_hi
    pla
    asl
    rol recall_off_hi
    sty recall_tmp
    ora recall_tmp
    sta recall_off_lo
    rts

// recall_inc_kills_slot / deaths / attacks — Input: X = slot. Clobbers: A, Y (preserves X).
#if HAL_PLATFORM_RECALL_CODE_BANKED
recall_inc_kills_slot_body:
#else
recall_inc_kills_slot:
#endif
    ldy #RECALL_FIELD_KILLS
    jmp recall_inc_slot_field
#if HAL_PLATFORM_RECALL_CODE_BANKED
recall_inc_deaths_slot_body:
#else
recall_inc_deaths_slot:
#endif
    ldy #RECALL_FIELD_DEATHS
    jmp recall_inc_slot_field
#if HAL_PLATFORM_RECALL_CODE_BANKED
recall_inc_attacks_slot_body:
#else
recall_inc_attacks_slot:
#endif
    ldy #RECALL_FIELD_ATTACKS
recall_inc_slot_field:
    jsr recall_slot_to_cat_id
    bcc !risf_done+
    jsr recall_set_offset_cat
#if HAL_PLATFORM_RECALL_CODE_BANKED && !HAL_PLATFORM_RECALL_IN_MAIN
    jsr hal_recall_read_byte_body
#else
    jsr hal_recall_read_byte
#endif
    cmp #$ff
    beq !risf_done+
    clc
    adc #1
#if HAL_PLATFORM_RECALL_CODE_BANKED && !HAL_PLATFORM_RECALL_IN_MAIN
    jmp hal_recall_write_byte_body
#else
    jmp hal_recall_write_byte
#endif
!risf_done:
    rts

// recall_or_spell_slot — OR spell bit index X (0..7) into recall_spells for slot Y.
// Preserves: X
#if HAL_PLATFORM_RECALL_CODE_BANKED
recall_or_spell_slot_body:
#else
recall_or_spell_slot:
#endif
    stx recall_tmp2
    tya
    tax
    jsr recall_slot_to_cat_id
    bcc !ross_done+
    ldy #RECALL_FIELD_SPELLS
    jsr recall_set_offset_cat
#if HAL_PLATFORM_RECALL_CODE_BANKED && !HAL_PLATFORM_RECALL_IN_MAIN
    jsr hal_recall_read_byte_body
#else
    jsr hal_recall_read_byte
#endif
    ldx recall_tmp2
    ora recall_spell_bit,x
#if HAL_PLATFORM_RECALL_CODE_BANKED && !HAL_PLATFORM_RECALL_IN_MAIN
    jsr hal_recall_write_byte_body
#else
    jsr hal_recall_write_byte
#endif
!ross_done:
    ldx recall_tmp2
    rts

// recall_load_view_counters — Load kills/deaths/attacks/spells for recall_cat_id_lo/hi
// into recall_view_kills..recall_view_spells. Returns A = OR of all 4 bytes (Z=1 if unseen).
// Clobbers: A, Y (preserves X)
#if HAL_PLATFORM_RECALL_IN_MAIN
:RecallViewCodeSegment()
#endif
recall_load_view_counters:
    lda #0
    sta recall_tmp3
    sta recall_tmp2
#if HAL_PLATFORM_RECALL_IN_MAIN
    lda recall_cat_id_lo
    asl
    pha
    lda recall_cat_id_hi
    rol
    sta recall_off_hi
    pla
    asl
    rol recall_off_hi
    sta recall_tmp
#endif
!rlvc_loop:
#if HAL_PLATFORM_RECALL_IN_MAIN
    lda recall_tmp
    ora recall_tmp2
    sta recall_off_lo
    jsr hal_recall_read_byte
#else
    ldy recall_tmp2
    jsr recall_set_offset_cat
#if HAL_PLATFORM_RECALL_CODE_BANKED
    jsr hal_recall_read_byte_body
#else
    jsr hal_recall_read_byte
#endif
#endif
    ldy recall_tmp2
    sta recall_view_kills,y
    ora recall_tmp3
    sta recall_tmp3
    inc recall_tmp2
    lda recall_tmp2
    cmp #4
    bcc !rlvc_loop-
    lda recall_tmp3
    rts
#if HAL_PLATFORM_RECALL_IN_MAIN
:RecallCodeSegment()
#endif
#endif

// Spell bit lookup table, indexed by spell handler (monster_magic.s): the
// eight MSF bits, then Hold Person, which has no bit of its own and marks
// bit 0 (recall shows only SPELLS: YES / NONE, ui_recall.s).
recall_spell_bit:
    .byte 1, 2, 4, 8, 16, 32, 64, 128
    .byte 1

#if HAL_PLATFORM_RECALL_CODE_BANKED
:RecallCodeRestoreSegment()
#endif

// Recall is never cleared: Umoria keeps it across deaths as meta-game
// knowledge, and nothing resets it (recall_clear, unused, went 2026-11-08).
