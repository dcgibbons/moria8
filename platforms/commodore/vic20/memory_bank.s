#importonce
// memory_bank.s — VIC-20 UltiMem BLK5 banking, RAM123 trampolines, Flash/SRAM copy,
// AuxData/HuffData/Recall/ItemCat readers, ZP save/restore, and in-SRAM overlay cache.

#import "memory.s"

// ============================================================
// VicLowTramp ($0B00-$0EFF) — Permanently Mapped Low RAM123
// ============================================================
.segment VicLowTramp

// Authoritative BLK3/BLK5 tracking & platform state (survives all bank switches)
vic_blk3_bank:         .byte VIC_BANK_BLK3_MAIN
vic_blk5_cfg:          .byte ULTIMEM_CFG2_SRAM
vic_blk5_bank:         .byte VIC_BANK_RUNTIME
vic_ovl_cached_lo:     .byte 0    // Bitmask for overlays 1..8 (Banks 6..13)
vic_ovl_cached_hi:     .byte 0    // Bitmask for overlays 9..13 + LEGALUI (Banks 14..19)
vic_is_pal:            .byte 0    // 0 = NTSC (6560), 1 = PAL (6561)
vic_save_backend:      .byte 0    // 0 = UltiMem Flash (default), 1 = IEC .d64 floppy
vic_flash_ready:       .byte 0    // 0 = unavailable/RO, 1 = AM29F040 ($01/$A4), 2 = S29GL064N ($01/$7E)
vic_save_a:            .byte 0
vic_save_x:            .byte 0
vic_save_y:            .byte 0
vic_save_p:            .byte 0
vic_aux_tmp:           .byte 0
vic_blit_inv_mask:     .byte 0
vic_blk3_target_bank:  .byte 0

// Switch BLK5 to Flash ROM bank A (preserves X, Y; must run under SEI or atomic; BANK_HI=0 from boot)
vic_set_flash_bank:
    sta vic_blk5_bank
    sta ULTIMEM_BLK5_BANK_LO
    lda #ULTIMEM_CFG2_ROM
    sta vic_blk5_cfg
    sta ULTIMEM_CFG2
    rts

// Switch BLK5 to R/W SRAM bank A (preserves X, Y; BANK_HI=0 from boot)
vic_set_sram_bank:
    sta vic_blk5_bank
    sta ULTIMEM_BLK5_BANK_LO
    lda #ULTIMEM_CFG2_SRAM
    sta vic_blk5_cfg
    sta ULTIMEM_CFG2
    rts

// Restore BLK5 to cfg=X, bank=Y (preserves A)
vic_restore_blk5_xy:
    stx vic_blk5_cfg
    stx ULTIMEM_CFG2
    sty vic_blk5_bank
    sty ULTIMEM_BLK5_BANK_LO
    rts

// Blit 8 scanlines directly from scanline-major Flash tables (zp_vol_2=left_ch, zp_vol_4=right_ch)
// into 8-byte aligned VIC-I bitmap cell dst (zp_vol_6/7, $1100-$1FFF).
// Switches BLK5 to Flash Bank 0 (font tables $A800/$AC00) and restores caller BLK5.
// Preserves: flags (runs under PHP/SEI). Clobbers: A, X, Y, zp_vol_2+1, zp_vol_4+1, zp_vol_6.
vic_blit_pair_from_font:
    php
    sei
    lda vic_blk5_cfg
    pha
    lda vic_blk5_bank
    pha
    lda #VIC_BANK_BOOT
    jsr vic_set_flash_bank
    ldx #0
!vbp_loop:
    ldy #0
    lda (zp_vol_2),y
    ora (zp_vol_4),y
    eor vic_blit_inv_mask
    sta (zp_vol_6,x)
    inc zp_vol_6
    ldy #$80
    lda (zp_vol_2),y
    ora (zp_vol_4),y
    eor vic_blit_inv_mask
    sta (zp_vol_6,x)
    inc zp_vol_6
    inc zp_vol_2 + 1
    inc zp_vol_4 + 1
    lda zp_vol_6
    and #$07
    bne !vbp_loop-
    pla
    tay
    pla
    tax
    jsr vic_restore_blk5_xy
    plp
    rts

