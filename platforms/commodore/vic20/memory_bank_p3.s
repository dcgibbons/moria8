#importonce
// memory_bank_p3.s — Commodore VIC-20 Penultimate+3dcr (280 KB via $9806) banking layer.
//
// Drop-in replacement for memory_bank.s when built with -define VIC20_P3DCR.
//
// Hardware invariants verified on physical Penultimate+3dcr ($9806 / POKE 38918,n):
//   - $9806 bits 0..2 swap ALL five expansion blocks ($0400-$0FFF, $2000-$7FFF, $A000-$BFFF)
//     across 8 banks x 35 KB = 280 KB. Bank 0 is active during all normal code execution.
//   - Internal VIC-20 RAM ($0000-$03FF, $1000-$1FFF) stays fixed across $9806 switches.
//   - Hardware requires ~6-11 CPU cycles after STA $9806 to settle; p3_set_bank_a in
//     P3FixedB ($0293-$0313) waits 14 cycles (18 via p3_settle_17) after STA $9806 before returning.
//
// 280 KB Backing Bank Map (Banks 1..6; Bank 7 used as boot unpack scratch):
//   Bank 0 : Active execution bank (VicLowTramp $09C0, TierPool $2000, Default $2400,
//            active BLK3 $6000-$7FFF, active BLK5 $A000-$BFFF)
//   Bank 1 : VicBlk3Main ($2000), VicBlk3Monster ($4000), VicBlk3Aux ($6000),
//            font_4x8_left ($A800), font_4x8_right ($AC00)
//   Bank 2 : recall[279] ($0400-$085B), VicRuntime ($2000), ovl.start ($4000),
//            ovl.town ($6000), MAP_BASE ($A000-$AEFF) + VicAuxData ($AF00-$BF98)
//   Bank 3 : ovl.death ($2000), ovl.gen ($4000), ovl.help ($6000), VicHuffData ($A000)
//   Bank 4 : ovl.ui ($2000), ovl.items ($4000), ovl.spell ($6000), MONSTER.CAT ($A000)
//   Bank 5 : ovl.modal ($2000), ovl.chest ($4000), ITEM.CAT ($A000)
//   Bank 6 : TITLE ($0400), LICENSE ($0800), SOURCE-OFFER ($0A00),
//            ovl.storage ($2000), legalui ($4000), ovl.home+ovl.title ($6000),
//            MONSTER.EXT ($B000)

#import "memory.s"
#import "hal/layout.s"

.const P3_STACK_BUF        = $0100 // 128 B lower stack SEI staging ($0100-$017F)
.const P3_BLIT_L           = $0100 // 20 B left glyph (0..127)
.const P3_BLIT_R           = $0114 // 20 B right glyph (0..127)
.const P3_BLIT_DLO         = $0128 // 20 B bitmap dst lo
.const P3_BLIT_DHI         = $013c // 20 B bitmap dst hi
.const P3_BLIT_INV         = $0150 // 20 B inverse mask ($00/$f0/$0f/$ff)
.const P3_FIXED_B_BASE     = $0293 // 129 B Block B before $0314 KERNAL vectors
.const P3_FIXED_B_LIMIT    = $0314
.const P3_FIXED_BASE       = $0334 // 154 B Block A before $03CE creature scratch
.const P3_FIXED_LIMIT      = $03ce
.const p3_src_bank         = $03f6 // Fixed internal RAM scratch after VIC_CAT_EXT_RECORD_BASE
.const p3_dst_bank         = $03f7
.const p3_cp_cnt           = $03f8
.const p3_tmp              = $03f9
.const p3_arg0             = $03fa
.const p3_arg1             = $03fb
.const p3_arg2             = $03fc
.const p3_arg3             = $03fd
.const P3_BOOT_DEV_HANDOFF = $03fe
.const P3_BANK_REG         = $9806
.const VIC_BANK_TITLE_P3   = 20    // P3DCR BLK5 slot id for TitleOverlay ($B000-$BEFF)

.assert "P3 scratch fits between VIC_CAT_EXT_RECORD_BASE and boot handoff", (VIC_CAT_EXT_RECORD_BASE + 8 <= $03f6) && ($03fe <= P3_BOOT_DEV_HANDOFF), true

// Backing-bank coordinates for fixed assets/data
.const P3_BANK_ASSETS       = 1
.const P3_BANK_MAP_RECALL   = 2
.const P3_BANK_HUFF         = 3
.const P3_BANK_MONCAT       = 4
.const P3_BANK_ITEMCAT      = 5
.const P3_BANK_LEGAL        = 6

.const P3_TITLE_HI          = $04   // Bank 6 $0400-$07FF
.const P3_LICENSE_HI        = $08   // Bank 6 $0800-$09FF
.const P3_SRCOFFER_HI       = $0a   // Bank 6 $0A00-$0CFF
.const P3_RECALL_BASE       = $0400 // Bank 2 $0400-$085B

// ============================================================
// Fixed Internal RAM Stubs (unpacked by loader_p3.s into internal RAM):
//   P3FixedA ($0334-$03CD, 154 B cap): byte r/w, stack-low reader, 128 B/chunk fast copy
//   P3FixedB ($0293-$0313, 129 B cap): 14-18 cyc bank switch, span 4x8 blitter, fast map read
//   Buffer   ($0100-$017F, 128 B SEI): P3_STACK_BUF / P3_BLIT_* lower-stack staging
// ============================================================
.segment P3FixedA

p3_nmi_rti:
    rti                             // 1 B: unbanked NMI handler ($0318/$0319)

// Read 1 byte at (zp_vol_0/1) in bank A -> returns byte in A with Bank 0 active.
// Preserves: X, zp_vol_0/1. Clobbers: Y, flags.
p3_read_byte:
    jsr p3_set_bank_a               // Leaves Y = 0
    lda (zp_vol_0),y
    pha
    lda #0
    jsr p3_set_bank_a
    pla
    rts

// Write X to (zp_vol_0/1) in bank A -> returns with Bank 0 active.
// Preserves: X, zp_vol_0/1. Clobbers: A, Y, flags.
p3_write_byte:
    jsr p3_set_bank_a               // Leaves Y = 0
    txa
    sta (zp_vol_0),y
    lda #0
    jmp p3_set_bank_a

// Read X bytes (1..128) from bank A (zp_vol_0/1) -> P3_STACK_BUF[0..X-1], restoring Bank 0.
// Must run under SEI. Preserves: X, zp_vol_0/1. Clobbers: A, Y, p3_tmp.
p3_read_n_to_stack:
    jsr p3_set_bank_a               // Leaves Y = 0
    stx p3_tmp
!prns_lp:
    lda (zp_vol_0),y
    sta P3_STACK_BUF,y
    iny
    cpy p3_tmp
    bne !prns_lp-
    lda #0
    jmp p3_set_bank_a

