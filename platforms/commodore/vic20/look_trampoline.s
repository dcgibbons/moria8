#importonce
// look_trampoline.s — VIC-20 LOOK modal overlay dispatch.

tramp_do_look:
    lda #OVL_MODAL_MISC
    jsr overlay_load_no_kernal
    jsr do_look
    jmp tramp_sr_epilogue