vic_save_byte_read_ptr0:
    pha
    lda zp_ptr0_hi
    cmp #>BANKED_DATA_BASE
    pla
    bcs mmu_safe_map_read_ptr0
    lda (zp_ptr0),y
    rts

vic_save_byte_write_ptr0:
    pha
    lda zp_ptr0_hi
    cmp #>BANKED_DATA_BASE
    pla
    bcs mmu_safe_map_write_ptr0
    sta (zp_ptr0),y
    rts

// Banked Map/AuxData (Bank 20) and HuffData (Bank 21) indirect accessors.
// Preserves: X, Y, C, V (and A on writes); sets N/Z from returned A.
mmu_safe_aux_read_ptr0:
mmu_safe_map_read_ptr0:
    php
    sei
    sta vic_aux_tmp
    txa
    pha
    lda #0                          // op 0: Bank 20, read (zp_ptr0),y
    beq !vmg_enter+
mmu_safe_huff_read_ptr0:
    php
    sei
    sta vic_aux_tmp
    txa
    pha
    lda #1                          // op 1: Bank 21, read (zp_ptr0),y
    bne !vmg_enter+
mmu_safe_map_read_ptr1:
    php
    sei
    sta vic_aux_tmp
    txa
    pha
    lda #2                          // op 2: Bank 20, read (zp_ptr1),y
    bne !vmg_enter+
mmu_safe_huff_read_ptr1:
    php
    sei
    sta vic_aux_tmp
    txa
    pha
    lda #3                          // op 3: Bank 21, read (zp_ptr1),y
    bne !vmg_enter+
mmu_safe_map_write_ptr0:
    php
    sei
    sta vic_aux_tmp
    txa
    pha
    lda #4                          // op 4: Bank 20, write (zp_ptr0),y
    bne !vmg_enter+
mmu_safe_map_write_ptr1:
    php
    sei
    sta vic_aux_tmp
    txa
    pha
    lda #6                          // op 6: Bank 20, write (zp_ptr1),y
    bne !vmg_enter+
mmu_safe_runtime_read_ptr0:
    php
    sei
    sta vic_aux_tmp
    txa
    pha
    lda #8                          // op 8: Bank 5 (VicRuntime), read (zp_ptr0),y
!vmg_enter:
    tax                             // X = op (must precede TYA which clobbers A)
    stx vic_aux_op
    tya
    pha
    lda vic_blk5_cfg
    pha
    lda vic_blk5_bank
    pha
    txa
    and #$08
    beq !vmg_aux_huff+
    lda #VIC_BANK_RUNTIME
    bne !vmg_set_bank+
!vmg_aux_huff:
    txa
    and #$01
    ora #VIC_BANK_AUXDATA
!vmg_set_bank:
    jsr vic_set_sram_bank
    txa
    and #$04
    bne !vmg_write+
    txa
    and #$02
    bne !vmg_rd1+
    lda (zp_ptr0),y
    jmp !vmg_rd_store+
!vmg_rd1:
    lda (zp_ptr1),y
!vmg_rd_store:
    sta vic_aux_tmp
    jmp !vmg_done+
!vmg_write:
    lda vic_aux_tmp
    cpx #6
    bcs !vmg_wr1+
    sta (zp_ptr0),y
    jmp !vmg_done+
!vmg_wr1:
    sta (zp_ptr1),y
!vmg_done:
    pla
    tay
    pla
    tax
    jsr vic_restore_blk5_xy
    pla
    tay
    pla
    tax
    lda vic_aux_op
    and #$04
    beq !vmg_ret_rd+
    lda vic_aux_tmp
    plp
    rts
!vmg_ret_rd:
    plp
    lda vic_aux_tmp
    rts

