; dat_loader.asm — Pure Intel 8080 MORIA8.DAT ('M8CP') loader & overlay streamer.
;
; Requires main.asm to INCLUDE "memory.inc", "dat_toc.inc", "state.inc",
; "cpu_helpers.asm", and "bdos_io.asm" beforehand.
; Assembled with sjasmplus v1.24.0 (pure 0xNN hex syntax).

    EXPORT dat_init
    EXPORT dat_lookup_slot
    EXPORT dat_read_slot_record
    EXPORT dat_get_cold_byte_len
    EXPORT overlay_load
    EXPORT ovl_to_dat_slot

; ---------------------------------------------------------------------------
; dat_init — Open MORIA8.DAT pinned to abi_program_drive + 1, validate 'M8CP'
; TOC records 0 & 1, validate rec_count_hi == 0 across all slots, and populate
; the 127-byte in-RAM dat_toc_cache. Always leaves BDOS DMA at 0xD080.
; Output: CF = 0 on success, CF = 1 on failure
; Clobbers: AF, BC, DE, HL
; ---------------------------------------------------------------------------
dat_init:
    LD   HL, dat_toc_cache
    LD   BC, DAT_CACHE_SIZE
    CALL memzero_hl_bc

    CALL bdos_reset_dma_default
    CALL bdos_open_dat
    RET  C

    ; Read TOC record 0 into cpm_dma_buf (0xD080)
    LD   DE, FCB_DAT_ADDR
    LD   HL, 0
    CALL bdos_read_rand
    RET  C

    ; Verify 'M','8','C','P' magic and DAT_VERSION == 1
    LD   HL, CPM_DMA_BUF_BASE
    LD   A, (HL)
    CP   DAT_MAGIC_0
    JP   NZ, .dat_bad
    INC  HL
    LD   A, (HL)
    CP   DAT_MAGIC_1
    JP   NZ, .dat_bad
    INC  HL
    LD   A, (HL)
    CP   DAT_MAGIC_2
    JP   NZ, .dat_bad
    INC  HL
    LD   A, (HL)
    CP   DAT_MAGIC_3
    JP   NZ, .dat_bad
    INC  HL
    LD   A, (HL)                ; byte 4 = version
    CP   DAT_VERSION
    JP   NZ, .dat_bad
    INC  HL
    LD   A, (HL)                ; byte 5 = entry_count
    OR   A
    JP   Z, .dat_bad
    CP   DAT_MAX_ENTRIES + 1
    JP   NC, .dat_bad

    LD   (dat_toc_cache + 2), A
    LD   C, A                   ; C = entry_count
    CP   20
    JP   C, .rec0_cnt_ok
    LD   A, 20
.rec0_cnt_ok:
    LD   B, A                   ; B = slots in record 0 (1..20)
    LD   HL, CPM_DMA_BUF_BASE + DAT_TOC_OFFSET
    LD   DE, dat_toc_cache + DAT_CACHE_HEADER_SIZE
    CALL _dat_parse_toc_entries
    JP   C, .dat_bad

    ; Save slot 20 start_rec (bytes 126..127 of record 0) across record 1 read
    LD   HL, (CPM_DMA_BUF_BASE + 126)
    PUSH HL
    PUSH BC

    LD   DE, FCB_DAT_ADDR
    LD   HL, 1
    CALL bdos_read_rand
    POP  BC                     ; C = entry_count
    POP  HL                     ; HL = slot 20 start_rec from record 0
    RET  C

    LD   A, C
    CP   21
    JP   C, .toc_done

    ; Slot 20 straddles rec 0 and rec 1
    LD   A, (CPM_DMA_BUF_BASE + 1)
    OR   A
    JP   NZ, .dat_bad
    LD   DE, dat_toc_cache + DAT_CACHE_HEADER_SIZE + (20 * DAT_CACHE_ENTRY_SIZE)
    EX   DE, HL                 ; HL = cache[20], DE = start_rec
    LD   (HL), E
    INC  HL
    LD   (HL), D
    INC  HL
    LD   A, (CPM_DMA_BUF_BASE + 0)
    LD   (HL), A
    INC  HL
    EX   DE, HL                 ; DE = cache[21]

    LD   A, C
    SUB  21
    JP   Z, .toc_done
    LD   B, A
    LD   HL, CPM_DMA_BUF_BASE + 4
    CALL _dat_parse_toc_entries
    JP   C, .dat_bad