// Copy A pages (>0, 256 B each) from (p3_src_bank, X:00) -> (p3_dst_bank, Y:00).
// 128 B unrolled self-modifying chunks via $0100-$017F; restores Bank 0 ONCE on exit. Clobbers: A, Y.
p3_copy_pages_fast:
    sta p3_cp_cnt
    stx !pcpf_lda0+ + 2
    stx !pcpf_lda1+ + 2
    sty !pcpf_sta0+ + 2
    sty !pcpf_sta1+ + 2
    lda #0
!pcpf_pg:
    sta !pcpf_lda0+ + 1
    sta !pcpf_sta0+ + 1
    ora #$40
    sta !pcpf_lda1+ + 1
    sta !pcpf_sta1+ + 1
    lda p3_src_bank
    jsr p3_set_bank_a
    ldy #63
!pcpf_rd:
!pcpf_lda0:
    lda $ff00,y
    sta P3_STACK_BUF,y
!pcpf_lda1:
    lda $ff40,y
    sta P3_STACK_BUF + 64,y
    dey
    bpl !pcpf_rd-
    lda p3_dst_bank
    jsr p3_set_bank_a
    ldy #63
!pcpf_wr:
    lda P3_STACK_BUF,y
!pcpf_sta0:
    sta $ff00,y
    lda P3_STACK_BUF + 64,y
!pcpf_sta1:
    sta $ff40,y
    dey
    bpl !pcpf_wr-
    clc
    lda !pcpf_lda0- + 1
    adc #$80
    bne !pcpf_pg-
    inc !pcpf_lda0- + 2
    inc !pcpf_lda1- + 2
    inc !pcpf_sta0- + 2
    inc !pcpf_sta1- + 2
    dec p3_cp_cnt
    bne !pcpf_pg-
    lda #0
    jmp p3_set_bank_a
p3_fixed_stub_end_virt:
.assert "P3 fixed stub fits $0334-$03CD", p3_fixed_stub_end_virt <= P3_FIXED_LIMIT, true

.segment P3FixedB

// Input: A = target bank (0..7). Preserves: A, X, C, V. Sets Y = 0.
// Waits >= 14 cycles after STA $9806 (18 cyc via jsr p3_settle_17) for hardware settle.
p3_set_bank_a:
    sta P3_BANK_REG
    ldy #0
p3_settle_17:
    nop
    nop
    nop
    rts

// Call (X=lo, Y=hi) in bank A (must run under SEI).
// On callee entry: p3_arg0..3 hold args, Y = 0. Preserves X, Y, C from callee; N/Z from A.
p3_call_bank_a:
    stx !pcb_jsr+ + 1
    sty !pcb_jsr+ + 2
    sta P3_BANK_REG
    jsr p3_settle_17
!pcb_jsr:
    jsr $0000
    pha
    lda #0
    sta P3_BANK_REG
    jsr p3_settle_17
    pla
    rts

// Blit (A + 1) staged 4x8 glyph pairs (0..19) via native unrolled Bank-1 blitter.
// Must run under SEI. Tables P3_BLIT_L/R/DLO/DHI/INV in $0100-$0163 hold 0..A. Restores Bank 0 ONCE.
// Clobbers: A, X, Y, zp_vol_2..9, p3_arg0..1.
p3_blit_span_direct:
    sta p3_arg0
    lda #P3_BANK_ASSETS
    sta P3_BANK_REG
    jsr p3_settle_17
    jsr p3_b1_blit_span
    lda #0
    jmp p3_set_bank_a

// Fast direct Bank-2 (MAP_BASE / AuxData) read at (zp_ptr0),y -> A.
// Preserves: X, Y, C, V, D, I, zp_vol_0/1. Sets N/Z from read byte.
p3_fast_map_rd_p0:
    php
    sei
    lda #P3_BANK_MAP_RECALL
    sta P3_BANK_REG
    jsr p3_settle_17
    lda (zp_ptr0),y
    sta p3_tmp
    lda #0
    sta P3_BANK_REG
    jsr p3_settle_17
    plp
    lda p3_tmp
    rts

// Fast direct Bank-2 (MAP_BASE / AuxData) write A -> (zp_ptr0),y.
// Preserves: A, X, Y, C, V, D, I, N, Z.
p3_fast_map_wr_p0:
    php
    sei
    pha
    lda #P3_BANK_MAP_RECALL
    sta P3_BANK_REG
    jsr p3_settle_17
    pla
    sta (zp_ptr0),y
    pha
    lda #0
    sta P3_BANK_REG
    jsr p3_settle_17
    pla
    plp
    rts

p3_fixed_b_end_virt:
.assert "P3 fixed block B fits $0293-$0313", p3_fixed_b_end_virt <= P3_FIXED_B_LIMIT, true

// ============================================================
// Bank 1 Native Unrolled 4x8 Font Span Blitter ($A000-$A7FF)
// ============================================================
.segment P3Bank1Code

.assert "zp_vol_2..9 are 8 contiguous bytes", zp_vol_9 - zp_vol_2, 7

p3_b1_last_dhi: .byte 0

// Blits (p3_arg0 + 1) staged pairs from Bank 1 fonts -> internal $1100-$1FFF.
// Must run under SEI with Bank 1 active. Clobbers: A, X, Y, zp_vol_2..9, p3_arg0..1.
p3_b1_blit_span:
!pb1_pair:
    ldx p3_arg0
    ldy P3_BLIT_R,x
    lda P3_BLIT_INV,x
    bne !pb1_inv+
    lda P3_BLIT_L,x
    tax
    .for (var k = 0; k < 8; k++) {
        lda VIC_FONT_LEFT_BASE + k * $80,x
        ora VIC_FONT_RIGHT_BASE + k * $80,y
        sta zp_vol_2 + k
    }
    jmp !pb1_store+
!pb1_inv:
    sta p3_arg1
    lda P3_BLIT_L,x
    tax
    .for (var k = 0; k < 8; k++) {
        lda VIC_FONT_LEFT_BASE + k * $80,x
        ora VIC_FONT_RIGHT_BASE + k * $80,y
        eor p3_arg1
        sta zp_vol_2 + k
    }
!pb1_store:
    ldx p3_arg0
    lda P3_BLIT_DHI,x
    cmp p3_b1_last_dhi
    beq !pb1_dhi_ok+
    sta p3_b1_last_dhi
    sta !pb1_s0+ + 2
    sta !pb1_s1+ + 2
    sta !pb1_s2+ + 2
    sta !pb1_s3+ + 2
    sta !pb1_s4+ + 2
    sta !pb1_s5+ + 2
    sta !pb1_s6+ + 2
    sta !pb1_s7+ + 2
!pb1_dhi_ok:
    lda P3_BLIT_DLO,x
    tax
    lda zp_vol_2
!pb1_s0: sta $1100,x
    lda zp_vol_3