// Inline absolute AuxData helpers (preserve X, Y, C, V, zp_ptr0, zp_ptr1, zp_ptr2)
vic_aux_op: .byte 0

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
    bcs !vad_use_y+
    clc
    lda zp_vol_0
    adc vic_save_x
    sta zp_vol_0
    bcc !vad_x_ok+
    inc zp_vol_1
!vad_x_ok:
    ldy #0
    beq !vad_bank+
!vad_use_y:
    ldy vic_save_y
!vad_bank:
    lda vic_blk5_cfg
    pha
    lda vic_blk5_bank
    pha
    lda #VIC_BANK_AUXDATA
    jsr vic_set_sram_bank
    lda vic_aux_op
    cmp #2
    bcs !vad_not_read+
    lda (zp_vol_0),y
    sta vic_aux_tmp
    php
    pla
    and #$82                    // Merge N/Z from read byte, preserve caller C/V/I
    sta zp_vol_0
    lda vic_save_p
    and #$7d
    ora zp_vol_0
    sta vic_save_p
    jmp !vad_restore+
!vad_not_read:
    lda vic_aux_tmp
    sta (zp_vol_0),y
!vad_restore:
    pla
    tay
    pla
    tax
    jsr vic_restore_blk5_xy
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

// Call VicRuntime (Bank 5 SRAM) routine given by inline .word target.
// Reentrant on 6502 stack; preserves A, X, Y, N/Z/C/V in and out + caller I flag.
vic_call_runtime:
    sta vic_save_a
    php
    sei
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
    sta !vcr_jsr+ + 1
    iny
    lda (zp_vol_0),y
    sta !vcr_jsr+ + 2
    pla
    sta zp_vol_1
    pla
    sta zp_vol_0
    lda vic_save_p
    and #$04
    pha                             // saved caller I bit
    lda vic_blk5_cfg
    pha
    lda vic_blk5_bank
    pha
    lda #VIC_BANK_RUNTIME
    jsr vic_set_sram_bank
    lda vic_save_p
    pha
    ldx vic_save_x
    ldy vic_save_y
    lda vic_save_a
    plp
!vcr_jsr:
    jsr $0000
    php
    sei
    sta vic_save_a
    stx vic_save_x
    sty vic_save_y
    pla
    and #$fb
    sta vic_save_p
    pla
    tay
    pla
    tax
    jsr vic_restore_blk5_xy
    pla                             // saved caller I bit
    ora vic_save_p
    pha
    ldx vic_save_x
    ldy vic_save_y
    lda vic_save_a
    plp
    rts

// Call BLK3 bank (Bank 4 = VicBlk3Monster, Bank 18 = VicBlk3Aux, Bank 3 = VicBlk3Main).
// Reentrant on 6502 stack; preserves A, X, Y, N/Z/C/V in and out + caller I flag.
vic_call_blk3_mon:
    sta vic_save_a
    php
    sei
    lda #VIC_BANK_BLK3_MON
    bne vic_call_blk3_common
vic_call_blk3_aux:
    sta vic_save_a
    php
    sei
    lda #VIC_BANK_BLK3_AUX
    bne vic_call_blk3_common
vic_call_blk3_main:
    sta vic_save_a
    php
    sei
    lda #VIC_BANK_BLK3_MAIN
vic_call_blk3_common:
    stx vic_save_x
    sty vic_save_y
    sta vic_blk3_target_bank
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
    sta !vcb3_jsr+ + 1
    iny
    lda (zp_vol_0),y
    sta !vcb3_jsr+ + 2
    pla
    sta zp_vol_1
    pla
    sta zp_vol_0
    lda vic_save_p
    and #$04
    pha                             // saved caller I bit
    lda vic_blk3_bank
    pha
    lda vic_blk3_target_bank
    sta vic_blk3_bank
    sta ULTIMEM_BLK3_BANK_LO
    lda vic_save_p
    pha
    ldx vic_save_x
    ldy vic_save_y
    lda vic_save_a
    plp
