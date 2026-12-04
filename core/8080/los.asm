; los.asm — Resident Intel 8080 Line-of-Sight & Dungeon Visibility (M3)
;
; Pure Intel 8080 assembly (zero Z80-only instructions).
; Exports: los_check, los_update_visibility

    IFNDEF CORE_8080_LOS_ASM
    DEFINE CORE_8080_LOS_ASM 1

    EXPORT los_check
    EXPORT los_update_visibility

; ------------------------------------------------------------
; los_check — Major-axis integer Bresenham LOS trace from (C,B) to (E,D)
; Input:  B = y0, C = x0, D = y1, E = x1
; Output: CF = 1 clear, CF = 0 blocked. Preserves BC, DE.
; ------------------------------------------------------------
los_check:
    LD   A, B
    CP   MAP_ROWS
    RET  NC
    LD   A, D
    CP   MAP_ROWS
    RET  NC
    LD   A, C
    CP   MAP_COLS
    RET  NC
    LD   A, E
    CP   MAP_COLS
    RET  NC

.ok_b:
    LD   A, B
    CP   D
    JP   NZ, .ns
    LD   A, C
    CP   E
    JP   NZ, .ns
    SCF
    RET

.ns:
    PUSH BC
    PUSH DE

    LD   A, E
    SUB  C
    LD   L, 1
    JP   NC, .dxp
    CALL neg_a
    LD   L, 0xFF
.dxp:
    LD   H, A                   ; H=adx, L=sdx

    LD   A, D
    SUB  B
    LD   E, 1
    JP   NC, .dyp
    CALL neg_a
    LD   E, 0xFF
.dyp:
    LD   D, A                   ; D=ady, E=sdy
    CP   H
    JP   NC, .have_steps
    LD   A, H                   ; A = steps = max(adx, ady)
.have_steps:
    ; Stack frame (from SP up):
    ;   +0: rem_steps, +1: err_x (0)
    ;   +2: err_y (0), +3: steps
    ;   +4: sdx,       +5: adx
    ;   +6: sdy,       +7: ady
    ;   +8: x1,        +9: y1 (saved caller DE)
    PUSH DE                     ; +6: sdy, +7: ady
    PUSH HL                     ; +4: sdx, +5: adx
    LD   H, A
    LD   L, 0
    PUSH HL                     ; +2: err_y (0), +3: steps
    LD   H, L
    LD   L, A
    PUSH HL                     ; +0: rem_steps, +1: err_x (0)

.step_lp:
    PUSH BC                     ; +0: old_x, +1: old_y (all frame offsets +2)
    LD   HL, 5
    ADD  HL, SP
    LD   D, (HL)                ; D = steps
    INC  HL
    LD   E, (HL)                ; E = sdx
    INC  HL
    LD   A, (HL)                ; A = adx
    LD   HL, 3
    ADD  HL, SP                 ; HL = &err_x
    ADD  A, (HL)                ; err_x += adx
    JP   C, .sub_x
    CP   D
    JP   C, .no_x
.sub_x:
    SUB  D
    LD   (HL), A
    LD   A, C
    ADD  A, E                   ; cx += sdx
    LD   C, A
    JP   .do_y
.no_x:
    LD   (HL), A

.do_y:
    LD   HL, 8
    ADD  HL, SP
    LD   E, (HL)                ; E = sdy
    INC  HL
    LD   A, (HL)                ; A = ady
    LD   HL, 4
    ADD  HL, SP                 ; HL = &err_y
    ADD  A, (HL)                ; err_y += ady
    JP   C, .sub_y
    CP   D                      ; D still holds steps
    JP   C, .no_y
.sub_y:
    SUB  D
    LD   (HL), A
    LD   A, B
    ADD  A, E                   ; cy += sdy
    LD   B, A
    JP   .diag
.no_y:
    LD   (HL), A

.diag:
    POP  DE                     ; D = old_y, E = old_x (back to base offsets)
    LD   A, C
    CP   E
    JP   Z, .chk_tgt
    LD   A, B
    CP   D
    JP   Z, .chk_tgt
    PUSH BC
    LD   B, D                   ; check (old_y, cx)
    CALL _los_is_transparent
    POP  BC
    JP   C, .chk_tgt
    PUSH BC
    LD   C, E                   ; check (cy, old_x)
    CALL _los_is_transparent
    POP  BC
    JP   NC, .blocked