!pb1_s1: sta $1101,x
    lda zp_vol_4
!pb1_s2: sta $1102,x
    lda zp_vol_5
!pb1_s3: sta $1103,x
    lda zp_vol_6
!pb1_s4: sta $1104,x
    lda zp_vol_7
!pb1_s5: sta $1105,x
    lda zp_vol_8
!pb1_s6: sta $1106,x
    lda zp_vol_9
!pb1_s7: sta $1107,x
    dec p3_arg0
    bmi !pb1_done+
    jmp !pb1_pair-
!pb1_done:
    rts

p3_bank1_end:
.assert "P3Bank1Code fits $A000-$A7FF", p3_bank1_end <= VIC_FONT_LEFT_BASE, true

// ============================================================
// VicLowTramp ($09C0-$0FBF) — Resident Bank 0 Swap & Access Layer
// ============================================================
.segment VicLowTramp

vic_blk3_bank:         .byte VIC_BANK_BLK3_MAIN
vic_blk5_cfg:          .byte 0
vic_blk5_bank:         .byte VIC_BANK_RUNTIME
vic_is_pal:            .byte 0
vic_save_backend:      .byte 1    // 1 = IEC / SD2IEC (default on Penultimate+3dcr)
vic_flash_ready:       .byte 0    // 0 = no UltiMem Flash
p3_boot_dev:           .byte 8
vic_save_a:            .byte 0
vic_save_x:            .byte 0
vic_save_y:            .byte 0
vic_save_p:            .byte 0
vic_aux_tmp:           .byte 0
vic_blit_inv_mask:     .byte 0
vic_blk3_target_bank:  .byte 0
vic_aux_op:            .byte 0
p3_cp_src_hi:          .byte 0
p3_cp_dst_hi:          .byte 0
p3_blk3_target_bank:   .byte 0
p3_blk3_dirty:         .byte 0    // Max $6000+ pages of VicBlk3Main backed up in Bank 1
p3_blk5_target:        .byte 0
p3_rt_dirty_lo:        .byte 0    // Max $A000+ pages of VicRuntime dirtied
p3_rt_dirty_hi:        .byte 0    // Non-zero when $B000-$BEFF dirtied by OVL_TITLE

.label vic_nmi_rti = p3_nmi_rti

// Copy A pages (256 B each) between (p3_src_bank, p3_cp_src_hi) and (p3_dst_bank, p3_cp_dst_hi).
// Must run under SEI. Clobbers: A, X, Y. Preserves: ZP.
p3_copy_pages:
    tax
    beq !pcp_done+
    ldx p3_cp_src_hi
    ldy p3_cp_dst_hi
    jsr p3_copy_pages_fast
    jmp hal_sound_update
!pcp_done:
    rts

// BLK5 Slot Tables mapped by bank_id - 5 (indices 0..17):
//   0: VicRuntime (5)   -> Bank 2 $2000   1..2: start/town (6..7) -> Bank 2 $40/$60
//   3..5: death/gen/help (8..10) -> Bank 3 $20/$40/$60
//   6..8: ui/items/spell (11..13) -> Bank 4 $20/$40/$60
//   9..10: modal/chest (14..15) -> Bank 5 $20/$40; 11: home (16) -> Bank 6 $60
//   12: storage (17) -> Bank 6 $20       14: legalui (19) -> Bank 6 $40
//   15: title (20) -> Bank 6 $70         17: MONSTER.CAT (22) -> Bank 4 $A0 (R/O)
p3_blk5_bk:
    .byte 2, 2, 2, 3, 3, 3, 4, 4, 4, 5, 5, 6, 6, 0, 6, 6, 0, 4
p3_blk5_hi:
    .byte $20, $40, $60, $20, $40, $60, $20, $40, $60, $20, $40, $60, $20, 0, $40, $70, 0, $a0
p3_blk5_pages:
    .byte >(((vic_runtime_end    - $a000) + 255) & $ff00)   // 0: 5 VicRuntime
    .byte >(((ovl_start_end      - $a000) + 255) & $ff00)   // 1: 6 STARTUP
    .byte >(((ovl_town_end       - $a000) + 255) & $ff00)   // 2: 7 TOWN
    .byte >(((ovl_death_end      - $a000) + 255) & $ff00)   // 3: 8 DEATH
    .byte >(((ovl_gen_end        - $a000) + 255) & $ff00)   // 4: 9 GEN
    .byte >(((ovl_help_end       - $a000) + 255) & $ff00)   // 5: 10 HELP
    .byte >(((ovl_ui_end         - $a000) + 255) & $ff00)   // 6: 11 UI
    .byte >(((ovl_items_end      - $a000) + 255) & $ff00)   // 7: 12 ITEMS
    .byte >(((ovl_spell_end      - $a000) + 255) & $ff00)   // 8: 13 SPELL
    .byte >(((ovl_modal_misc_end - $a000) + 255) & $ff00)   // 9: 14 MODAL_MISC
    .byte >(((ovl_chest_end      - $a000) + 255) & $ff00)   // 10: 15 CHEST
    .byte >(((ovl_home_end       - $a000) + 255) & $ff00)   // 11: 16 HOME
    .byte >(((ovl_storage_end    - $a000) + 255) & $ff00)   // 12: 17 STORAGE
    .byte 0                                                 // 13: 18 (BLK3)
    .byte >(((legal_code_end     - $a000) + 255) & $ff00)   // 14: 19 LEGALUI
    .byte >(((ovl_title_end      - $b000) + 255) & $ff00)   // 15: 20 TITLE ($B000+)
    .byte 0                                                 // 16: 21
    .byte >(((catalog_bank_end   - $a000) + 255) & $ff00)   // 17: 22 MONSTER.CAT (R/O)
p3_rt_hi_pages:
    .byte >(((vic_runtime_end    - $b000) + 255) & $ff00)

// Swap Bank 0 $A000-$BFFF to BLK5 slot A (5..17, 19, 20, 22). Fast no-op if active.
// p3_blk5_swap_nosave skips saving outgoing top-level overlays (6..17, 19, 20, 22) unless nested.
// Must run under SEI. Clobbers: A, X, Y.
p3_blk5_swap_nosave:
    cmp vic_blk5_bank
    bne !psb5_ns_chk+
    rts
!psb5_ns_chk:
    sta p3_blk5_target
    lda vic_blk5_bank
    cmp #VIC_BANK_RUNTIME
    beq !psb5_save_out+
    lda vic_caller_ovl_restore
    bne !psb5_save_out+
    beq !psb5_load+

p3_blk5_swap_to_bank:
    cmp vic_blk5_bank
    bne !psb5_go+
    rts
!psb5_go:
    sta p3_blk5_target