!vcb3_jsr:
    jsr $0000
    php
    sei
    sta vic_save_a
    stx vic_save_x
    sty vic_save_y
    pla
    and #$fb
    sta vic_save_p
    pla
    sta vic_blk3_bank
    sta ULTIMEM_BLK3_BANK_LO
    pla                             // saved caller I bit
    ora vic_save_p
    pha
    ldx vic_save_x
    ldy vic_save_y
    lda vic_save_a
    plp
    rts

// Read VIEWPORT_W (24) tiles from Bank 20 MAP_BASE (zp_ptr0/1) -> VIC_BOUNCE_BUF_BASE + 0..23.
// Preserves: X, ZP. Clobbers: A, Y.
vic_read_map_row:
    php
    sei
    stx vic_save_x
    lda vic_blk5_cfg
    pha
    lda vic_blk5_bank
    pha
    lda #VIC_BANK_AUXDATA
    jsr vic_set_sram_bank
    ldy #hal_layout_viewport_w - 1
!vrmr_lp:
    lda (zp_ptr0),y
    sta VIC_BOUNCE_BUF_BASE,y
    dey
    bpl !vrmr_lp-
    pla
    tay
    pla
    tax
    jsr vic_restore_blk5_xy
    ldx vic_save_x
    plp
    rts

// Unbanked NMI handler (RESTORE key safety while BLK5/KERNAL are banked)
vic_nmi_rti:
    rti

vic_low_tramp_end:
.assert "VicLowTramp fits $0B00-$0EFF", vic_low_tramp_end <= VIC_LOW_TRAMP_LIMIT, true

// ============================================================
// Resident Banking & Storage Helpers ($2400-$5FFF Default)
// ============================================================
.segment Default

// Copy 8 KB from Flash Bank A -> SRAM Bank A via VIC_BOUNCE_BUF_BASE ($0F00-$0FFF).
// Input: A = bank number (4..21). Clobbers: A, X, Y, zp_ptr0, zp_ptr1.
vic_copy_flash_to_sram_bank:
    sta !cfts_bank+ + 1
    php
    sei
    lda vic_blk5_cfg
    pha
    lda vic_blk5_bank
    pha
    lda #$00
    sta zp_ptr0
    sta zp_ptr1
    lda #>BANKED_DATA_BASE
    sta zp_ptr0_hi
    sta zp_ptr1_hi
!cfts_page:
!cfts_bank:
    lda #0
    jsr vic_set_flash_bank
    ldy #0
!cfts_rd:
    lda (zp_ptr0),y
    sta VIC_BOUNCE_BUF_BASE,y
    iny
    bne !cfts_rd-
    lda !cfts_bank- + 1
    jsr vic_set_sram_bank
!cfts_wr:
    lda VIC_BOUNCE_BUF_BASE,y
    sta (zp_ptr1),y
    iny
    bne !cfts_wr-
    inc zp_ptr0_hi
    inc zp_ptr1_hi
    lda zp_ptr0_hi
    cmp #>BANKED_DATA_END + 1
    bcc !cfts_page-
    pla
    tay
    pla
    tax
    jsr vic_restore_blk5_xy
    plp
    rts

// Resident Default wrappers for VicBlk3Aux Flash/SRAM/Recall primitives
vic_flash_probe_id:
    jsr vic_call_blk3_aux
    .word vic_flash_probe_id_body
    rts
hal_recall_read_byte:
    jsr vic_call_blk3_aux
    .word hal_recall_read_byte_body
    rts
hal_recall_write_byte:
    jsr vic_call_blk3_aux
    .word hal_recall_write_byte_body
    rts

