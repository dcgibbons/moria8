#importonce
// legal_stream.s — LegalOverlay stream reading Flash Bank 0 LICENSE / SOURCE-OFFER.

legal_stream_open:
    lda #0
    sta legal_cart_page_off
    sta legal_cart_index
    sta legal_opened
    sta legal_eof
    lda legal_document
    bne !offer+
    lda #>VIC_LICENSE_BASE
    sta legal_doc_base_hi
    lda #2                          // <= 512 B (2 pages)
    sta legal_doc_max_pages
    clc
    rts
!offer:
    lda #>VIC_SRCOFFER_BASE
    sta legal_doc_base_hi
    lda #3                          // <= 768 B (3 pages)
    sta legal_doc_max_pages
    clc
    rts

legal_stream_read:
    lda legal_cart_index
    bne !buffered+
    lda legal_cart_page_off
    cmp legal_doc_max_pages
    bcs !error+
    clc
    adc legal_doc_base_hi
    jsr vic_legal_fill_page
    inc legal_cart_page_off
!buffered:
    ldx legal_cart_index
    lda legal_input_cache,x
    inc legal_cart_index
    tax
    bne !read+
    lda #$40
    sta legal_eof
    sec
    rts
!read:
    clc
    rts
!error:
    sec
    rts

legal_stream_pause:
legal_stream_close:
    rts

legal_doc_base_hi:   .byte 0
legal_doc_max_pages: .byte 0
legal_cart_page_off: .byte 0
legal_cart_index:    .byte 0