.chk_tgt:
    LD   HL, 8
    ADD  HL, SP
    LD   A, C
    CP   (HL)                   ; cx == x1?
    JP   NZ, .chk_tile
    INC  HL
    LD   A, B
    CP   (HL)                   ; cy == y1?
    JP   Z, .clear

.chk_tile:
    CALL _los_is_transparent
    JP   NC, .blocked
    LD   HL, 0
    ADD  HL, SP
    DEC  (HL)                   ; rem_steps--
    JP   NZ, .step_lp

.clear:
    SCF
    JP   .exit
.blocked:
    OR   A
.exit:
    POP  HL
    POP  HL
    POP  HL
    POP  HL
    POP  DE
    POP  BC
    RET

_los_is_transparent:
    CALL map_get_tile
    JP   C, .op
    AND  TILE_TYPE_MASK
    RRCA
    RRCA
    RRCA
    RRCA
    PUSH BC
    LD   C, 0x81                ; bits 0 (FLOOR), 7 (DOOR_OPEN)
    CP   8
    JP   C, .lo
    LD   C, 0x4E                ; bits 9 (STAIRS_DN), 10 (STAIRS_UP), 11 (RUBBLE), 14 (TRAP)
.lo:
    AND  7
    INC  A
    LD   B, A
    LD   A, C
.sh:
    RRCA
    DEC  B
    JP   NZ, .sh                ; preserves CF from RRCA
    POP  BC
    RET
.op:
    OR   A
    RET

; ------------------------------------------------------------
; los_update_visibility — Update FLAG_VISITED around player & lit rooms
; Uses bss_scratch + 0..5.
; ------------------------------------------------------------
los_update_visibility:
    LD   A, (zp_eff_blind)
    OR   A
    JP   NZ, .no_cache
    LD   A, (abi_player_dlvl)
    OR   A
    JP   NZ, .in_dng
.no_cache:
    LD   A, 0xFF
    LD   (vis_cached_room_idx), A
    RET

.in_dng:
    ; Effective radius C (0..4): 0 if light equipped and burnt out
    LD   A, (inv_item_id + EQUIP_LIGHT)
    INC  A                      ; FI_EMPTY (0xFF)?
    JP   Z, .rc
    LD   A, (inv_p1 + EQUIP_LIGHT)
    OR   A
    JP   Z, .rok                ; burnt out -> C = 0
.rc:
    LD   A, (abi_light_rad)
    CP   5
    JP   C, .rok
    LD   A, 4
.rok:
    LD   C, A

    ; Phase A: Mark Chebyshev box [px-rad..px+rad] x [py-rad..py+rad] as FLAG_VISITED
    LD   HL, (abi_player_x)     ; L=px, H=py
    LD   B, L
    LD   D, H
    LD   E, C
    LD   HL, bss_scratch
    LD   A, MAP_COLS - 1
    CALL _los_clamp_to_hl
    LD   B, D
    LD   A, MAP_ROWS - 1
    CALL _los_clamp_to_hl

    LD   A, (bss_scratch + 2)
    LD   D, A                   ; cur_y = y0
.dy_lp:
    LD   A, (bss_scratch + 0)
    LD   E, A
.dx_lp:
    LD   B, D
    LD   C, E
    CALL _los_mark_visited
    LD   A, (bss_scratch + 1)
    CP   E
    JP   Z, .nx_dy
    INC  E
    JP   .dx_lp
.nx_dy:
    LD   A, (bss_scratch + 3)
    CP   D
    JP   Z, .phase_b
    INC  D
    JP   .dy_lp

.phase_b:
    LD   HL, (abi_player_x)     ; L=px, H=py
    LD   C, L
    LD   B, H
    CALL map_get_tile           ; B=py, C=px
    JP   C, .no_rm
    AND  FLAG_LIT
    JP   Z, .no_rm

    LD   A, (vis_cached_room_idx)
    LD   HL, room_count
    CP   (HL)
    JP   NC, .scan_rms
    CALL _los_in_room_a
    RET  C