!psb5_save_out:
    // Save outgoing writable slot (skip MONSTER.CAT bank 22, unmapped 0,
    // or idle VicRuntime when VicBlk3Monster is not active on stack)
    lda vic_blk5_bank
    cmp #VIC_BANK_CATALOG
    beq !psb5_load+
    cmp #VIC_BANK_RUNTIME
    bcc !psb5_load+
    bne !psb5_do_save+
    lda vic_blk3_bank
    cmp #VIC_BANK_BLK3_MAIN
    beq !psb5_load+
    lda vic_blk5_bank
!psb5_do_save:
    ldy #>BANKED_DATA_BASE
    cmp #VIC_BANK_TITLE_P3
    bne !psb5_src_ok+
    ldy #$b0
!psb5_src_ok:
    sty p3_cp_src_hi
    sec
    sbc #VIC_BANK_RUNTIME
    tax
    lda p3_blk5_bk,x
    beq !psb5_load+
    sta p3_dst_bank
    lda #0
    sta p3_src_bank
    lda p3_blk5_hi,x
    sta p3_cp_dst_hi
    lda p3_blk5_pages,x
    jsr p3_copy_pages
!psb5_load:
    lda p3_blk5_target
    sta vic_blk5_bank
    cmp #VIC_BANK_RUNTIME
    bne !psb5_not_rt+
    // Dirty-page restore of VicRuntime from Bank 2 ($2000/$3000) -> Bank 0 ($A000/$B000)
    lda #2
    sta p3_src_bank
    lda #0
    sta p3_dst_bank
    lda p3_rt_dirty_hi
    beq !psb5_rt_lo+
    lda p3_rt_dirty_lo
    bne !psb5_rt_full+
    lda #$30
    sta p3_cp_src_hi
    lda #$b0
    sta p3_cp_dst_hi
    lda #0
    sta p3_rt_dirty_hi
    lda p3_rt_hi_pages
    jmp p3_copy_pages
!psb5_rt_full:
    lda p3_blk5_pages
    bne !psb5_rt_copy_lo+
!psb5_rt_lo:
    lda p3_rt_dirty_lo
    beq !psb5_rt_done+
!psb5_rt_copy_lo:
    ldx #$20
    stx p3_cp_src_hi
    ldx #>BANKED_DATA_BASE
    stx p3_cp_dst_hi
    ldx #0
    stx p3_rt_dirty_lo
    stx p3_rt_dirty_hi
    jmp p3_copy_pages
!psb5_rt_done:
    rts
!psb5_not_rt:
    cmp #VIC_BANK_TITLE_P3
    bne !psb5_ovl_lo+
    lda #1
    sta p3_rt_dirty_hi
    ldx #VIC_BANK_TITLE_P3 - VIC_BANK_RUNTIME
    lda #$b0
    bne !psb5_load_cp+
!psb5_ovl_lo:
    sec
    sbc #VIC_BANK_RUNTIME
    tax
    lda p3_blk5_pages,x
    ldy p3_blk5_target
    cpy #VIC_BANK_LEGAL_EXT
    bne !psb5_dirty_n+
    lda #16                         // LegalOverlay writes $AE00-$AFFF workspace
!psb5_dirty_n:
    cmp p3_rt_dirty_lo
    bcc !psb5_dirty_ok+
    sta p3_rt_dirty_lo
!psb5_dirty_ok:
    lda #>BANKED_DATA_BASE
!psb5_load_cp:
    sta p3_cp_dst_hi
    lda p3_blk5_bk,x
    sta p3_src_bank
    lda #0
    sta p3_dst_bank
    lda p3_blk5_hi,x
    sta p3_cp_src_hi
    lda p3_blk5_pages,x
    jmp p3_copy_pages

// Compatible BLK5 restore (Y = saved bank, X = cfg ignored). Preserves A.
vic_restore_blk5_xy:
    cpy vic_blk5_bank
    bne !vrb_swap+
    rts
!vrb_swap:
    pha
    tya
    jsr p3_blk5_swap_to_bank
    pla
    rts

// Direct 4x8 font pair blitter into internal VIC-I bitmap ($1100-$1FFF).
vic_blit_pair_from_font:
    php
    sei
    lda zp_vol_2
    sta P3_BLIT_L
    lda zp_vol_4
    sta P3_BLIT_R
    lda zp_vol_6
    sta P3_BLIT_DLO
    lda zp_vol_7
    sta P3_BLIT_DHI
    lda vic_blit_inv_mask
    sta P3_BLIT_INV
    lda #0
    jsr p3_blit_span_direct
    plp
    rts

// ============================================================
// Banked Map/Aux/Huff/Runtime Byte Readers & Writers
// Preserves: X, Y, C, V, zp_vol_0/1 (+ caller I bit). Sets N/Z from A on reads.
// ============================================================
vic_save_byte_read_ptr0:
    pha
    lda zp_ptr0_hi
    cmp #>BANKED_DATA_BASE
    pla
    bcc !vsbr_local+
    jmp mmu_safe_map_read_ptr0
!vsbr_local:
    lda (zp_ptr0),y
    rts

vic_save_byte_write_ptr0:
    pha
    lda zp_ptr0_hi
    cmp #>BANKED_DATA_BASE
    pla
    bcc !vsbw_local+
    jmp mmu_safe_map_write_ptr0
!vsbw_local:
    sta (zp_ptr0),y
    rts

.label mmu_safe_aux_read_ptr0   = p3_fast_map_rd_p0
.label mmu_safe_map_read_ptr0   = p3_fast_map_rd_p0
.label mmu_safe_map_write_ptr0  = p3_fast_map_wr_p0
mmu_safe_huff_read_ptr0:
    php
    sei
    sta vic_aux_tmp
    txa
    pha
    lda #1                          // op 1: Bank 3 (Huff), read (zp_ptr0),y
    bne !p3m_enter+
mmu_safe_map_read_ptr1:
    php
    sei
    sta vic_aux_tmp
    txa
    pha
    lda #2                          // op 2: Bank 2 (Aux/Map), read (zp_ptr1),y
    bne !p3m_enter+
mmu_safe_huff_read_ptr1:
    php
    sei
    sta vic_aux_tmp
    txa
    pha
    lda #3                          // op 3: Bank 3 (Huff), read (zp_ptr1),y
    bne !p3m_enter+
mmu_safe_map_write_ptr1:
    php
    sei
    sta vic_aux_tmp
    txa
    pha
    lda #6                          // op 6: Bank 2 (Aux/Map), write (zp_ptr1),y
    bne !p3m_enter+
mmu_safe_runtime_read_ptr0:
    php
    sei
    sta vic_aux_tmp
    txa
    pha
    lda #8                          // op 8: Bank 2 ($2000 Runtime), read (zp_ptr0),y
