// loader_p3.s — Standalone Penultimate+3dcr 280 KB SD2IEC loader (MORIA8.PRG).
// Lives strictly in internal fixed VIC-20 RAM ($1201-$1AFF) with 256 B staging
// buffer at $1B00-$1BFF so $9806 bank switches never swap running loader code.
// Loads M8B1*..M8B6* into Banks 1..6 and M8B0* into Bank 0, then jumps to $2400.

.encoding "petscii_upper"

#import "memory.s"

.const KERNAL_SETLFS = $ffba
.const KERNAL_SETNAM = $ffbd
.const KERNAL_CHROUT = $ffd2
.const KERNAL_LOAD   = $ffd5
.const KERNAL_FA     = $ba

.const P3_BANK_REG         = $9806
.const P3_BOOT_DEV_HANDOFF = $03fe
.const LDR_STAGE_BUF       = $1b00
.const LDR_PROBE_ADDR      = $a800

// Free VIC-20 KERNAL/BASIC zero-page pointers (outside $D9-$F2 line link table!)
.const p3b_src_lo = $fb
.const p3b_src_hi = $fc
.const p3b_dst_lo = $fd
.const p3b_dst_hi = $fe

* = $1201
    .word basic_end
    .word 10
    .byte $9e
    .text "4624"
    .byte 0
basic_end:
    .word 0

* = $1210
start:
    // Capture boot IEC device (default 8 if <8 or >11)
    lda KERNAL_FA
    cmp #8
    bcc !def_dev+
    cmp #12
    bcc !dev_ok+
!def_dev:
    lda #8
!dev_ok:
    sta ldr_dev
    sta P3_BOOT_DEV_HANDOFF

    lda #$93                        // Clear screen
    jsr KERNAL_CHROUT
    lda #<str_banner
    ldy #>str_banner
    jsr puts_line
    lda #<str_chk
    ldy #>str_chk
    jsr puts_line

    // Probe Banks 0..6 at $A800 with 27-cycle settle delay after STA $9806
    jsr probe_280k_banks
    bcc !ram_ok+
    lda #<str_no280k_1
    ldy #>str_no280k_1
    jsr puts_line
    lda #<str_no280k_2
    ldy #>str_no280k_2
    jsr puts_line
    lda #<str_no280k_3
    ldy #>str_no280k_3
    jsr puts_line
    rts                             // Cleanly return to BASIC

!ram_ok:
    // Load & unpack M8B1*..M8B6* (idx 0..5), then M8B0* (idx 6)
    lda #0
    sta ldr_idx
!load_loop:
    jsr print_load_progress

    lda ldr_idx
    asl
    asl
    clc
    adc ldr_idx                     // idx * 5
    adc #<ldr_filenames
    tax
    lda #>ldr_filenames
    adc #0
    tay
    lda #5                          // "M8Bn*"
    jsr KERNAL_SETNAM

    lda #1
    ldx ldr_dev
    ldy #1                          // Secondary addr 1 = use PRG load address ($2000)
    jsr KERNAL_SETLFS

    lda #0
    jsr KERNAL_LOAD
    bcc !loaded_ok+
    jmp load_failed
!loaded_ok:
    lda ldr_idx
    cmp #6
    beq !unpack_bank0+
    // M8B1..M8B6: walk descriptors directly in Bank 0 $2000
    lda #0
    sta ldr_walk_bank
    jsr unpack_descriptors
    inc ldr_idx
    bne !load_loop-

!unpack_bank0:
    // M8B0 overlaps Bank 0 $2000-$7FFF; stage 96 pages (24 KB) into Bank 7 $2000-$7FFF first
    sei
    lda #0
    sta ldr_src_bk
    lda #7
    sta ldr_dst_bk
    lda #$20
    sta p3b_src_hi
    sta p3b_dst_hi
    lda #0
    sta p3b_src_lo
    sta p3b_dst_lo
    lda #96
    sta ldr_page_cnt
!stage_b0:
    jsr copy_256_page
    inc p3b_src_hi
    inc p3b_dst_hi
    dec ldr_page_cnt
    bne !stage_b0-
    cli

    lda #7
    sta ldr_walk_bank
    jsr unpack_descriptors

    // Preload initial Bank 0 active windows:
    //   $0400-$05FF cleared (FLOOR_ITEM_BASE + CREATURE_BASE)
    //   $6000-$7FFF = VicBlk3Main (from Bank 1 $2000, 32 pages)
    //   $A000-$BFFF = VicRuntime  (from Bank 2 $2000, 32 pages)
    sei
    lda #0
    jsr ldr_set_bank_a
    ldx #0