// ============================================================
// UltiMem S29GL064N (8 MB) / AM29F040 (512 KB) Flash, SRAM & Recall Primitives (VicBlk3Aux Bank 18)
// Verified on xvic:
//   S29GL064N (8 MB):  JEDEC $01/$7E at $A000/$A002, unlock $AAAA/$A555 in Bank 0
//   AM29F040 (512 KB): JEDEC $01/$A4 at $A000/$A001, unlock $A555/$A2AA in Bank 0
//   DQ6 toggle polling with DQ5 guard until two consecutive reads match.
// ============================================================
.segment VicBlk3Aux

vic_flash_tmp:         .byte 0
vic_flash_cmd:         .byte 0
vic_fs_bank:           .byte 0
vic_fs_ptr_lo:         .byte 0
vic_fs_ptr_hi:         .byte 0

// Read 1 byte from Flash bank vic_fs_bank at (vic_fs_ptr_lo/hi) in BLK5.
// Output: A = byte (N/Z updated). Preserves: X, Y, C, V, ZP.
vic_read_flash_byte_ptr:
    php
    sei
    txa
    pha
    tya
    pha
    lda vic_blk5_cfg
    pha
    lda vic_blk5_bank
    pha
    lda vic_fs_bank
    jsr vic_set_flash_bank
    lda vic_fs_ptr_lo
    sta !vrfbp_lda+ + 1
    lda vic_fs_ptr_hi
    sta !vrfbp_lda+ + 2
!vrfbp_lda:
    lda $a000
    sta vic_flash_tmp
    pla
    tay
    pla
    tax
    jsr vic_restore_blk5_xy
    pla
    tay
    pla
    tax
    plp
    lda vic_flash_tmp
    rts

// Write 1 byte A to SRAM bank VIC_SRAM_SAVEBUF at (vic_fs_ptr_lo/hi) in BLK5.
// Preserves: A, X, Y, flags, ZP.
vic_write_savebuf_byte_ptr:
    sta vic_flash_tmp
    php
    sei
    txa
    pha
    tya
    pha
    lda vic_blk5_cfg
    pha
    lda vic_blk5_bank
    pha
    lda #VIC_SRAM_SAVEBUF
    jsr vic_set_sram_bank
    lda vic_fs_ptr_lo
    sta !vwsbp_sta+ + 1
    lda vic_fs_ptr_hi
    sta !vwsbp_sta+ + 2
    lda vic_flash_tmp
!vwsbp_sta:
    sta $a000
    pla
    tay
    pla
    tax
    jsr vic_restore_blk5_xy
    pla
    tay
    pla
    tax
    lda vic_flash_tmp
    plp
    rts

// Issue 2-cycle Flash unlock sequence in Bank 0.
// Uses $AAAA/$A555 when vic_flash_ready == 2 (S29GL064N), else $A555/$A2AA (AM29F040).
// Preserves: X, Y, vic_flash_tmp. Clobbers: A.
vic_flash_unlock:
    lda #VIC_BANK_BOOT
    jsr vic_set_flash_bank
    lda vic_flash_ready
    cmp #2
    beq !vfu_gl+
    lda #$aa
    sta $a555
    lda #$55
    sta $a2aa
    rts
!vfu_gl:
    lda #$aa
    sta $aaaa
    lda #$55
    sta $a555
    rts

// Issue 2-cycle Flash unlock + 3rd command byte in A in Bank 0.
// Preserves: X, Y, vic_flash_tmp. Clobbers: A, vic_flash_cmd.
vic_flash_unlock_cmd:
    sta vic_flash_cmd
    jsr vic_flash_unlock
    lda vic_flash_ready
    cmp #2
    beq !vfuc_gl+
    lda vic_flash_cmd
    sta $a555
    rts
!vfuc_gl:
    lda vic_flash_cmd
    sta $aaaa
    rts

// S29GL064N / AM29F040 DQ6 toggle polling with DQ5 exceeded-timing guard.
// Output: C=0 when complete, C=1 on timeout error (Flash reset to $F0 read mode).
vic_flash_wait_dq6:
!vfw_poll:
    lda $a000
    eor $a000
    and #$40                    // DQ6 still toggling?
    beq !vfw_ok+
    lda $a000
    and #$20                    // DQ5 exceeded timing limit?
    beq !vfw_poll-
    lda $a000                   // Re-check DQ6 once per datasheet
    eor $a000
    and #$40
    beq !vfw_ok+
    lda #$f0                    // Timeout/error: reset Flash to read mode
    sta $a000
    sec
    rts