.toc_done:
    LD   A, 1
    LD   (dat_toc_cache + 0), A
    LD   A, DAT_VERSION
    LD   (dat_toc_cache + 1), A
    CALL bdos_reset_dma_default
    OR   A
    RET

.dat_bad:
    LD   A, 0xFE
    LD   (abi_last_bdos_err), A
    CALL bdos_reset_dma_default
    SCF
    RET

; Internal: copy B x 6-byte TOC entries at HL into 3-byte cache entries at DE.
_dat_parse_toc_entries:
    PUSH BC
.pte_loop:
    LD   A, (HL)
    LD   (DE), A
    INC  HL
    INC  DE
    LD   A, (HL)
    LD   (DE), A
    INC  HL
    INC  DE
    LD   A, (HL)
    LD   (DE), A
    INC  HL
    INC  DE
    LD   A, (HL)                ; rec_count hi MUST be 0
    OR   A
    JP   NZ, .pte_fail
    INC  HL
    INC  HL
    INC  HL
    DEC  B
    JP   NZ, .pte_loop
    POP  BC
    OR   A
    RET
.pte_fail:
    POP  BC
    SCF
    RET

; ---------------------------------------------------------------------------
; dat_lookup_slot — Look up cached MORIA8.DAT TOC entry by slot ID.
; Input:  A  = slot_id (0..40)
; Output: HL = start_rec (u16), B = rec_count (u8, 1..255), CF = 0 if present
;         CF = 1 if uninitialized, out of range, or empty
; Clobbers: AF, BC, DE, HL
; ---------------------------------------------------------------------------
dat_lookup_slot:
    LD   B, A
    LD   A, (dat_toc_cache + 0)
    OR   A
    JP   Z, .lkp_fail
    LD   A, (dat_toc_cache + 2)
    CP   B
    JP   C, .lkp_fail
    JP   Z, .lkp_fail
    LD   L, B
    LD   H, 0
    LD   E, L
    LD   D, H
    ADD  HL, HL
    ADD  HL, DE
    LD   DE, dat_toc_cache + DAT_CACHE_HEADER_SIZE
    ADD  HL, DE
    LD   E, (HL)
    INC  HL
    LD   D, (HL)
    INC  HL
    LD   B, (HL)
    LD   A, B
    OR   A
    JP   Z, .lkp_fail
    EX   DE, HL
    OR   A
    RET
.lkp_fail:
    LD   HL, 0
    LD   B, 0
    SCF
    RET

; ---------------------------------------------------------------------------
; dat_read_slot_record — Read one 128-byte record from a MORIA8.DAT slot.
; Input:  A  = slot_id
;         DE = 0-based relative record index within slot
;         HL = destination 128-byte buffer
; Output: CF = 0, A = 0 on success; CF = 1, A != 0 on error
; Clobbers: AF, BC, DE, HL
; ---------------------------------------------------------------------------
dat_read_slot_record:
    PUSH HL                     ; [dest]
    PUSH DE                     ; [dest, rel_rec]
    CALL dat_lookup_slot        ; HL = start_rec, B = rec_count
    POP  DE                     ; [dest]; DE = rel_rec
    JP   C, .rsr_bad_rec
    LD   A, D
    OR   A
    JP   NZ, .rsr_bad_rec
    LD   A, E
    CP   B
    JP   NC, .rsr_bad_rec
    ADD  HL, DE                 ; HL = abs_rec
    POP  DE                     ; DE = dest
    PUSH HL                     ; [abs_rec]
    LD   HL, CPM_DMA_BUF_BASE
    CALL cmp_hl_de
    JP   Z, .rsr_direct_default
    CALL bdos_set_dma           ; DE = dest
    POP  HL
    LD   DE, FCB_DAT_ADDR
    CALL bdos_read_rand
    PUSH AF
    CALL bdos_reset_dma_default
    POP  AF
    RET
.rsr_direct_default:
    POP  HL
    LD   DE, FCB_DAT_ADDR
    JP   bdos_read_rand
.rsr_bad_rec:
    POP  HL
    LD   A, 0xFF
    LD   (abi_last_bdos_err), A
    SCF
    RET

