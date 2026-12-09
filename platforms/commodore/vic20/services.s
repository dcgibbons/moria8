#importonce
// services.s — VIC-20 runtime lifecycle HAL hooks

hal_platform_init_early:
    lda #<vic_nmi_rti
    sta $0318
    lda #>vic_nmi_rti
    sta $0319
#if !VIC20_P3DCR
    lda #0
    sta ULTIMEM_RAM_BANK_HI
    sta ULTIMEM_BLK1_BANK_HI
    sta ULTIMEM_BLK2_BANK_HI
    sta ULTIMEM_BLK3_BANK_HI
    sta ULTIMEM_BLK5_BANK_HI
    lda #ULTIMEM_CFG1_RUN
    sta ULTIMEM_CFG1
#endif
    clc
    rts

hal_platform_init_runtime:
vic_platform_runtime_resync:
    php
    sei
    lda #1
    sta VIC_KERNAL_BLNSW            // Keep KERNAL cursor blink disabled
    lda #$80
    sta $0291                       // Keep C=+SHIFT charset switch locked
    lda #$40
    sta $028a                       // Disable KERNAL key auto-repeat (RPTFLG bit 6)
    lda #<vic_nmi_rti
    sta $0318
    lda #>vic_nmi_rti
    sta $0319
#if !VIC20_P3DCR
    lda #ULTIMEM_CFG1_RUN
    sta ULTIMEM_CFG1
#endif
    ldx vic_blk5_cfg
    ldy vic_blk5_bank
    jsr vic_restore_blk5_xy
#if VIC20_P3DCR
    bit vic_native_mode
    bpl !vprr_bmp+
    lda #VIC_NAT_CR5_VALUE
    sta VIC_CR5
    lda #VIC_NAT_COLS_VALUE
    sta VIC_CR2
    lda #VIC_NAT_ROWS_VALUE
    sta VIC_CR3
    bne !vprr_crf+
!vprr_bmp:
#endif
    lda #$cc
    sta VIC_CR5
    lda #VIC_COLS_VALUE
    sta VIC_CR2
    lda #VIC_ROWS_VALUE
    sta VIC_CR3
!vprr_crf:
    lda #$08
    sta VIC_CRF
    plp
    clc
    rts

vic_platform_main_loop_begin:
vic_platform_vector_reassert:
    jsr vic_platform_runtime_resync
    clc
    rts

hal_platform_character_sheet_begin:
    clc
    rts

hal_platform_shutdown:
    jsr hal_sound_stop
    rts

hal_platform_panic:
    sei
    lda #$2a
    sta $900f                       // Red screen + red border (non-reverse) indicates panic
!panic_halt:
    jmp !panic_halt-

// Installs platform handlers into core platform_services_api.s shims.
vic_platform_services_install:
    lda #$4c
    sta platform_main_loop_begin_api
    sta platform_vector_reassert_api
    sta platform_runtime_resync_api
    lda #<vic_platform_main_loop_begin
    sta platform_main_loop_begin_api + 1
    lda #>vic_platform_main_loop_begin
    sta platform_main_loop_begin_api + 2
    lda #<vic_platform_vector_reassert
    sta platform_vector_reassert_api + 1
    lda #>vic_platform_vector_reassert
    sta platform_vector_reassert_api + 2
    lda #<vic_platform_runtime_resync
    sta platform_runtime_resync_api + 1
    lda #>vic_platform_runtime_resync
    sta platform_runtime_resync_api + 2
    jmp platform_services_mark_installed
