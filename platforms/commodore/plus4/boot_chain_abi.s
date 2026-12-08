#importonce
// boot_chain_abi.s — Shared Plus/4 boot-chain handoff ABI between
// platforms/commodore/plus4/boot.s and platforms/commodore/common/disk_reset_boot.s.
// Fixed header immediately after the 3-byte `jmp chain_entry` at $0600 so
// code edits inside chain_stub can never shift the handoff addresses.
.const PLUS4_CHAIN_STUB_ADDR   = $0600
.const PLUS4_CHAIN_MAGIC_ADDR  = $0603   // 6 bytes: "MORIA4" ($4d,$4f,$52,$49,$41,$34)
.const PLUS4_CHAIN_MAGIC_LEN   = 6
.const PLUS4_CHAIN_DEVICE_ADDR = $0609   // 1 byte: actual MORIA4 load device
