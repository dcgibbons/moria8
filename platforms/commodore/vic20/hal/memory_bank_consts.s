#importonce
// VIC-20 UltiMem memory-bank policy constants.

.const hal_memory_has_cpu_port     = 0
.const hal_memory_cpu_port         = $00
.const hal_memory_bank_all_ram     = $ff
.const hal_memory_bank_all_rom     = $7f
.const hal_memory_bank_no_basic    = $7f
.const hal_memory_bank_no_kernal   = $ff
.const hal_memory_bank_no_roms     = $ff
.const hal_huffman_lock_irq_during_decode = 0
.const hal_huffman_print_uses_cached_msg  = 0
.const hal_memory_map_row_helper_enabled  = 0

.const hal_memory_vic_bank_select = $9ff2
.const hal_memory_vic_bank0_mask  = %11111111
