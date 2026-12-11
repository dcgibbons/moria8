#importonce
// legal_sysinfo.s — VIC-20 platform rows for LegalOverlay System Info (LEGALUI).
.encoding "screencode_mixed"

legal_sysinfo_draw_platform:
    // Platform
    lda #<legal_sysinfo_lbl_plat
    ldy #>legal_sysinfo_lbl_plat
    jsr legal_sysinfo_begin_row
    lda #<legal_sysinfo_plat_vic20
    ldy #>legal_sysinfo_plat_vic20
    jsr screen_put_string_ay

    // Build
    lda #<legal_sysinfo_lbl_build
    ldy #>legal_sysinfo_lbl_build
    jsr legal_sysinfo_begin_row
    lda #<legal_sysinfo_build_cart
    ldy #>legal_sysinfo_build_cart
    jsr screen_put_string_ay

    // System
    lda #<legal_sysinfo_lbl_sys
    ldy #>legal_sysinfo_lbl_sys
    jsr legal_sysinfo_begin_row
    lda vic_is_pal
    bne !pal+
    lda #<legal_sysinfo_sys_ntsc
    ldy #>legal_sysinfo_sys_ntsc
    jmp !put_sys+
!pal:
    lda #<legal_sysinfo_sys_pal
    ldy #>legal_sysinfo_sys_pal
!put_sys:
    jsr screen_put_string_ay

    // Drives / Storage backend
    lda #<legal_sysinfo_lbl_drv
    ldy #>legal_sysinfo_lbl_drv
    jsr legal_sysinfo_begin_row
    lda vic_save_backend
    bne !iec_mode+
    lda vic_flash_ready
    beq !flash_ro+
    lda #<legal_sysinfo_drv_flash
    ldy #>legal_sysinfo_drv_flash
    jmp !flash_put+
!flash_ro:
    lda #<legal_sysinfo_drv_flash_ro
    ldy #>legal_sysinfo_drv_flash_ro
!flash_put:
    jsr screen_put_string_ay
    jmp !last_io+
!iec_mode:
    lda #<legal_sysinfo_drv_iec
    ldy #>legal_sysinfo_drv_iec
    jsr screen_put_string_ay
    lda save_device
    jsr screen_put_decimal

!last_io:
    // Last I/O
    lda #<legal_sysinfo_lbl_io
    ldy #>legal_sysinfo_lbl_io
    jsr legal_sysinfo_begin_row
    jmp legal_sysinfo_put_last_io_common

legal_sysinfo_lbl_plat:  .text "Platform:"; .byte 0
legal_sysinfo_lbl_build: .text "Build:"; .byte 0
legal_sysinfo_lbl_sys:   .text "System:"; .byte 0
legal_sysinfo_lbl_drv:   .text "Storage:"; .byte 0
legal_sysinfo_lbl_io:    .text "Last I/O:"; .byte 0

legal_sysinfo_plat_vic20: .text "Commodore VIC-20"; .byte 0
#if VIC20_P3DCR
legal_sysinfo_build_cart: .text "280K Banked RAM"; .byte 0
legal_sysinfo_sys_ntsc:   .text "280KB SRAM  NTSC"; .byte 0
legal_sysinfo_sys_pal:    .text "280KB SRAM  PAL"; .byte 0
#else
legal_sysinfo_build_cart: .text "UltiMem 8MB Cart"; .byte 0
legal_sysinfo_sys_ntsc:   .text "32KB SRAM  NTSC"; .byte 0
legal_sysinfo_sys_pal:    .text "32KB SRAM  PAL"; .byte 0
#endif
legal_sysinfo_drv_flash:    .text "UltiMem Flash (4 slots)"; .byte 0
legal_sysinfo_drv_flash_ro: .text "UltiMem Flash (read-only)"; .byte 0
legal_sysinfo_drv_iec:      .text "IEC Drive #"; .byte 0