!p3m_enter:
    sta vic_aux_op
    tya
    pha
    lda zp_vol_0
    pha
    lda zp_vol_1
    pha
    // Compute effective 16-bit target into zp_vol_0/1 using Y on stack
    ldx vic_aux_op
    cpx #8
    beq !p3m_rt+
    txa
    and #$02
    bne !p3m_ptr1+
    tya
    clc
    adc zp_ptr0
    sta zp_vol_0
    lda zp_ptr0_hi
    adc #0
    sta zp_vol_1
    jmp !p3m_addr_ok+
!p3m_ptr1:
    tya
    clc
    adc zp_ptr1
    sta zp_vol_0
    lda zp_ptr1_hi
    adc #0
    sta zp_vol_1
    jmp !p3m_addr_ok+
!p3m_rt:
    tya
    clc
    adc zp_ptr0
    sta zp_vol_0
    lda zp_ptr0_hi
    adc #0
    and #$1f
    ora #$20                        // Map $A000-$BFFF -> Bank 2 $2000-$3FFF
    sta zp_vol_1
!p3m_addr_ok:
    lda vic_aux_op
    and #$01
    clc
    adc #P3_BANK_MAP_RECALL         // Bank 2 for Aux/Map/RT, Bank 3 for Huff
    pha
    lda vic_aux_op
    and #$04
    bne !p3m_wr+
    pla
    jsr p3_read_byte
    sta vic_aux_tmp
    jmp !p3m_done+
!p3m_wr:
    pla
    ldx vic_aux_tmp
    jsr p3_write_byte
!p3m_done:
    pla
    sta zp_vol_1
    pla
    sta zp_vol_0
    pla
    tay
    pla
    tax
    lda vic_aux_op
    and #$04
    beq !p3m_ret_rd+
    lda vic_aux_tmp
    plp
    rts
!p3m_ret_rd:
    plp
    lda vic_aux_tmp
    rts

// Inline absolute AuxData helpers (Bank 2 $AF00-$BFFF).
// Preserves: X, Y, C, V, zp_ptr0..2 (+ caller I). Sets N/Z from read byte.
vic_aux_read_x_inline:
    php
    sei
    stx vic_save_x
    ldx #0
    beq vic_aux_dispatch
vic_aux_read_y_inline:
    php
    sei
    stx vic_save_x
    ldx #1
    bne vic_aux_dispatch
vic_aux_write_x_inline:
    php
    sei
    stx vic_save_x
    ldx #2
    bne vic_aux_dispatch
vic_aux_write_y_inline:
    php
    sei
    stx vic_save_x
    ldx #3
vic_aux_dispatch:
    sta vic_aux_tmp
    stx vic_aux_op
    sty vic_save_y
    pla
    sta vic_save_p
    lda zp_vol_0
    pha
    lda zp_vol_1
    pha
    tsx
    lda $0103,x
    sta zp_vol_0
    lda $0104,x
    sta zp_vol_1
    clc
    lda zp_vol_0
    adc #2
    sta $0103,x
    lda zp_vol_1
    adc #0
    sta $0104,x
    ldy #1
    lda (zp_vol_0),y
    pha
    iny
    lda (zp_vol_0),y
    sta zp_vol_1
    pla
    sta zp_vol_0
    lda vic_aux_op
    lsr
    bcs !pva_use_y+
    lda vic_save_x
    bcc !pva_add+
!pva_use_y:
    lda vic_save_y
!pva_add:
    clc
    adc zp_vol_0
    sta zp_vol_0
    bcc !pva_go+
    inc zp_vol_1
!pva_go:
    lda vic_aux_op
    cmp #2
    bcs !pva_write+
    lda #P3_BANK_MAP_RECALL
    jsr p3_read_byte
    sta vic_aux_tmp
    php
    pla
    and #$82                        // Merge N/Z from read byte
    sta zp_vol_0
    lda vic_save_p
    and #$7d
    ora zp_vol_0
    sta vic_save_p
    jmp !pva_done+
!pva_write:
    lda #P3_BANK_MAP_RECALL
    ldx vic_aux_tmp
    jsr p3_write_byte
!pva_done:
    pla
    sta zp_vol_1
    pla
    sta zp_vol_0
    ldx vic_save_x
    ldy vic_save_y
    lda vic_save_p
    pha
    lda vic_aux_tmp
    plp
    rts

// ============================================================
// Row-Batched Map Copy/Store (C128-compatible contract, Bank 2 $0900-$0FFF engine)
// ============================================================
mmu_common_row_mask:       .byte 0
mmu_common_row_detect_new: .byte 0

// Copy A bytes (1..80) from Bank 2 map row (zp_ptr0) -> Bank 0 SCREEN_RAM ($0600). Preserves X.
mmu_common_copy_map_row:
    php
    sei
    sta p3_arg0
    txa
    pha
    ldx #<p3_b2_copy_map_row
    ldy #>p3_b2_copy_map_row
    lda #P3_BANK_MAP_RECALL
    jsr p3_call_bank_a
    ldy p3_arg0
    dey
!mcc_cp:
    lda P3_STACK_BUF,y
    sta SCREEN_RAM,y
    dey
    bpl !mcc_cp-
    pla
    tax
    plp
    rts

// Store A bytes (1..80) from Bank 0 SCREEN_RAM ($0600) -> Bank 2 map row (zp_ptr0). Preserves X.
mmu_common_store_map_row:
    php
    sei
    sta p3_arg0
    tay
    dey
    txa
    pha
!mcs_cp:
    lda SCREEN_RAM,y
    sta P3_STACK_BUF,y
    dey
    bpl !mcs_cp-
    ldx #<p3_b2_store_map_row
    ldy #>p3_b2_store_map_row
    lda #P3_BANK_MAP_RECALL
    jsr p3_call_bank_a
    pla
    tax
    plp
    rts

vic_low_tramp_end:
.assert "VicLowTramp fits $09C0-$0FBF", vic_low_tramp_end <= VIC_LOW_TRAMP_LIMIT, true

// ============================================================
// Resident Callers & Cold Aux Helpers
// ============================================================
.segment Default

// Native Bank-3 Huffman wrappers replacing core/6502/huffman.s decoder
huff_decode_string:
    php
    sei
    stx p3_arg0
    ldx #<p3_b3_huff_decode_id
    ldy #>p3_b3_huff_decode_id
    bne p3_huff_invoke

huff_decode_from_ptr:
    php
    sei
    .assert "hd_tree_right_ptr follows hd_tree_left_ptr", hd_tree_right_ptr, hd_tree_left_ptr + 2
    ldy #3
!hdfp_args:
    lda hd_tree_left_ptr,y
    sta p3_arg0,y
    dey
    bpl !hdfp_args-
    ldx #<p3_b3_huff_decode_ptr
    ldy #>p3_b3_huff_decode_ptr
p3_huff_invoke:
    lda #P3_BANK_HUFF
    jsr p3_call_bank_a              // Returns X = length, P3_STACK_BUF[0..X] NUL-terminated
