; input_csi.asm — Pure Intel 8080 CP/M 2.2 BDOS 6 (E=0xFF) input HAL.
;
; Requires main.asm to INCLUDE "memory.inc", "defs.inc", "state.inc",
; "bdos_io.asm", and "rng.asm" beforehand.
; Assembled with sjasmplus v1.24.0 (pure 0xNN hex syntax).

    EXPORT input_poll_key
    EXPORT input_get_key
    EXPORT input_wait_any_key

CSI_MAX_SEQ_BYTES EQU 32

; ---------------------------------------------------------------------------
; input_poll_key — Non-blocking normalized key poll.
; Output: A = normalized key code (or ASCII), or A = 0 if none (Z=1)
; Preserves: BC, DE, HL (clobbers AF)
; ---------------------------------------------------------------------------
input_poll_key:
    PUSH BC
    PUSH DE
    PUSH HL
    LD   A, (abi_esc_pending)
    OR   A
    JP   Z, .poll_raw
    LD   B, A
    XOR  A
    LD   (abi_esc_pending), A
    LD   A, B
    CP   KEY_ESC
    JP   NZ, .poll_done
    CALL _input_disambiguate_esc
    JP   .poll_done
.poll_raw:
    CALL bdos_rawio_poll
    OR   A
    JP   Z, .poll_done
    CALL _input_mix_entropy_keep_a
    CP   KEY_ESC
    JP   NZ, .poll_done
    CALL _input_disambiguate_esc
.poll_done:
    POP  HL
    POP  DE
    POP  BC
    OR   A
    RET

; ---------------------------------------------------------------------------
; input_get_key — Blocking normalized key read with entropy polling.
; Output: A = normalized key code (nonzero)
; Preserves: BC, DE, HL (clobbers AF)
; ---------------------------------------------------------------------------
input_get_key:
    PUSH BC
    PUSH DE
    PUSH HL
.get_top:
    LD   A, (abi_esc_pending)
    OR   A
    JP   Z, .get_poll_loop
    LD   B, A
    XOR  A
    LD   (abi_esc_pending), A
    LD   A, B
    CP   KEY_ESC
    JP   NZ, .get_done
    CALL _input_disambiguate_esc
    OR   A
    JP   Z, .get_top
    JP   .get_done

.get_poll_loop:
    CALL bdos_rawio_poll
    OR   A
    JP   NZ, .get_got_byte
    LD   HL, abi_entropy_poll
    INC  (HL)
    JP   NZ, .get_poll_loop
    INC  HL
    INC  (HL)
    JP   NZ, .get_poll_loop
    INC  HL
    INC  (HL)
    JP   NZ, .get_poll_loop
    INC  HL
    INC  (HL)
    JP   .get_poll_loop

.get_got_byte:
    CALL _input_mix_entropy_keep_a
    CP   KEY_ESC
    JP   NZ, .get_done
    CALL _input_disambiguate_esc
    OR   A
    JP   Z, .get_top
.get_done:
    POP  HL
    POP  DE
    POP  BC
    RET

; ---------------------------------------------------------------------------
; input_wait_any_key — Wait until any normalized keypress arrives.
; Output: A = normalized key code
; Preserves: BC, DE, HL (clobbers AF)
; ---------------------------------------------------------------------------
input_wait_any_key:
    JP   input_get_key

; ---------------------------------------------------------------------------
; Internal Helpers
; ---------------------------------------------------------------------------

_input_mix_entropy_keep_a:
    PUSH AF
    PUSH BC
    PUSH DE
    PUSH HL
    CALL rng_mix_entropy
    POP  HL
    POP  DE
    POP  BC
    POP  AF
    RET

_input_poll_csi_byte:
    LD   B, ESC_CSI_POLL_ITERS
.csi_wait_b:
    PUSH BC
    CALL bdos_rawio_poll
    POP  BC
    OR   A
    RET  NZ
    DEC  B
    JP   NZ, .csi_wait_b
    SCF
    RET