!vfw_ok:
    clc
    rts

// Probe JEDEC manufacturer/device ID -> vic_flash_ready:
//   2 = S29GL064N ($01/$7E at $A000/$A002, C=0)
//   1 = AM29F040  ($01/$A4 at $A000/$A001, C=0)
//   0 = unsupported / read-only (C=1)
vic_flash_probe_id_body:
    php
    sei
    lda vic_blk5_cfg
    pha
    lda vic_blk5_bank
    pha
    // 1) Probe S29GL064N (8 MB retail UltiMem): $AAAA/$A555 unlock, Device ID1 at $A002
    lda #2
    sta vic_flash_ready
    lda #$90
    jsr vic_flash_unlock_cmd
    ldx $a000
    ldy $a002
    lda #$f0
    sta $a000
    cpx #$01
    bne !vfpi_try040+
    cpy #$7e
    beq !vfpi_done+
!vfpi_try040:
    // 2) Fallback probe AM29F040 (512 KB UltiMem): $A555/$A2AA unlock, ID at $A001
    lda #1
    sta vic_flash_ready
    lda #$90
    jsr vic_flash_unlock_cmd
    ldx $a000
    ldy $a001
    lda #$f0
    sta $a000
    cpx #$01
    bne !vfpi_no+
    cpy #$a4
    beq !vfpi_done+
!vfpi_no:
    lda #0
    sta vic_flash_ready
!vfpi_done:
    pla
    tay
    pla
    tax
    jsr vic_restore_blk5_xy
    plp
    lda vic_flash_ready
    bne !vfpi_c0+
    sec
    rts
!vfpi_c0:
    clc
    rts

// Erase 64 KB Flash sector starting at Bank A (24, 32, 40, 48, 56).
// Output: C=0 on success, C=1 on DQ5 timeout/error.
// Clobbers: A, X, Y.
vic_flash_erase_sector_body:
    sta !vfes_bank+ + 1
    php
    sei
    lda vic_blk5_cfg
    pha
    lda vic_blk5_bank
    pha
    lda #$80
    jsr vic_flash_unlock_cmd
    jsr vic_flash_unlock
!vfes_bank:
    lda #24
    jsr vic_set_flash_bank
    lda #$30
    sta $a000
    jsr vic_flash_wait_dq6
    lda #0
    rol                             // Preserve C=1 DQ5 failure across plp
    sta vic_flash_tmp
    lda #$f0
    sta $a000
    pla
    tay
    pla
    tax
    jsr vic_restore_blk5_xy
    plp
    lsr vic_flash_tmp
    rts

// Program 256 bytes from VIC_BOUNCE_BUF_BASE into Flash Bank A, page X ($A0..$BF).
// Output: C=0 on success, C=1 on DQ5 timeout/error.
// Clobbers: A, Y. Preserves: X.
vic_flash_prog_page_body:
    sta !vfpp_bank+ + 1
    stx !vfpp_dst+ + 2
    php
    sei
    lda vic_blk5_cfg
    pha
    lda vic_blk5_bank
    pha
    ldy #0
!vfpp_loop:
    lda VIC_BOUNCE_BUF_BASE,y
    cmp #$ff
    beq !vfpp_skip+
    sta vic_flash_tmp
    lda #$a0
    jsr vic_flash_unlock_cmd
!vfpp_bank:
    lda #24
    jsr vic_set_flash_bank
    lda vic_flash_tmp
!vfpp_dst:
    sta $a000,y
    jsr vic_flash_wait_dq6
    bcs !vfpp_fail+