!clr_low:
    sta $0400,x
    sta $0500,x
    inx
    bne !clr_low-

    lda #1
    ldx #$20
    ldy #>VIC_BLK3_BASE
    jsr copy_bank_to_b0_32p

    lda #2
    ldx #$20
    ldy #>BANKED_DATA_BASE
    jsr copy_bank_to_b0_32p

    lda #0
    jsr ldr_set_bank_a
    ldx #$ff
    txs
    jmp VIC_RESIDENT_BASE           // $2400 entry_main with SEI & Bank 0 active

load_failed:
    lda #$0d
    jsr KERNAL_CHROUT
    lda #<str_err
    ldy #>str_err
    jsr puts_raw
    ldx ldr_idx
    lda ldr_file_digit,x
    jsr KERNAL_CHROUT
    lda #$0d
    jsr KERNAL_CHROUT
    lda #0
    jsr ldr_set_bank_a
    cli
    rts

// ------------------------------------------------------------
// Input: A = bank (0..7). Preserves: A, X. Waits >= 27 cycles after STA $9806.
// ------------------------------------------------------------
ldr_set_bank_a:
    sta P3_BANK_REG
    ldy #4
!ls_wait:
    dey
    bne !ls_wait-
    rts

// Probe Banks 0..6 at $A800; return C=0 if all 7 distinct, C=1 otherwise.
probe_280k_banks:
    sei
    ldx #0
!pb_wr:
    txa
    jsr ldr_set_bank_a
    txa
    clc
    adc #$a0
    sta LDR_PROBE_ADDR
    inx
    cpx #7
    bne !pb_wr-

    ldx #0
!pb_rd:
    txa
    jsr ldr_set_bank_a
    txa
    clc
    adc #$a0
    cmp LDR_PROBE_ADDR
    bne !pb_fail+
    inx
    cpx #7
    bne !pb_rd-

    lda #0
    jsr ldr_set_bank_a
    cli
    clc
    rts
!pb_fail:
    lda #0
    jsr ldr_set_bank_a
    cli
    sec
    rts

// Copy 32 pages (8 KB) from (A, X:00) -> (Bank 0, Y:00) under SEI
copy_bank_to_b0_32p:
    sta ldr_src_bk
    lda #0
    sta ldr_dst_bk
    sta p3b_src_lo
    sta p3b_dst_lo
    stx p3b_src_hi
    sty p3b_dst_hi
    lda #32
    sta ldr_page_cnt
!cb32_lp:
    jsr copy_256_page
    inc p3b_src_hi
    inc p3b_dst_hi
    dec ldr_page_cnt
    bne !cb32_lp-
    rts

// Walk 7-byte descriptor table starting at (ldr_walk_bank, $2000) under SEI.
// Format: dst_bank(1), src_off(2 LE from $2000), dst_addr(2 LE), len(2 LE); $FF end.
unpack_descriptors:
    sei
    lda #$00
    sta ldr_desc_lo
    lda #$20
    sta ldr_desc_hi
!ud_next:
    lda ldr_desc_lo
    sta p3b_src_lo
    lda ldr_desc_hi
    sta p3b_src_hi
    lda ldr_walk_bank
    jsr ldr_set_bank_a
    ldy #0
    lda (p3b_src_lo),y
    cmp #$ff
    beq !ud_done+
    sta ldr_dst_bk
    iny
    lda (p3b_src_lo),y              // src_off lo
    pha
    iny
    lda (p3b_src_lo),y              // src_off hi
    pha
    iny
    lda (p3b_src_lo),y
    sta p3b_dst_lo
    iny
    lda (p3b_src_lo),y
    sta p3b_dst_hi
    iny
    lda (p3b_src_lo),y
    sta ldr_len_lo
    iny
    lda (p3b_src_lo),y
    sta ldr_len_hi
    pla
    clc
    adc #$20                        // base $2000 + src_off_hi
    sta p3b_src_hi
    pla
    sta p3b_src_lo

    lda #0
    jsr ldr_set_bank_a

    // Advance descriptor pointer by 7
    clc
    lda ldr_desc_lo
    adc #7
    sta ldr_desc_lo
    bcc !ud_copy+
    inc ldr_desc_hi