!phi_cp:
    lda P3_STACK_BUF,x
    sta hd_decode_buf,x
    dex
    bpl !phi_cp-
    lda #<hd_decode_buf
    sta zp_ptr0
    lda #>hd_decode_buf
    sta zp_ptr0_hi
    plp
    rts

// ============================================================
// Bank 3 Native Huffman Decoder ($0400-$0FFF)
// Bank 3 VicHuffData ($A000-$BC1E) active. Touches only Bank 3, ZP, $0100-$03FF.
// ============================================================
.segment P3Bank3Code

p3_b3_cur_byte: .byte 0
p3_b3_bit_mask: .byte 0
p3_b3_node:     .byte 0

p3_b3_huff_decode_id:
    lda p3_arg0
    asl
    tax
    bcs !pb3_hi+
    lda huff_str_index,x
    clc
    adc #<huff_str_data
    sta zp_ptr0
    lda huff_str_index + 1,x
    adc #>huff_str_data
    sta zp_ptr0_hi
    jmp !pb3_corpus_tree+
!pb3_hi:
    lda huff_str_index + 256,x
    clc
    adc #<huff_str_data
    sta zp_ptr0
    lda huff_str_index + 257,x
    adc #>huff_str_data
    sta zp_ptr0_hi
!pb3_corpus_tree:
    lda #<huff_tree_left
    sta !pb3_left+ + 1
    lda #>huff_tree_left
    sta !pb3_left+ + 2
    lda #<huff_tree_right
    sta !pb3_right+ + 1
    lda #>huff_tree_right
    sta !pb3_right+ + 2
    jmp p3_b3_huff_core

p3_b3_huff_decode_ptr:
    lda p3_arg0
    sta !pb3_left+ + 1
    lda p3_arg1
    sta !pb3_left+ + 2
    lda p3_arg2
    sta !pb3_right+ + 1
    lda p3_arg3
    sta !pb3_right+ + 2

p3_b3_huff_core:
    lda #0
    sta p3_b3_bit_mask
    ldx #0
!pb3_decode_loop:
    ldy #0
!pb3_walk:
    dec p3_b3_bit_mask
    bpl !pb3_have_bit+
    sty p3_b3_node
    ldy #0
    lda (zp_ptr0),y
    sta p3_b3_cur_byte
    inc zp_ptr0
    bne !pb3_no_pg+
    inc zp_ptr0_hi
!pb3_no_pg:
    lda #7
    sta p3_b3_bit_mask
    ldy p3_b3_node
!pb3_have_bit:
    asl p3_b3_cur_byte
    bcs !pb3_go_right+
!pb3_left:
    lda huff_tree_left,y
    jmp !pb3_check_leaf+
!pb3_go_right:
!pb3_right:
    lda huff_tree_right,y
!pb3_check_leaf:
    bmi !pb3_leaf+
    tay
    jmp !pb3_walk-
!pb3_leaf:
    and #$7f
    beq !pb3_done+
    sta P3_STACK_BUF,x
    inx
    cpx #(PLATFORM_HD_DECODE_BUF_LIMIT - PLATFORM_HD_DECODE_BUF_BASE) - 1
    bcc !pb3_decode_loop-
!pb3_done:
    lda #0
    sta P3_STACK_BUF,x
    txa
    rts

p3_bank3_end:
.assert "P3Bank3Code fits $0400-$0FFF", p3_bank3_end <= $1000, true

.segment Default

// Call VicRuntime (BLK5 Bank 5) or BLK3 bank (3=Main, 4=Monster, 18=Aux) via inline .word target.
// Fast 0 ms path when target bank is already active in Bank 0.
vic_call_runtime:
    sta vic_save_a
    php
    sei
    lda #0                          // 0 = BLK5 VicRuntime
    beq vic_call_bank_common
vic_call_blk3_mon:
    sta vic_save_a
    php
    sei
    lda #VIC_BANK_BLK3_MON
    bne vic_call_bank_common
vic_call_blk3_aux:
    sta vic_save_a
    php
    sei
    lda #VIC_BANK_BLK3_AUX
    bne vic_call_bank_common
vic_call_blk3_main:
    sta vic_save_a
    php
    sei
    lda #VIC_BANK_BLK3_MAIN
vic_call_bank_common:
    sta vic_blk3_target_bank
    stx vic_save_x
    sty vic_save_y
    pla
    sta vic_save_p
    lda zp_vol_0
    pha
    lda zp_vol_1
    pha
    tsx
    lda $0103,x
    sta zp_vol_0
    lda $0104,x
    sta zp_vol_1
    clc
    lda zp_vol_0
    adc #2
    sta $0103,x
    lda zp_vol_1
    adc #0
    sta $0104,x
    ldy #1
    lda (zp_vol_0),y
    sta !vcb_jsr+ + 1
    iny
    lda (zp_vol_0),y
    sta !vcb_jsr+ + 2
    pla
    sta zp_vol_1
    pla
    sta zp_vol_0
    lda vic_save_p
    and #$04
    pha                             // saved caller I bit
    lda vic_blk3_target_bank
    bne !vcb_blk3+
    lda vic_blk5_bank
    pha
    lda #0                          // tag 0 = BLK5 VicRuntime
    pha
    lda #VIC_BANK_RUNTIME
    jsr p3_blk5_swap_to_bank
    jmp !vcb_go+
!vcb_blk3:
    lda vic_blk3_bank
    pha
    lda #1                          // tag 1 = BLK3
    pha
    lda vic_blk3_target_bank
    jsr p3_swap_blk3
!vcb_go:
    lda vic_save_p
    pha
    ldx vic_save_x
    ldy vic_save_y
    lda vic_save_a
    plp
!vcb_jsr:
    jsr $0000
    php
    sei
    sta vic_save_a
    stx vic_save_x
    sty vic_save_y
    pla
    and #$fb
    sta vic_save_p
    pla                             // tag: 0 = restore BLK5, 1 = restore BLK3
    beq !vcb_rest_blk5+
    pla
    jsr p3_swap_blk3
    jmp !vcb_done+
!vcb_rest_blk5:
    pla
    jsr p3_blk5_swap_to_bank
!vcb_done:
    pla                             // saved caller I bit
    ora vic_save_p
    pha
    ldx vic_save_x
    ldy vic_save_y
    lda vic_save_a
    plp
    rts

// BLK3 Slot Tables (Banks 3=Main, 4=Monster, 18=Aux) -> Bank 1 ($2000/$4000/$6000)
p3_blk3_index_of:
    cmp #VIC_BANK_BLK3_MAIN
    beq !pb3_0+
    cmp #VIC_BANK_BLK3_MON
    beq !pb3_1+
    lda #2
    rts
!pb3_1:
    lda #1
    rts
!pb3_0:
    lda #0
    rts

p3_blk3_slot_hi:
    .byte $20, $40, $60
