#importonce
#import "../../shared/legal_entry.s"
// legal.s — VIC-20 LegalOverlay entry & Flash Bank 0 legal-text page reader.
// LEGALUI runs out of UltiMem SRAM Bank 19 ($A000-$AFFF) while callers may
// live in VicBlk3Main (Bank 3), TitleOverlay (Bank 16), or HelpOverlay (Bank 10).

tramp_ui_sysinfo_display:
    lda #1
    .byte $2c
tramp_ui_legal_display:
    lda #0
    sta legal_entry_mode

    lda current_overlay
    pha
    lda vic_blk5_cfg
    pha
    lda vic_blk5_bank
    pha

    lda #0
    sta current_overlay
    lda #VIC_BANK_LEGAL_EXT
    jsr vic_ensure_and_map_sram_bank
    :LegalSnapshot()
    jsr legal_viewer                // Restores ZP via :LegalRestore()

    pla
    tay
    pla
    tax
    jsr vic_restore_blk5_xy
    pla
    sta current_overlay
    jsr vic_platform_runtime_resync
    clc
    rts

#if !VIC20_P3DCR
// Copy 256 bytes from Flash Bank 0 page (A = $B4..$B8) -> legal_input_cache ($AF00)
// via VIC_BOUNCE_BUF_BASE ($0F00) so SRAM Bank 19 stays intact across the copy.
// Clobbers: A, X, Y
vic_legal_fill_page:
    sta !vlfp_src+ + 2
    php
    sei
    lda vic_blk5_cfg
    pha
    lda vic_blk5_bank
    pha
    lda #VIC_BANK_BOOT
    jsr vic_set_flash_bank
    ldy #0
!vlfp_rd:
!vlfp_src:
    lda $b400,y
    sta VIC_BOUNCE_BUF_BASE,y
    iny
    bne !vlfp_rd-
    pla
    tay
    pla
    tax
    jsr vic_restore_blk5_xy
    ldy #0
!vlfp_wr:
    lda VIC_BOUNCE_BUF_BASE,y
    sta legal_input_cache,y
    iny
    bne !vlfp_wr-
    plp
    rts
#endif

legal_entry_mode: .byte 0
