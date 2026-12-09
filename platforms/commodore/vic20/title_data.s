// title_data.s — VIC-20 40-column title screen art stream (packed into Flash Bank 0 $B000)
//
// Format matches core/6502/title_data.s: [row, col, color, screen_codes..., $00]
// Terminated by $FF end-of-data marker. Fits 24-row screen cleanly (rows 1..19).

#define VIC20
.pc = $2000 "Title Art"
.encoding "screencode_mixed"

#import "../../../build/version_strings.inc"

.const TITLE_BORDER_COL  = 1
.const TITLE_INNER_COL   = TITLE_BORDER_COL + 1
.const TITLE_INNER_WIDTH = 36
.const TITLE_VBAR        = $7c

.const TC_WHITE  = $01
.const TC_CYAN   = $03
.const TC_YELLOW = $07
.const TC_LGREY  = $0f

#if !VIC20_P3DCR
// Row 1: top border
.byte 1, 1, TC_LGREY
.byte $2b
.fill 36, $40
.byte $2b
.byte $00

// Row 2: empty with borders
.byte 2, 1, TC_LGREY
.byte TITLE_VBAR, $00
.byte 2, 38, TC_LGREY
.byte TITLE_VBAR, $00

// Row 3: MORIA block row 1
.byte 3, 1, TC_LGREY
.byte TITLE_VBAR, $00
.byte 3, 4, TC_WHITE
.byte $a0, $20, $20, $20, $a0
.byte $20, $20
.byte $a0, $a0, $a0
.byte $20, $20
.byte $a0, $a0, $a0, $a0
.byte $20, $20
.byte $a0, $a0, $a0
.byte $20, $20
.byte $20, $a0, $a0, $20
.byte $20, $20
.byte $a0, $a0, $a0
.byte $00
.byte 3, 38, TC_LGREY
.byte TITLE_VBAR, $00

// Row 4: MORIA block row 2
.byte 4, 1, TC_LGREY
.byte TITLE_VBAR, $00
.byte 4, 4, TC_WHITE
.byte $a0, $a0, $20, $a0, $a0
.byte $20, $20
.byte $a0, $20, $a0
.byte $20, $20
.byte $a0, $20, $20, $a0
.byte $20, $20
.byte $20, $a0, $20
.byte $20, $20
.byte $a0, $20, $20, $a0
.byte $20, $20
.byte $a0, $20, $a0
.byte $00
.byte 4, 38, TC_LGREY
.byte TITLE_VBAR, $00

// Row 5: MORIA block row 3
.byte 5, 1, TC_LGREY
.byte TITLE_VBAR, $00
.byte 5, 4, TC_WHITE
.byte $a0, $20, $a0, $20, $a0
.byte $20, $20
.byte $a0, $20, $a0
.byte $20, $20
.byte $a0, $a0, $a0, $a0
.byte $20, $20
.byte $20, $a0, $20
.byte $20, $20
.byte $a0, $a0, $a0, $a0
.byte $20, $20
.byte $a0, $a0, $a0
.byte $00
.byte 5, 38, TC_LGREY
.byte TITLE_VBAR, $00

// Row 6: MORIA block row 4
.byte 6, 1, TC_LGREY
.byte TITLE_VBAR, $00
.byte 6, 4, TC_WHITE
.byte $a0, $20, $20, $20, $a0
.byte $20, $20
.byte $a0, $20, $a0
.byte $20, $20
.byte $a0, $a0, $20, $20
.byte $20, $20
.byte $20, $a0, $20
.byte $20, $20
.byte $a0, $20, $20, $a0
.byte $20, $20
.byte $a0, $20, $a0
.byte $00
.byte 6, 38, TC_LGREY
.byte TITLE_VBAR, $00

// Row 7: MORIA block row 5
.byte 7, 1, TC_LGREY
.byte TITLE_VBAR, $00
.byte 7, 4, TC_WHITE
.byte $a0, $20, $20, $20, $a0
.byte $20, $20
.byte $a0, $a0, $a0
.byte $20, $20
.byte $a0, $20, $a0, $a0
.byte $20, $20
.byte $a0, $a0, $a0
.byte $20, $20
.byte $a0, $20, $20, $a0
.byte $20, $20
.byte $a0, $a0, $a0
.byte $00
.byte 7, 38, TC_LGREY
.byte TITLE_VBAR, $00

// Row 8: empty with borders
.byte 8, 1, TC_LGREY
.byte TITLE_VBAR, $00
.byte 8, 38, TC_LGREY
.byte TITLE_VBAR, $00

// Row 9: "The Dungeons of Moria"
.byte 9, 1, TC_LGREY
.byte TITLE_VBAR, $00
.byte 9, 10, TC_YELLOW
.text "The Dungeons of Moria"
.byte $00
.byte 9, 38, TC_LGREY
.byte TITLE_VBAR, $00

// Row 10: divider
.byte 10, 1, TC_LGREY
.byte $2b
.fill 36, $40
.byte $2b
.byte $00

// Row 11: empty with borders
.byte 11, 1, TC_LGREY
.byte TITLE_VBAR, $00
.byte 11, 38, TC_LGREY
.byte TITLE_VBAR, $00

// Row 12: Commodore VIC-20 Edition (24 chars -> col 2 + (36-24)/2 = 8)
.byte 12, 1, TC_LGREY
.byte TITLE_VBAR, $00
.byte 12, TITLE_INNER_COL + ((TITLE_INNER_WIDTH - 24) / 2), TC_CYAN
.text "Commodore VIC-20 Edition"
.byte $00
.byte 12, 38, TC_LGREY
.byte TITLE_VBAR, $00

// Row 13: version string (shares Cell Row 6 with Row 12 -> keep TC_CYAN)
.byte 13, 1, TC_LGREY
.byte TITLE_VBAR, $00
.byte 13, TITLE_INNER_COL + ((TITLE_INNER_WIDTH - TITLE_VERSION_LEN) / 2), TC_CYAN
:EmitTitleVersion()
.byte $00
.byte 13, 38, TC_LGREY
.byte TITLE_VBAR, $00

// Row 14: original author
.byte 14, 1, TC_LGREY
.byte TITLE_VBAR, $00
.byte 14, 5, TC_LGREY
.text "Based on Moria by R.A. Koeneke"
.byte $00
.byte 14, 38, TC_LGREY
.byte TITLE_VBAR, $00

// Row 15: port credit (27 chars -> col 2 + (36-27)/2 = 6)
.byte 15, 1, TC_LGREY
.byte TITLE_VBAR, $00
.byte 15, TITLE_INNER_COL + ((TITLE_INNER_WIDTH - 27) / 2), TC_LGREY
.text "VIC-20 port by Chad Gibbons"
.byte $00
.byte 15, 38, TC_LGREY
.byte TITLE_VBAR, $00

// Row 16: divider
.byte 16, 1, TC_LGREY
.byte $2b
.fill 36, $40
.byte $2b
.byte $00

// Rows 17-18: menu rows cleared for title_screen.s menu
.byte 17, 1, TC_LGREY
.byte TITLE_VBAR, $00
.byte 17, 38, TC_LGREY
.byte TITLE_VBAR, $00

.byte 18, 1, TC_LGREY
.byte TITLE_VBAR, $00
.byte 18, 38, TC_LGREY
.byte TITLE_VBAR, $00

// Row 19: bottom border
.byte 19, 1, TC_LGREY
.byte $2b
.fill 36, $40
.byte $2b
.byte $00

// End of title art stream
.byte $ff
#else
// VIC-20 Penultimate+3dcr: 24x24 native full-color title screen art stream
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
#endif