; ---------------------------------------------------------------------------
; dat_get_cold_byte_len — Read exact u16 byte_len for a slot from MORIA8.DAT TOC.
; Input:  A  = slot_id
; Output: HL = u16 byte_len, CF = 0 on success; HL = 0, CF = 1 on failure
; Clobbers: AF, BC, DE, HL
; ---------------------------------------------------------------------------
dat_get_cold_byte_len:
    LD   B, A
    LD   A, (dat_toc_cache + 0)
    OR   A
    JP   Z, .gbl_fail
    LD   A, (dat_toc_cache + 2)
    CP   B
    JP   C, .gbl_fail
    JP   Z, .gbl_fail
    LD   A, B
    CP   20
    JP   NC, .gbl_rec1
    LD   L, A
    LD   H, 0
    ADD  HL, HL
    LD   E, L
    LD   D, H
    ADD  HL, HL
    ADD  HL, DE
    LD   DE, 10
    ADD  HL, DE
    PUSH HL
    LD   HL, 0
    JP   .gbl_read_toc
.gbl_rec1:
    CP   20
    JP   NZ, .gbl_rec1_21p
    LD   HL, 2
    PUSH HL
    LD   HL, 1
    JP   .gbl_read_toc
.gbl_rec1_21p:
    SUB  21
    LD   L, A
    LD   H, 0
    ADD  HL, HL
    LD   E, L
    LD   D, H
    ADD  HL, HL
    ADD  HL, DE
    LD   DE, 8
    ADD  HL, DE
    PUSH HL
    LD   HL, 1
.gbl_read_toc:
    PUSH HL
    CALL bdos_reset_dma_default
    POP  HL
    LD   DE, FCB_DAT_ADDR
    CALL bdos_read_rand
    POP  HL
    JP   C, .gbl_fail
    LD   DE, CPM_DMA_BUF_BASE
    ADD  HL, DE
    LD   E, (HL)
    INC  HL
    LD   D, (HL)
    EX   DE, HL
    OR   A
    RET
.gbl_fail:
    LD   HL, 0
    SCF
    RET

; ---------------------------------------------------------------------------
; overlay_load — Stream overlay ovl_id (1..OVL_COUNT) directly into 0x5600+.
; Input:  A = ovl_id (1..26)
; Output: CF = 0 on success (abi_current_overlay = ovl_id)
;         CF = 1 on error (abi_current_overlay = OVL_NONE if window dirtied)
; ALWAYS restores BDOS DMA to 0xD080 on BOTH success and error paths!
; Clobbers: AF, BC, DE, HL
; ---------------------------------------------------------------------------
overlay_load:
    OR   A
    JP   Z, .ovl_bad_id
    CP   OVL_COUNT + 1
    JP   NC, .ovl_bad_id

    PUSH AF
    DEC  A
    LD   E, A
    LD   D, 0
    LD   HL, ovl_to_dat_slot
    ADD  HL, DE
    LD   A, (HL)
    CALL dat_lookup_slot        ; HL = start_rec, B = rec_count
    JP   C, .ovl_lookup_fail
    LD   A, B
    OR   A
    JP   Z, .ovl_range_fail
    CP   OVL_MAX_RECORDS + 1
    JP   NC, .ovl_range_fail

    CALL busy_corner_begin
    CALL busy_corner_tick
    LD   DE, OVL_WINDOW_BASE
.ovl_loop:
    PUSH BC
    PUSH HL
    PUSH DE
    CALL bdos_set_dma
    POP  DE
    POP  HL
    PUSH DE
    PUSH HL
    LD   DE, FCB_DAT_ADDR
    CALL bdos_read_rand
    POP  HL
    POP  DE
    POP  BC
    JP   C, .ovl_stream_err
    INC  HL
    PUSH HL
    LD   HL, CPM_RECORD_SIZE
    ADD  HL, DE
    EX   DE, HL
    POP  HL
    LD   A, B
    AND  0x07
    JP   NZ, .ovl_no_tick
    CALL busy_corner_tick
.ovl_no_tick:
    DEC  B
    JP   NZ, .ovl_loop

    CALL bdos_reset_dma_default
    CALL busy_corner_end
    POP  AF
    LD   (abi_current_overlay), A
    OR   A
    RET

.ovl_stream_err:
    XOR  A
    LD   (abi_current_overlay), A
    POP  AF
    CALL bdos_reset_dma_default
    CALL busy_corner_end
    SCF
    RET

.ovl_range_fail:
    LD   A, 0xFE
    LD   (abi_last_bdos_err), A
.ovl_lookup_fail:
    POP  AF
.ovl_bad_id:
    CALL bdos_reset_dma_default
    SCF
    RET

ovl_to_dat_slot:
    DB   0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13
    DB   20, 21, 22, 23, 24
    DB   25, 26, 27, 28, 29, 30, 31
ovl_to_dat_slot_end:
    ASSERT (ovl_to_dat_slot_end - ovl_to_dat_slot) == OVL_COUNT