.scan_rms:
    LD   A, (room_count)
    OR   A
    JP   Z, .no_rm
    LD   B, A
    LD   C, 0
.rm_lp:
    LD   A, C
    CALL _los_in_room_a
    JP   C, .reveal_c
    INC  C
    DEC  B
    JP   NZ, .rm_lp
.no_rm:
    JP   .no_cache

.reveal_c:
    LD   A, C
    LD   (vis_cached_room_idx), A
    LD   HL, (bss_scratch + 2)  ; L=y0, H=y1
    EX   DE, HL                 ; E=y0, D=y1
    LD   HL, (bss_scratch + 0)  ; L=x0, H=x1
    LD   B, E
.ry_lp:
    LD   C, L
.rx_lp:
    CALL _los_mark_visited
    JP   Z, .rx_nx
    LD   (vis_room_revealed), A ; non-zero (tile | FLAG_VISITED)
.rx_nx:
    LD   A, C
    CP   H
    JP   Z, .ry_nx
    INC  C
    JP   .rx_lp
.ry_nx:
    LD   A, B
    CP   D
    RET  Z
    INC  B
    JP   .ry_lp

_los_mark_visited:
    CALL map_get_tile
    JP   C, .alr
    PUSH AF
    AND  FLAG_VISITED
    JP   NZ, .pop_alr
    POP  AF
    OR   FLAG_VISITED
    JP   map_set_tile           ; preserves AF: A!=0 & Z=0 because FLAG_VISITED!=0
.pop_alr:
    POP  AF
.alr:
    XOR  A
    RET

; Check room A lit & player inside [rx..rx+rw) x [ry..ry+rh); on match clamp [rx-1..rx+rw] x [ry-1..ry+rh] -> bss_scratch+0..3.
; Preserves BC.
_los_in_room_a:
    LD   E, A
    LD   D, 0
    LD   HL, room_lit
    ADD  HL, DE
    LD   A, (HL)
    OR   A
    RET  Z                      ; unlit room -> fast exit CF=0

    PUSH BC
    LD   HL, room_x
    ADD  HL, DE
    LD   DE, MAX_ROOMS
    LD   B, (HL)                ; rx
    ADD  HL, DE
    LD   C, (HL)                ; ry
    ADD  HL, DE                 ; HL = &room_w[i]
    LD   A, (abi_player_x)
    SUB  B
    JP   C, .no
    CP   (HL)                   ; x - rx < rw?
    JP   NC, .no
    ADD  HL, DE                 ; HL = &room_h[i]
    LD   A, (abi_player_y)
    SUB  C
    JP   C, .no
    CP   (HL)                   ; y - ry < rh?
    JP   NC, .no

    LD   A, (HL)                ; rh
    PUSH AF
    CALL sub_hl_de              ; HL = &room_w[i], preserves BC, DE
    LD   E, (HL)                ; rw
    POP  AF
    LD   D, A                   ; preserve rh across clamp
    PUSH BC                     ; save C = ry
    LD   C, 1
    LD   HL, bss_scratch
    LD   A, MAP_COLS - 1
    CALL _los_clamp_to_hl
    POP  BC                     ; C = ry
    LD   E, D                   ; rh
    LD   B, C                   ; ry
    LD   C, 1
    LD   A, MAP_ROWS - 1
    CALL _los_clamp_to_hl
    POP  BC
    SCF
    RET
.no:
    POP  BC
    OR   A
    RET

; [B - C .. B + E] clamped to [0 .. A] -> store lo, hi at (HL), advance HL+=2. Preserves DE, C.
_los_clamp_to_hl:
    PUSH DE
    LD   D, A
    LD   A, B
    SUB  C
    JP   NC, .lo
    XOR  A
.lo:
    LD   (HL), A
    INC  HL
    LD   A, B
    ADD  A, E
    JP   C, .hc
    CP   D
    JP   C, .ho
.hc:
    LD   A, D
.ho:
    LD   (HL), A
    INC  HL
    POP  DE
    RET

    ENDIF
