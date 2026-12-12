// title_data.s — VIC-20 24x24 native full-color title screen art stream
//
// Format matches core/6502/title_data.s: [row, col, color, screen_codes..., $00]
// Terminated by $FF end-of-data marker. Fits 24-row screen cleanly (rows 1..21).

#define VIC20
.pc = $2000 "Title Art"
.encoding "screencode_mixed"

#import "../../../build/version_strings.inc"

.const TC_WHITE  = $01
.const TC_CYAN   = $03
.const TC_YELLOW = $07

// VIC-20: 24x24 native full-color title screen art stream
// Row 1: top divider (24 cols)
.byte 1, 0, TC_CYAN
.fill 24, $40
.byte $00

// Rows 2-6: MORIA8 PETSCII half-block logo (22 cols wide, centered at col 1)
// M(3) + sp(1) + O(3) + sp(1) + R(3) + sp(1) + I(2) + sp(1) + A(3) + sp(1) + 8(3) = 22
.byte 2, 1, TC_WHITE
.byte $a0, $62, $a0, $20
.byte $fe, $a0, $fc, $20
.byte $a0, $a0, $fc, $20
.byte $a0, $a0, $20
.byte $6c, $a0, $7b, $20
.byte $fe, $a0, $fc
.byte $00

.byte 3, 1, TC_WHITE
.byte $61, $a0, $e1, $20
.byte $61, $20, $e1, $20
.byte $61, $20, $e1, $20
.byte $e1, $61, $20
.byte $61, $20, $e1, $20
.byte $61, $20, $e1
.byte $00

.byte 4, 1, TC_WHITE
.byte $61, $20, $e1, $20
.byte $61, $20, $e1, $20
.byte $a0, $a0, $ec, $20
.byte $e1, $61, $20
.byte $a0, $a0, $a0, $20
.byte $e1, $a0, $61
.byte $00

.byte 5, 1, TC_WHITE
.byte $61, $20, $e1, $20
.byte $61, $20, $e1, $20
.byte $61, $7c, $7b, $20
.byte $e1, $61, $20
.byte $61, $20, $e1, $20
.byte $61, $20, $e1
.byte $00

.byte 6, 1, TC_WHITE
.byte $61, $20, $e1, $20
.byte $fb, $a0, $ec, $20
.byte $61, $20, $e1, $20
.byte $a0, $a0, $20
.byte $61, $20, $e1, $20
.byte $fb, $a0, $ec
.byte $00

// Row 8: "The Dungeons of Moria" (21 chars -> col 1)
.byte 8, 1, TC_YELLOW
.text "The Dungeons of Moria"
.byte $00

// Row 9: middle divider (24 cols)
.byte 9, 0, TC_CYAN
.fill 24, $40
.byte $00

// Row 10: "Commodore VIC-20 Edition" (24 chars -> col 0)
.byte 10, 0, TC_CYAN
.text "Commodore VIC-20 Edition"
.byte $00

// Row 11: version string centered in 24 cols
.byte 11, (24 - TITLE_VERSION_LEN) / 2, TC_CYAN
:EmitTitleVersion()
.byte $00

// Rows 12-15: credits centered in 24 cols
.byte 12, (24 - 14) / 2, TC_WHITE
.text "Based on Moria"
.byte $00

.byte 13, (24 - 15) / 2, TC_WHITE
.text "by R.A. Koeneke"
.byte $00

.byte 14, (24 - 14) / 2, TC_WHITE
.text "VIC-20 port by"
.byte $00

.byte 15, (24 - 12) / 2, TC_WHITE
.text "Chad Gibbons"
.byte $00

// Row 16: bottom divider above menu (24 cols)
.byte 16, 0, TC_CYAN
.fill 24, $40
.byte $00

// Row 21: footer divider below menu (24 cols)
.byte 21, 0, TC_CYAN
.fill 24, $40
.byte $00

// End of title art stream
.byte $ff