_input_disambiguate_esc:
    CALL _input_poll_csi_byte
    JP   NC, .esc_got_next
    LD   A, KEY_ESC
    RET
.esc_got_next:
    CP   '['
    JP   Z, .parse_csi
    CP   'O'
    JP   Z, .parse_ss3
    LD   (abi_esc_pending), A
    LD   A, KEY_ESC
    RET

.parse_ss3:
    CALL _input_poll_csi_byte
    JP   NC, .map_cursor_letter
    XOR  A
    RET

.parse_csi:
    LD   DE, 0
    LD   C, CSI_MAX_SEQ_BYTES
.csi_loop:
    PUSH BC
    PUSH DE
    CALL _input_poll_csi_byte
    POP  DE
    POP  BC
    JP   NC, .csi_byte_ok
    XOR  A
    RET
.csi_byte_ok:
    CP   KEY_ESC
    JP   Z, _input_disambiguate_esc
    CP   0x40
    JP   C, .csi_param
    CP   0x7F
    JP   C, .csi_final
.csi_param:
    CP   ';'
    JP   NZ, .csi_chk_digit
    LD   A, E
    OR   0x02                   ; seen_semi = 1
    LD   E, A
    JP   .csi_next
.csi_chk_digit:
    CP   '0'
    JP   C, .csi_bad_param
    CP   '9' + 1
    JP   NC, .csi_bad_param
    SUB  '0'
    LD   B, A                   ; B = digit 0..9
    LD   A, E
    AND  0x06                   ; seen_semi | bad_param?
    JP   NZ, .csi_next
    LD   A, E
    OR   0x01                   ; has_digit = 1
    LD   E, A
    LD   A, D
    CP   25
    JP   NC, .csi_bad_param
    ADD  A, A                   ; *2
    ADD  A, A                   ; *4
    ADD  A, D                   ; *5
    ADD  A, A                   ; *10
    ADD  A, B
    JP   C, .csi_bad_param
    LD   D, A
    JP   .csi_next

.csi_bad_param:
    LD   A, E
    OR   0x04
    LD   E, A
.csi_next:
    DEC  C
    JP   NZ, .csi_loop
    XOR  A
    RET

.csi_final:
    LD   B, A                   ; preserve CSI final byte across modifier check
    LD   A, E
    AND  0x04
    JP   NZ, .unknown_seq
    LD   A, B
    CP   '~'
    JP   Z, .csi_tilde

.map_cursor_letter:
    CP   'A'
    JP   NZ, .chk_b
    LD   A, KEY_UP
    RET
.chk_b:
    CP   'B'
    JP   NZ, .chk_c
    LD   A, KEY_DOWN
    RET
.chk_c:
    CP   'C'
    JP   NZ, .chk_d
    LD   A, KEY_RIGHT
    RET
.chk_d:
    CP   'D'
    JP   NZ, .chk_h
    LD   A, KEY_LEFT
    RET
.chk_h:
    CP   'H'
    JP   NZ, .chk_f
    LD   A, KEY_HOME
    RET
.chk_f:
    CP   'F'
    JP   NZ, .unknown_seq
    LD   A, KEY_END
    RET

.csi_tilde:
    LD   A, E
    AND  0x01
    JP   Z, .unknown_seq
    LD   A, D
    CP   1
    JP   Z, .ret_home
    CP   7
    JP   Z, .ret_home
    CP   4
    JP   Z, .ret_end
    CP   8
    JP   Z, .ret_end
    CP   5
    JP   Z, .ret_pgup
    CP   6
    JP   Z, .ret_pgdn
    CP   3
    JP   Z, .ret_del
.unknown_seq:
    XOR  A
    RET
.ret_home:
    LD   A, KEY_HOME
    RET
.ret_end:
    LD   A, KEY_END
    RET
.ret_pgup:
    LD   A, KEY_PGUP
    RET
.ret_pgdn:
    LD   A, KEY_PGDN
    RET
.ret_del:
    LD   A, KEY_DEL
    RET