!vfpp_skip:
    iny
    bne !vfpp_loop-
    lda !vfpp_bank- + 1
    jsr vic_set_flash_bank
    lda #$f0
    sta $a000
    lda !vfpp_dst- + 2
    sta !vfpp_vfy+ + 2
    ldy #0
!vfpp_vfy:
    lda $a000,y
    cmp VIC_BOUNCE_BUF_BASE,y
    bne !vfpp_fail+
    iny
    bne !vfpp_vfy-
    lda #0
    .byte $2c
!vfpp_fail:
    lda #1
    sta vic_flash_tmp
    pla
    tay
    pla
    tax
    jsr vic_restore_blk5_xy
    ldx !vfpp_dst- + 2
    plp
    lsr vic_flash_tmp
    rts

// Copy 256 bytes from SRAM Bank A page X ($A0..$BF) -> VIC_BOUNCE_BUF_BASE
// Preserves: X. Clobbers: A, Y.
vic_sram_read_page_body:
    stx !vsrp_src+ + 2
    php
    sei
    ldx vic_blk5_cfg
    stx vic_save_x
    ldx vic_blk5_bank
    stx vic_save_y
    jsr vic_set_sram_bank
    ldy #0
!vsrp_src:
    lda $a000,y
    sta VIC_BOUNCE_BUF_BASE,y
    iny
    bne !vsrp_src-
    ldx vic_save_x
    ldy vic_save_y
    jsr vic_restore_blk5_xy
    ldx !vsrp_src- + 2
    plp
    rts

// ============================================================
// Custom Recall Accessors (VIC_SRAM_RECALL Bank 24 at $A000-$A45B)
// ============================================================
hal_recall_read_byte_body:
    php
    sei
    txa
    pha
    lda vic_blk5_cfg
    pha
    lda vic_blk5_bank
    pha
    lda #VIC_SRAM_RECALL
    jsr vic_set_sram_bank
    lda recall_off_lo
    sta !hrr_op+ + 1
    lda recall_off_hi
    clc
    adc #>BANKED_DATA_BASE
    sta !hrr_op+ + 2
!hrr_op:
    lda $a000
    sta vic_aux_tmp
    pla
    tay
    pla
    tax
    jsr vic_restore_blk5_xy
    pla
    tax
    plp
    lda vic_aux_tmp
    rts

hal_recall_write_byte_body:
    sta vic_aux_tmp
    php
    sei
    txa
    pha
    lda vic_blk5_cfg
    pha
    lda vic_blk5_bank
    pha
    lda #VIC_SRAM_RECALL
    jsr vic_set_sram_bank
    lda recall_off_lo
    sta !hrw_op+ + 1
    lda recall_off_hi
    clc
    adc #>BANKED_DATA_BASE
    sta !hrw_op+ + 2
    lda vic_aux_tmp
!hrw_op:
    sta $a000
    pla
    tay
    pla
    tax
    jsr vic_restore_blk5_xy
    pla
    tax
    plp
    rts

// ============================================================
// ITEM.CAT Direct Flash Bank 23 Reader (VicBlk3Aux Bank 18; preserves X, ZP)
// Input: item_cat_off_lo/hi. Output: A = byte. Clobbers: A, Y.
// ============================================================
hal_item_cat_read_byte:
    php
    sei
    txa
    pha
    lda vic_blk5_cfg
    pha
    lda vic_blk5_bank
    pha
    lda #VIC_BANK_ITEM_CAT
    jsr vic_set_flash_bank
    lda item_cat_off_lo
    sta !hic_op+ + 1
    lda item_cat_off_hi
    clc
    adc #>BANKED_DATA_BASE
    sta !hic_op+ + 2
!hic_op:
    lda $a000
    sta vic_aux_tmp
    pla
    tay
    pla
    tax
    jsr vic_restore_blk5_xy
    pla
    tax
    plp
    lda vic_aux_tmp
    rts

.segment VicBlk3Main
recall_clear_all:
    php
    sei
    lda vic_blk5_cfg
    pha
    lda vic_blk5_bank
    pha
    lda #VIC_SRAM_RECALL
    jsr vic_set_sram_bank
    lda #0
    ldx #0