!ud_copy:
    lda ldr_walk_bank
    sta ldr_src_bk
!ud_full_pages:
    lda ldr_len_hi
    beq !ud_tail+
    jsr copy_256_page
    inc p3b_src_hi
    inc p3b_dst_hi
    dec ldr_len_hi
    jmp !ud_full_pages-

!ud_tail:
    lda ldr_len_lo
    beq !ud_next-
    jsr copy_n_bytes
    jmp !ud_next-

!ud_done:
    lda #0
    jsr ldr_set_bank_a
    cli
    rts

// Copy 256 bytes from (ldr_src_bk, p3b_src) -> (ldr_dst_bk, p3b_dst) via LDR_STAGE_BUF.
// Leaves Bank 0 active. Preserves pointers.
copy_256_page:
    lda ldr_src_bk
    jsr ldr_set_bank_a
    ldy #0
!c256_rd:
    lda (p3b_src_lo),y
    sta LDR_STAGE_BUF,y
    iny
    bne !c256_rd-
    lda ldr_dst_bk
    jsr ldr_set_bank_a
    ldy #0
!c256_wr:
    lda LDR_STAGE_BUF,y
    sta (p3b_dst_lo),y
    iny
    bne !c256_wr-
    lda #0
    jmp ldr_set_bank_a

// Copy ldr_len_lo (1..255) bytes from (ldr_src_bk, p3b_src) -> (ldr_dst_bk, p3b_dst).
copy_n_bytes:
    lda ldr_src_bk
    jsr ldr_set_bank_a
    ldy #0
!cn_rd:
    lda (p3b_src_lo),y
    sta LDR_STAGE_BUF,y
    iny
    cpy ldr_len_lo
    bne !cn_rd-
    lda ldr_dst_bk
    jsr ldr_set_bank_a
    ldy #0
!cn_wr:
    lda LDR_STAGE_BUF,y
    sta (p3b_dst_lo),y
    iny
    cpy ldr_len_lo
    bne !cn_wr-
    lda #0
    jmp ldr_set_bank_a

print_load_progress:
    lda #$0d
    jsr KERNAL_CHROUT
    lda #<str_loading
    ldy #>str_loading
    jsr puts_raw
    clc
    lda ldr_idx
    adc #$31                        // '1'..'7'
    jsr KERNAL_CHROUT
    lda #<str_of7
    ldy #>str_of7
    jmp puts_raw

puts_line:
    jsr puts_raw
    lda #$0d
    jmp KERNAL_CHROUT

puts_raw:
    sta p3b_src_lo
    sty p3b_src_hi
    ldy #0
!pr_lp:
    lda (p3b_src_lo),y
    beq !pr_dn+
    jsr KERNAL_CHROUT
    iny
    bne !pr_lp-
!pr_dn:
    rts

ldr_filenames:
    .text "M8B1*"
    .text "M8B2*"
    .text "M8B3*"
    .text "M8B4*"
    .text "M8B5*"
    .text "M8B6*"
    .text "M8B0*"

ldr_file_digit:
    .text "1234560"

str_banner:   .text "MORIA8 VIC-20 (280K)"; .byte 0
str_chk:      .text "CHECKING 280K RAM..."; .byte 0
str_no280k_1: .text "280K MODE NOT ACTIVE"; .byte 0
str_no280k_2: .text "SELECT 280K IN MENU"; .byte 0
str_no280k_3: .text "AND RUN AGAIN."; .byte 0
str_loading:  .text "LOADING "; .byte 0
str_of7:      .text "/7"; .byte 0
str_err:      .text "LOAD ERROR: M8B"; .byte 0

ldr_dev:      .byte 8
ldr_idx:      .byte 0
ldr_walk_bank:.byte 0
ldr_desc_lo:  .byte 0
ldr_desc_hi:  .byte 0
ldr_src_bk:   .byte 0
ldr_dst_bk:   .byte 0
ldr_page_cnt: .byte 0
ldr_len_lo:   .byte 0
ldr_len_hi:   .byte 0

loader_end:
.assert "loader_p3 fits below $1B00 staging buffer", loader_end < LDR_STAGE_BUF, true
