// boot.s — VIC-20 UltiMem 8 MB autostart bootloader ($A000-$A7FF, Flash Bank 0)
//
// Initializes KERNAL/VIC/VIA, maps UltiMem SRAM at RAM123 and BLK1..3 ($2000-$7FFF),
// unpacks descriptor-listed Flash chunks (VicLowTramp -> $0B00, VicResident -> $2400),
// clears $0400-$05FF, and jumps to $2400 (VIC_RESIDENT_BASE).

#import "memory.s"

.if (!cmdLineVars.containsKey("OVL_OUT")) {
    .error "OVL_OUT is required; generated files belong under build/"
}
.eval var OVL_OUT = cmdLineVars.get("OVL_OUT")
.segmentdef Boot [outBin=OVL_OUT + "/boot.bin", start=$a000, min=$a000, max=$a7ff]
.segment Boot

.const BOOT_STUB_ADDR = VIC_BOUNCE_BUF_BASE // $0F00 (outside VicLowTramp $0B00-$0EFF)

// ZP scratch used exclusively before Moria8 ZP initialization
.const bz_desc_lo = $f0
.const bz_desc_hi = $f1
.const bz_src_lo  = $f2
.const bz_src_hi  = $f3
.const bz_dst_lo  = $f4
.const bz_dst_hi  = $f5
.const bz_len_lo  = $f6
.const bz_len_hi  = $f7
.const bz_bank    = $f8

    .word boot_cold
    .word boot_warm
    .byte $41, $30, $c3, $c2, $cd   // "A0CBM" autostart signature

boot_warm:
boot_cold:
    sei
    cld
    ldx #$ff
    txs

    // Standard VIC-20 KERNAL cold initialization while BLK5 = Flash Bank 0
    // (VIC-20 KERNAL omits $FF81/$FF84/$FF87; call the $FD2F-$FD38 targets.)
    jsr $fd8d                       // RAMTAS
    jsr $ff8a                       // RESTOR ($FD52)
    jsr $fdf9                       // IOINIT
    jsr $e518                       // CINT
    sei

    // Black border & background immediately; disable KERNAL cursor blink & C=+SHIFT
    lda #$08
    sta $900f
    lda #1
    sta VIC_KERNAL_BLNSW
    lda #$80
    sta $0291

    // Map UltiMem: RAM123 = SRAM Bank 0, BLK1..3 = SRAM Banks 1..3, BLK5 = Flash ROM
    lda #0
    sta ULTIMEM_RAM_BANK_HI
    sta ULTIMEM_BLK1_BANK_HI
    sta ULTIMEM_BLK2_BANK_HI
    sta ULTIMEM_BLK3_BANK_HI
    sta ULTIMEM_BLK5_BANK_HI
    sta ULTIMEM_RAM_BANK_LO
    lda #1
    sta ULTIMEM_BLK1_BANK_LO
    lda #2
    sta ULTIMEM_BLK2_BANK_LO
    lda #3
    sta ULTIMEM_BLK3_BANK_LO
    lda #ULTIMEM_CFG1_RUN
    sta ULTIMEM_CFG1
    lda #ULTIMEM_CFG2_ROM
    sta ULTIMEM_CFG2

    // Copy RAM unpacker stub to BOOT_STUB_ADDR ($0F00), guard NMI before bank switch, and run it
    ldx #0
!copy_stub:
    lda boot_stub,x
    sta BOOT_STUB_ADDR,x
    inx
    cpx #boot_stub_end - boot_stub
    bne !copy_stub-
    lda #<boot_nmi_rti
    sta $0318
    lda #>boot_nmi_rti
    sta $0319
    jmp BOOT_STUB_ADDR

boot_stub:
.pseudopc BOOT_STUB_ADDR {
    lda #<VIC_BOOT_DESC_BASE
    sta bz_desc_lo
    lda #>VIC_BOOT_DESC_BASE
    sta bz_desc_hi

!next_desc:
    lda #VIC_BANK_BOOT
    sta ULTIMEM_BLK5_BANK_LO
    ldy #0
    lda (bz_desc_lo),y
    cmp #$ff
    beq !descs_done+
    sta bz_bank
    iny
    lda (bz_desc_lo),y
    sta bz_src_lo
    iny
    lda (bz_desc_lo),y
    sta bz_src_hi
    iny
    lda (bz_desc_lo),y
    sta bz_dst_lo
    iny
    lda (bz_desc_lo),y
    sta bz_dst_hi
    iny
    lda (bz_desc_lo),y
    sta bz_len_lo
    iny
    lda (bz_desc_lo),y
    sta bz_len_hi

    // Advance descriptor pointer by 7 bytes
    clc
    lda bz_desc_lo
    adc #7
    sta bz_desc_lo
    bcc !bank_sw+
    inc bz_desc_hi

!bank_sw:
    lda bz_bank
    sta ULTIMEM_BLK5_BANK_LO

    // Copy bz_len_hi full pages (256 B each)
    ldy #0
    ldx bz_len_hi
    beq !tail_bytes+
!page_loop:
    lda (bz_src_lo),y
    sta (bz_dst_lo),y
    iny
    bne !page_loop-
    inc bz_src_hi
    inc bz_dst_hi
    dex
    bne !page_loop-

!tail_bytes:
    ldx bz_len_lo
    beq !next_desc-
!tail_loop:
    lda (bz_src_lo),y
    sta (bz_dst_lo),y
    iny
    dex
    bne !tail_loop-
    jmp !next_desc-

!descs_done:
    // Clear RAM123 floor/creature scratch ($0400-$05FF)
    lda #0
    tax
!clr_low:
    sta $0400,x
    sta $0500,x
    inx
    bne !clr_low-

    jmp VIC_RESIDENT_BASE

boot_nmi_rti:
    rti
}
boot_stub_end:
.assert "boot stub fits bounce buffer", boot_stub_end - boot_stub <= 256, true