p3_blk3_slot_pages:
    .byte >(((vic_blk3main_end - VIC_BLK3_BASE) + 255) & $ff00)
    .byte >(((vic_blk3mon_end  - VIC_BLK3_BASE) + 255) & $ff00)
    .byte >(((vic_blk3aux_end  - VIC_BLK3_BASE) + 255) & $ff00)

// Dirty-page BLK3 swap: only backs up/restores [0..p3_blk3_dirty) pages of VicBlk3Main.
// Must run under SEI. Preserves: nothing (clobbers A, X, Y).
p3_swap_blk3:
    cmp vic_blk3_bank
    bne !psb3_go+
    rts
!psb3_go:
    sta p3_blk3_target_bank
    cmp #VIC_BANK_BLK3_MAIN
    bne !psb3_other+
    sta vic_blk3_bank
    lda p3_blk3_dirty
    beq !psb3_done+
    ldx #P3_BANK_ASSETS
    stx p3_src_bank
    ldx #0
    stx p3_dst_bank
    stx p3_blk3_dirty
    ldx #$20
    stx p3_cp_src_hi
    ldx #>VIC_BLK3_BASE
    stx p3_cp_dst_hi
    jmp p3_copy_pages
!psb3_done:
    rts
!psb3_other:
    jsr p3_blk3_index_of
    tax
    lda p3_blk3_slot_pages,x
    cmp p3_blk3_dirty
    beq !psb3_load+
    bcc !psb3_load+
    // Save only newly overwritten delta [p3_blk3_dirty .. need) of VicBlk3Main -> Bank 1
    sec
    sbc p3_blk3_dirty
    pha
    lda #0
    sta p3_src_bank
    lda #P3_BANK_ASSETS
    sta p3_dst_bank
    clc
    lda #>VIC_BLK3_BASE
    adc p3_blk3_dirty
    sta p3_cp_src_hi
    clc
    lda #$20
    adc p3_blk3_dirty
    sta p3_cp_dst_hi
    pla
    jsr p3_copy_pages
    lda p3_blk3_target_bank
    jsr p3_blk3_index_of
    tax
    lda p3_blk3_slot_pages,x
    sta p3_blk3_dirty
!psb3_load:
    lda p3_blk3_target_bank
    sta vic_blk3_bank
    lda #P3_BANK_ASSETS
    sta p3_src_bank
    lda #0
    sta p3_dst_bank
    lda p3_blk3_slot_hi,x
    sta p3_cp_src_hi
    lda #>VIC_BLK3_BASE
    sta p3_cp_dst_hi
    lda p3_blk3_slot_pages,x
    jmp p3_copy_pages

// Keep VicLowTramp overlay bank table right before overlay_load in Default/VicLowTramp:

// ============================================================
// Overlay Map & Restore API
// ============================================================
current_overlay: .byte 0

vic_ovl_bank_table:
    .byte VIC_BANK_RUNTIME          //  0: OVL_NONE (5)
    .byte 6, 7, 8, 9, 10            //  1..5: STARTUP, TOWN, DEATH, GEN, HELP
    .byte 11, 12, 13, 14, 15        //  6..10: UI, ITEMS, SPELL, MODAL_MISC, CHEST
    .byte 16                        // 11: HOME ($A000-$AFFF in slot 16)
    .byte 17                        // 12: STORAGE (17)
    .byte VIC_BANK_TITLE_P3         // 13: TITLE ($B000-$BEFF in slot 20)

// Switch BLK5 to bank A (5..17, 19, 22). Preserves X, Y.
vic_ensure_and_map_sram_bank_nosave:
    php
    sei
    pha
    txa
    pha
    tya
    pha
    tsx
    lda $0103,x                     // target bank A
    jsr p3_blk5_swap_nosave
    jmp !veam_ret+

vic_ensure_and_map_sram_bank:
    php
    sei
    pha
    txa
    pha
    tya
    pha
    tsx
    lda $0103,x                     // target bank A
    jsr p3_blk5_swap_to_bank
!veam_ret:
    pla
    tay
    pla
    tax
    pla
    plp
    rts

overlay_load:
overlay_load_no_kernal:
overlay_load_disk:
    sta current_overlay
    tax
    lda vic_ovl_bank_table,x
    cmp vic_blk5_bank
    beq !ol_done+
    cpx #0
    bne !ol_save+
    jsr vic_ensure_and_map_sram_bank_nosave
    jmp !ol_done+
!ol_save:
    jsr vic_ensure_and_map_sram_bank
!ol_done:
    lda current_overlay
    clc
    rts

vic_kernal_enter:
    rts

vic_kernal_exit:
    sei
    rts

// Direct Bank-2 Recall Accessors ($0400-$085B in Bank 2)
// Preserves: X, ZP, caller I bit. Clobbers: A, Y.
hal_recall_read_byte_body:
hal_recall_read_byte:
    php
    sei
    txa
    pha
    lda recall_off_lo
    sta p3_arg0
    lda recall_off_hi
    sta p3_arg1
    ldx #<p3_b2_recall_read
    ldy #>p3_b2_recall_read
    lda #P3_BANK_MAP_RECALL
    jsr p3_call_bank_a
    sta p3_tmp
    pla
    tax
    plp
    lda p3_tmp
    rts

hal_recall_write_byte_body:
hal_recall_write_byte:
    php
    sei
    sta p3_arg2
    txa
    pha
    lda recall_off_lo
    sta p3_arg0
    lda recall_off_hi
    sta p3_arg1
    ldx #<p3_b2_recall_write
    ldy #>p3_b2_recall_write
    lda #P3_BANK_MAP_RECALL
    jsr p3_call_bank_a
    pla
    tax
    plp
    rts

recall_clear_all:
    php
    sei
    ldx #<p3_b2_recall_clear
    ldy #>p3_b2_recall_clear
    lda #P3_BANK_MAP_RECALL
    jsr p3_call_bank_a
    plp
    rts

hal_asset_load:
hal_asset_load_prg_header:
hal_asset_close_channel:
    clc
    rts

hal_asset_load_title:
    jsr vic_call_blk3_aux
    .word hal_asset_load_title_body
    rts

vic_legal_fill_page:
    jsr vic_call_blk3_aux
    .word vic_legal_fill_page_body
    rts

.segment VicBlk3Aux

// Load 1,024 B title art from Bank 6 $0400 -> Bank 2 $A000 (MAP_BASE).
hal_asset_load_title_body:
    php
    sei
    lda #P3_BANK_LEGAL
    sta p3_src_bank
    lda #P3_BANK_MAP_RECALL
    sta p3_dst_bank
    lda #P3_TITLE_HI
    sta p3_cp_src_hi
    lda #>MAP_BASE
    sta p3_cp_dst_hi
    lda #4
    jsr p3_copy_pages
    plp
    clc
    rts

