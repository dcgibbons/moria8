#importonce
// mmu_macros.s — VIC-20 UltiMem map, AuxData, HuffData, and Recall access macros.
// MAP_BASE ($A000-$AEFF) and VicAuxData ($AF00-$BFFF) share SRAM Bank 20.
// VicHuffData resides in SRAM Bank 21 ($A000-$BFFF).

.macro MapRead_ptr0_y() {
    jsr mmu_safe_map_read_ptr0
}

.macro MapWrite_ptr0_y() {
    jsr mmu_safe_map_write_ptr0
}

.macro MapRead_ptr1_y() {
    jsr mmu_safe_map_read_ptr1
}

.macro MapWrite_ptr1_y() {
    jsr mmu_safe_map_write_ptr1
}

.macro ItemNameRead_ptr0_y() {
    jsr mmu_safe_aux_read_ptr0
}

.macro HuffRead_ptr0_y() {
    jsr mmu_safe_huff_read_ptr0
}

.macro SpellTblRead_ptr0_y() {
    jsr mmu_safe_map_read_ptr0
}

.macro AuxReadX(label) {
    jsr vic_aux_read_x_inline
    .word label
}

.macro AuxReadY(label) {
    jsr vic_aux_read_y_inline
    .word label
}

.macro AuxWriteX(label) {
    jsr vic_aux_write_x_inline
    .word label
}

.macro AuxWriteY(label) {
    jsr vic_aux_write_y_inline
    .word label
}

.macro SaveByteRead_ptr0_y() {
    jsr vic_save_byte_read_ptr0
}

.macro SaveByteWrite_ptr0_y() {
    jsr vic_save_byte_write_ptr0
}

#import "../../shared/mmu_core_macros.s"
