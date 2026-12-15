#importonce
// input_tables.s — shared base PETSCII-to-command mapping entries

.macro EmitBasePetsciiKeyMap() {
    // Vi-keys (movement)
    .byte $4b   // K — north
    .byte $4a   // J — south
    .byte $48   // H — west
    .byte $4c   // L — east
    .byte $59   // Y — northwest
    .byte $55   // U — northeast
    .byte $42   // B — southwest
    .byte $4e   // N — southeast
    // Cursor keys
    .byte $91   // Cursor up — north
    .byte $11   // Cursor down — south
    .byte $9d   // Cursor left — west
    .byte $1d   // Cursor right — east
    // Top-row number keys (numeric movement fallback)
    .byte $38   // 8 — north
    .byte $32   // 2 — south
    .byte $34   // 4 — west
    .byte $36   // 6 — east
    .byte $37   // 7 — northwest
    .byte $39   // 9 — northeast
    .byte $31   // 1 — southwest
    .byte $33   // 3 — southeast
    .byte $35   // 5 — rest
    // Game commands
    .byte $3e   // > — stairs down
    .byte $3c   // < — stairs up
    .byte $2e   // . — run prefix
    .byte $53   // S — search
    .byte $4f   // O — open
    .byte $43   // C — close
    .byte $47   // G — pick up
    .byte $2c   // , — pick up (alt)
    .byte $44   // D — drop
    .byte $49   // I — inventory
    .byte $45   // E — equipment / eat
    .byte $57   // W — wear/wield
    .byte $54   // T — take off
    .byte $51   // Q — quaff
    .byte $52   // R — read scroll
    .byte $41   // A — aim wand
    .byte $5a   // Z — use staff
    .byte $4d   // M — cast spell
    .byte $50   // P — pray
    .byte $3f   // ? — help
    // Special
    .byte $58   // X — look / examine
    .byte $46   // F — gain spell from book
    .byte $66   // f — gain spell from book (C64 lowercase PETSCII)
    // Shifted keys
    .byte $c3   // SHIFT+C — character info
    .byte $d1   // SHIFT+Q — quit
    .byte $c5   // SHIFT+E — eat
    .byte $d3   // SHIFT+S — quick-save (save and keep playing)
    .byte $18   // CTRL+X — save and quit
    .byte $c6   // SHIFT+F — fire ranged weapon
    .byte $d4   // SHIFT+T — throw item
    .byte $d2   // SHIFT+R — refuel lamp
    .byte $c4   // SHIFT+D — disarm trap
    .byte $02   // CTRL+B — bash
    .byte $04   // CTRL+D — jam door with spike (CTRL+J is the down-arrow key on Apple IIe)
    .byte $10   // CTRL+P — message history
    .byte $12   // CTRL+R — rest until recovered
    .byte $23   // # — toggle search mode
    .byte $2b   // + — tunnel
    .byte $2f   // / — identify a symbol
    .byte $17   // CTRL+W — wizard mode
    .byte $d8   // SHIFT+X — exchange primary and secondary weapons
    .byte $56   // v — version / system info
    .byte $d6   // SHIFT+V — version / system info
    .byte $30   // 0 — numeric repeat count prefix
    // Shifted vi-keys (running)
    .byte $cb   // SHIFT+K — run north
    .byte $ca   // SHIFT+J — run south
    .byte $c8   // SHIFT+H — run west
    .byte $cc   // SHIFT+L — run east
    .byte $d9   // SHIFT+Y — run northwest
    .byte $d5   // SHIFT+U — run northeast
    .byte $c2   // SHIFT+B — run southwest
    .byte $ce   // SHIFT+N — run southeast
}

.macro EmitBaseCommandKeyMap() {
    .byte CMD_MOVE_N, CMD_MOVE_S, CMD_MOVE_W, CMD_MOVE_E
    .byte CMD_MOVE_NW, CMD_MOVE_NE, CMD_MOVE_SW, CMD_MOVE_SE
    .byte CMD_MOVE_N, CMD_MOVE_S, CMD_MOVE_W, CMD_MOVE_E
    .byte CMD_MOVE_N, CMD_MOVE_S, CMD_MOVE_W, CMD_MOVE_E
    .byte CMD_MOVE_NW, CMD_MOVE_NE, CMD_MOVE_SW, CMD_MOVE_SE
    .byte CMD_REST
    .byte CMD_STAIRS_DN, CMD_STAIRS_UP, CMD_RUN, CMD_SEARCH
    .byte CMD_OPEN, CMD_CLOSE, CMD_PICKUP, CMD_PICKUP
    .byte CMD_DROP, CMD_INVENTORY, CMD_EQUIPMENT, CMD_WEAR
    .byte CMD_TAKEOFF, CMD_QUAFF, CMD_READ, CMD_AIM
    .byte CMD_USE, CMD_CAST, CMD_PRAY, CMD_HELP
    .byte CMD_LOOK, CMD_GAIN, CMD_GAIN
    .byte CMD_CHAR_INFO, CMD_QUIT, CMD_EAT, CMD_QUICKSAVE, CMD_SAVE
    .byte CMD_FIRE, CMD_THROW, CMD_REFUEL, CMD_DISARM, CMD_BASH
    .byte CMD_JAM, CMD_MSG_HISTORY
    .byte CMD_AUTOREST, CMD_SEARCH_MODE
    .byte CMD_TUNNEL, CMD_RECALL, CMD_WIZARD, CMD_EXCHANGE
    .byte CMD_VERSION, CMD_VERSION, CMD_REPEAT
    .byte CMD_RUN_N, CMD_RUN_S, CMD_RUN_W, CMD_RUN_E
    .byte CMD_RUN_NW, CMD_RUN_NE, CMD_RUN_SW, CMD_RUN_SE
}