// Copy 256 B legal text page (A = $B4..$B8 -> Bank 6 page A - $AC) -> legal_input_cache ($AF00).
// Runs in VicBlk3Aux while Bank 0 $A000-$BFFF still holds LegalOverlay.
// Clobbers: A, X, Y.
vic_legal_fill_page_body:
    sec
    sbc #$ac                        // $B4..$B8 -> $08..$0C (Bank 6 LICENSE/SOURCE-OFFER)
    php
    sei
    tax
    lda zp_vol_0
    pha
    lda zp_vol_1
    pha
    stx zp_vol_1
    ldy #0
    sty zp_vol_0
!vlfp_loop:
    tya
    pha
    lda #P3_BANK_LEGAL
    jsr p3_read_byte
    tax
    pla
    tay
    txa
    sta legal_input_cache,y
    inc zp_vol_0
    iny
    bne !vlfp_loop-
    pla
    sta zp_vol_1
    pla
    sta zp_vol_0
    plp
    rts

.segment VicRuntime
// Read VIEWPORT_W (24) tiles from Bank 2 MAP_BASE (zp_ptr0/1) -> VIC_BOUNCE_BUF_BASE + 0..23.
// Runs in Bank 0 under SEI. Preserves: zp_ptr0/1, zp_vol_0..3, caller C/V. Clobbers: A, Y.
.label vic_read_map_row = p3_read_map_row
p3_read_map_row:
    lda zp_vol_0
    pha
    lda zp_vol_1
    pha
    lda zp_ptr0
    sta zp_vol_0
    lda zp_ptr0_hi
    sta zp_vol_1
    lda #P3_BANK_MAP_RECALL
    ldx #hal_layout_viewport_w
    jsr p3_read_n_to_stack
    ldy #hal_layout_viewport_w - 1
!prm_cp:
    lda P3_STACK_BUF,y
    sta VIC_BOUNCE_BUF_BASE,y
    dey
    bpl !prm_cp-
    pla
    sta zp_vol_1
    pla
    sta zp_vol_0
    rts

.segment Default

// ============================================================
// Row-Batched Map Span Helpers (Bank 2 $0900-$0FFF engine)
// ============================================================
// Input: zp_ptr0 = Bank 2 map row, Y = first_col, A = last_col. Output: A = 0/1 (seen_new).
// Preserves: X, ZP. Clobbers: Y, flags.
mmu_safe_mark_visited_row_ptr0:
mmu_common_mark_visited_row_ptr0:
    php
    sei
    sta p3_arg0
    sty p3_arg3
    txa
    pha
    lda mmu_common_row_mask
    sta p3_arg1
    lda mmu_common_row_detect_new
    sta p3_arg2
    ldx #<p3_b2_mark_visited_row
    ldy #>p3_b2_mark_visited_row
    lda #P3_BANK_MAP_RECALL
    jsr p3_call_bank_a
    sta p3_tmp
    pla
    tax
    plp
    lda p3_tmp
    rts

// Input: zp_ptr0 = Bank 2 map row, Y = first_col, A = last_col. Uses mmu_common_row_mask.
// Preserves: X, ZP. Clobbers: A, Y, flags.
mmu_common_and_map_span:
    php
    sei
    sta p3_arg0
    sty p3_arg3
    txa
    pha
    lda mmu_common_row_mask
    sta p3_arg1
    ldx #<p3_b2_and_map_span
    ldy #>p3_b2_and_map_span
    lda #P3_BANK_MAP_RECALL
    jsr p3_call_bank_a
    pla
    tax
    plp
    rts

// ============================================================
// Bank 2 Native Recall & Row-Batched MAP_BASE Engine ($0900-$0FFF)
// Bank 2 recall[279] ($0400-$085B) & MAP_BASE ($A000-$AEFF) active.
// ============================================================
.segment P3Bank2Code

.assert "P3Bank2Code starts above recall[279]", $0900 >= P3_RECALL_BASE + 279 * 4, true

p3_b2_mark_visited_row:
    ldy p3_arg3
    lda p3_arg2
    bne !pb2_mvr_det+
!pb2_mvr_fast:
    lda (zp_ptr0),y
    ora p3_arg1
    sta (zp_ptr0),y
    cpy p3_arg0
    beq !pb2_mvr_ret0+
    iny
    bne !pb2_mvr_fast-
!pb2_mvr_ret0:
    lda #0
    rts
!pb2_mvr_det:
    ldx #0
!pb2_mvr_dl:
    lda (zp_ptr0),y
    sta p3_arg3
    and #$04                        // FLAG_VISITED
    bne !pb2_mvr_wr+
    ldx #1
!pb2_mvr_wr:
    lda p3_arg3
    ora p3_arg1
    sta (zp_ptr0),y
    cpy p3_arg0
    beq !pb2_mvr_retx+
    iny
    bne !pb2_mvr_dl-
!pb2_mvr_retx:
    txa
    rts

p3_b2_and_map_span:
    ldy p3_arg3
!pb2_ams_lp:
    lda (zp_ptr0),y
    and p3_arg1
    sta (zp_ptr0),y
    cpy p3_arg0
    beq !pb2_ams_done+
    iny
    bne !pb2_ams_lp-
!pb2_ams_done:
    rts

p3_b2_copy_map_row:
    ldy p3_arg0
    dey
!pb2_cmr_lp:
    lda (zp_ptr0),y
    sta P3_STACK_BUF,y
    dey
    bpl !pb2_cmr_lp-
    rts

p3_b2_store_map_row:
    ldy p3_arg0
    dey
!pb2_smr_lp:
    lda P3_STACK_BUF,y
    sta (zp_ptr0),y
    dey
    bpl !pb2_smr_lp-
    rts

p3_b2_recall_read:
    lda p3_arg0
    sta !pb2r_lda+ + 1
    lda p3_arg1
    clc
    adc #>P3_RECALL_BASE
    sta !pb2r_lda+ + 2
!pb2r_lda:
    lda P3_RECALL_BASE
    rts

p3_b2_recall_write:
    lda p3_arg0
    sta !pb2w_sta+ + 1
    lda p3_arg1
    clc
    adc #>P3_RECALL_BASE
    sta !pb2w_sta+ + 2
    lda p3_arg2
!pb2w_sta:
    sta P3_RECALL_BASE
    rts

p3_b2_recall_clear:
    lda #0
    tax
!pb2_rc_pg:
    sta P3_RECALL_BASE,x
    sta P3_RECALL_BASE + $100,x
    sta P3_RECALL_BASE + $200,x
    sta P3_RECALL_BASE + $300,x
    inx
    bne !pb2_rc_pg-
    ldx #$5b
!pb2_rc_tail:
    sta P3_RECALL_BASE + $400,x
    dex
    bpl !pb2_rc_tail-
    rts

p3_bank2_end:
.assert "P3Bank2Code fits $0900-$0FFF", p3_bank2_end <= $1000, true

.segment Default