!rc_clr:
    sta $a000,x
    sta $a100,x
    sta $a200,x
    sta $a300,x
    inx
    bne !rc_clr-
    ldx #$5b
!rc_tail:
    sta $a400,x
    dex
    bpl !rc_tail-
    pla
    tay
    pla
    tax
    jsr vic_restore_blk5_xy
    plp
    rts

.segment Default

// ============================================================
// KERNAL Enter/Exit
// ============================================================
vic_kernal_enter:
    rts

vic_kernal_exit:
    sei
    rts

// ============================================================
// In-SRAM Overlay & Bank Switcher (Banks 4..19)
// ============================================================
current_overlay: .byte 0

// Switch BLK5 to SRAM bank A (4..19), lazy-copying from Flash on first use for 6..19.
// Input: A = target SRAM bank (4..19). Preserves: X, Y.
vic_ensure_and_map_sram_bank:
    stx vic_save_x
    sty vic_save_y
    pha
    cmp #VIC_BANK_OVERLAY_BASE
    bcc !veam_map+
    cmp #VIC_BANK_AUXDATA
    bcs !veam_map+
    // Check lazy-cache bitmask for banks 6..19 (index 0..13)
    sec
    sbc #VIC_BANK_OVERLAY_BASE
    cmp #8
    bcs !veam_hi+
    tax
    lda vic_ovl_bit_table,x
    and vic_ovl_cached_lo
    bne !veam_map+
    lda vic_ovl_bit_table,x
    ora vic_ovl_cached_lo
    sta vic_ovl_cached_lo
    jmp !veam_copy+
!veam_hi:
    sec
    sbc #8
    tax
    lda vic_ovl_bit_table,x
    and vic_ovl_cached_hi
    bne !veam_map+
    lda vic_ovl_bit_table,x
    ora vic_ovl_cached_hi
    sta vic_ovl_cached_hi
!veam_copy:
    pla
    pha
    // Save zp_ptr0/zp_ptr1 around vic_copy_flash_to_sram_bank
    tay
    lda zp_ptr0
    pha
    lda zp_ptr0_hi
    pha
    lda zp_ptr1
    pha
    lda zp_ptr1_hi
    pha
    tya
    jsr vic_copy_flash_to_sram_bank
    pla
    sta zp_ptr1_hi
    pla
    sta zp_ptr1
    pla
    sta zp_ptr0_hi
    pla
    sta zp_ptr0
!veam_map:
    pla
    php
    sei
    jsr vic_set_sram_bank
    plp
    ldx vic_save_x
    ldy vic_save_y
    rts

vic_ovl_bit_table:
    .byte $01, $02, $04, $08, $10, $20, $40, $80

vic_ovl_bank_table:
    .byte VIC_BANK_RUNTIME          //  0: OVL_NONE (Bank 5)
    .byte 6, 7, 8, 9, 10            //  1..5: STARTUP, TOWN, DEATH, DUNGEON_GEN, HELP
    .byte 11, 12, 13, 14, 15        //  6..10: UI, ITEMS, SPELL, MODAL_MISC, CHEST
    .byte 16                        // 11: HOME ($A000-$AFFF in Bank 16)
    .byte 17                        // 12: STORAGE (Bank 17)
    .byte 16                        // 13: TITLE ($B000-$BFFF in Bank 16)

// overlay_load / overlay_load_no_kernal
// Input: A = OVL_* (0 = OVL_NONE -> VicRuntime Bank 5; 1..13 -> Bank 6..17).
// Output: C = 0 (always succeeds from Flash/SRAM). Clobbers: A, X, Y.
overlay_load:
overlay_load_no_kernal:
overlay_load_disk:
    sta current_overlay
    tax
    lda vic_ovl_bank_table,x
    jsr vic_ensure_and_map_sram_bank
    lda current_overlay
    clc
    rts
