#importonce
// disk_reset_boot.s — Cold-boot-only disk session initialization helper
//
// Module ownership:
//   owner: resident Default (inline via disk_swap.s) on C64, C128, and
//     standalone unit tests; Plus/4 init-only boot tail (>= program_end,
//     overwritten once a dungeon map is drawn) when DISK_RESET_SESSION_EXTERNAL
//     is defined.
//   lifetime: cold boot only (runs once from entry_main / plus4_boot_init_tail
//     before restart_entry; restarts must preserve configured devices/mode).
//   callers: c64_boot_pre_test_init (c64/main.s), C128 cold boot (c128/main.s),
//     plus4_boot_init_tail (plus4/main.s), test_disk_swap.s, test_disk_swap128.s.

// ============================================================
// Session helpers
// ============================================================
disk_reset_session_state:
    lda #0
    sta disk_mode
    sta disk_setup_done
    lda #1
    sta disk_ui_result
#if HAL_STORAGE_PLUS4_BOOT_CHAIN_DEVICE
    lda #0
    sta program_device
    jsr disk_accept_plus4_chain_device
    lda $aa                     // Plus/4 retained BASIC LOAD device on some ROMs
    jsr disk_accept_plus4_program_device
    lda $ae                     // Current I/O device on other Plus/4 ROM paths
    jsr disk_accept_plus4_program_device
    lda program_device
    bne !program_device_ready+
!default_program_device:
    lda #8
    sta program_device
!program_device_ready:
    jmp !store_program_device+
disk_accept_plus4_chain_device:
    ldx #PLUS4_CHAIN_MAGIC_LEN - 1
!chain_cmp:
    lda PLUS4_CHAIN_MAGIC_ADDR,x
    cmp disk_plus4_chain_magic,x
    bne !done+
    dex
    bpl !chain_cmp-
    lda PLUS4_CHAIN_DEVICE_ADDR // Plus/4 boot chain shadow: actual MORIA4 load device
    jmp disk_accept_plus4_program_device
!done:
    rts
disk_plus4_chain_magic:
    .byte $4d,$4f,$52,$49,$41,$34 // "MORIA4"
disk_accept_plus4_program_device:
    ldx program_device
    bne !done+
    cmp #8
    bcc !done+
    cmp #31
    bcs !done+
    sta program_device
!done:
    rts
!store_program_device:
#else
#if HAL_STORAGE_MEDIA_STATE_TRACKING || HAL_STORAGE_PROGRAM_MEDIA_ALWAYS_AVAILABLE
    lda #8
#else
    lda $ba                     // KERNAL current device from the boot/load path
#endif
    sta program_device
#endif
#if HAL_STORAGE_PROGRAM_MEDIA_ALWAYS_AVAILABLE
    ldx #8                      // No boot LOAD device; first save drive is 8
#else
    ldx #9
    cmp #9
    bne !store_save_device+
    dex
#endif
!store_save_device:
    stx save_device
#if HAL_STORAGE_EXTENDED_DISK_DIAG
    lda #8
    sta disk_error_device
    lda #0
    sta disk_error_phase
    sta disk_error_readst
    sta disk_error_dos0
    sta disk_error_dos1
    sta disk_error_actual
    sta disk_error_expect
    sta disk_error_index
#endif
#if HAL_STORAGE_MEDIA_STATE_TRACKING
    lda #C128_MEDIA_UNKNOWN
    sta c128_media_state
#endif
    rts
