/*
 * Strict Intel 8080 CPU Emulator Core for moria8 cpm_runner.
 *
 * Implements the 244 documented Intel 8080 instructions with accurate
 * 8080 flag semantics (F = (F & 0xD5) | 0x02, even parity P, addition-only
 * DAA, DAD CY-only, ANA AC = ((a | b) & 8) != 0) and hard-faults on all
 * 12 undocumented / Z80-only opcodes:
 *   0x08, 0x10, 0x18, 0x20, 0x28, 0x30, 0x38, 0xCB, 0xD9, 0xDD, 0xED, 0xFD.
 */

#include "i8080.h"
#include "bdos.h"

#include <stdio.h>

#define I8080_FLAG_C   0x01U
#define I8080_FLAG_1   0x02U
#define I8080_FLAG_P   0x04U
#define I8080_FLAG_AC  0x10U
#define I8080_FLAG_Z   0x40U
#define I8080_FLAG_S   0x80U
#define I8080_FLAG_MASK 0xD5U

static inline uint8_t norm_f(uint8_t f) {
    return (uint8_t)((f & I8080_FLAG_MASK) | I8080_FLAG_1);
}

static bool i8080_tables_initialized = false;
static uint8_t szp_table[256];

void i8080_init_tables(void) {
    if (i8080_tables_initialized) return;
    i8080_tables_initialized = true;
    for (int i = 0; i < 256; i++) {
        int bits = 0;
        for (int b = 0; b < 8; b++) {
            if (i & (1 << b)) bits++;
        }
        uint8_t f = I8080_FLAG_1;
        if (i == 0) f |= I8080_FLAG_Z;
        if (i & 0x80) f |= I8080_FLAG_S;
        if ((bits & 1) == 0) f |= I8080_FLAG_P;
        szp_table[i] = f;
    }
}

static inline uint8_t rd8(const CpmVm *vm, uint16_t a) {
    return vm->ram[a];
}

static inline void wr8(CpmVm *vm, uint16_t a, uint8_t v) {
    vm->ram[a] = v;
}

static inline uint16_t rd16(const CpmVm *vm, uint16_t a) {
    return (uint16_t)(vm->ram[a] | ((uint16_t)vm->ram[(uint16_t)(a + 1U)] << 8));
}

static inline void wr16(CpmVm *vm, uint16_t a, uint16_t v) {
    vm->ram[a] = (uint8_t)(v & 0xFFU);
    vm->ram[(uint16_t)(a + 1U)] = (uint8_t)((v >> 8) & 0xFFU);
}

static inline void push16(CpmVm *vm, uint16_t *sp, uint16_t v) {
    *sp = (uint16_t)(*sp - 1U);
    wr8(vm, *sp, (uint8_t)((v >> 8) & 0xFFU));
    *sp = (uint16_t)(*sp - 1U);
    wr8(vm, *sp, (uint8_t)(v & 0xFFU));
}

static inline uint16_t pop16(const CpmVm *vm, uint16_t *sp) {
    uint16_t lo = rd8(vm, *sp);
    *sp = (uint16_t)(*sp + 1U);
    uint16_t hi = rd8(vm, *sp);
    *sp = (uint16_t)(*sp + 1U);
    return (uint16_t)(lo | (hi << 8));
}

static inline uint8_t get_reg(const CpmVm *vm, uint8_t idx, uint8_t a, uint16_t bc, uint16_t de, uint16_t hl) {
    switch (idx & 7U) {
    case 0: return (uint8_t)(bc >> 8);
    case 1: return (uint8_t)(bc & 0xFFU);
    case 2: return (uint8_t)(de >> 8);
    case 3: return (uint8_t)(de & 0xFFU);
    case 4: return (uint8_t)(hl >> 8);
    case 5: return (uint8_t)(hl & 0xFFU);
    case 6: return rd8(vm, hl);
    default: return a;
    }
}

static inline void set_reg(CpmVm *vm, uint8_t idx, uint8_t val, uint8_t *a, uint16_t *bc, uint16_t *de, uint16_t *hl) {
    switch (idx & 7U) {
    case 0: *bc = (uint16_t)((*bc & 0x00FFU) | ((uint16_t)val << 8)); break;
    case 1: *bc = (uint16_t)((*bc & 0xFF00U) | val); break;
    case 2: *de = (uint16_t)((*de & 0x00FFU) | ((uint16_t)val << 8)); break;
    case 3: *de = (uint16_t)((*de & 0xFF00U) | val); break;
    case 4: *hl = (uint16_t)((*hl & 0x00FFU) | ((uint16_t)val << 8)); break;
    case 5: *hl = (uint16_t)((*hl & 0xFF00U) | val); break;
    case 6: wr8(vm, *hl, val); break;
    default: *a = val; break;
    }
}

static inline uint16_t get_rp(uint8_t rp, uint16_t bc, uint16_t de, uint16_t hl, uint16_t sp) {
    switch (rp & 3U) {
    case 0: return bc;
    case 1: return de;
    case 2: return hl;
    default: return sp;
    }
}

static inline void set_rp(uint8_t rp, uint16_t v, uint16_t *bc, uint16_t *de, uint16_t *hl, uint16_t *sp) {
    switch (rp & 3U) {
    case 0: *bc = v; break;
    case 1: *de = v; break;
    case 2: *hl = v; break;
    default: *sp = v; break;
    }
}

static inline bool cond_true(uint8_t cc, uint8_t f) {
    switch (cc & 7U) {
    case 0: return (f & I8080_FLAG_Z) == 0;  /* NZ */
    case 1: return (f & I8080_FLAG_Z) != 0;  /* Z  */
    case 2: return (f & I8080_FLAG_C) == 0;  /* NC */
    case 3: return (f & I8080_FLAG_C) != 0;  /* C  */
    case 4: return (f & I8080_FLAG_P) == 0;  /* PO */
    case 5: return (f & I8080_FLAG_P) != 0;  /* PE */
    case 6: return (f & I8080_FLAG_S) == 0;  /* P  */
    default: return (f & I8080_FLAG_S) != 0; /* M  */
    }
}

static inline void alu_exec(uint8_t op_group, uint8_t val, uint8_t *a, uint8_t *f) {
    uint8_t acc = *a;
    uint8_t cin = (*f & I8080_FLAG_C) ? 1U : 0U;
    switch (op_group & 7U) {
    case 0: /* ADD */
        cin = 0U;
        /* fall through */
    case 1: { /* ADC */
        uint16_t sum = (uint16_t)acc + (uint16_t)val + (uint16_t)cin;
        uint8_t ac = (((acc & 0x0FU) + (val & 0x0FU) + cin) > 0x0FU) ? I8080_FLAG_AC : 0U;
        uint8_t cy = (sum > 0xFFU) ? I8080_FLAG_C : 0U;
        *a = (uint8_t)(sum & 0xFFU);
        *f = szp_table[*a] | ac | cy;
        break;
    }
    case 2: /* SUB */
        cin = 0U;
        /* fall through */
    case 3: { /* SBB */
        int diff = (int)acc - (int)val - (int)cin;
        uint8_t ac = (((acc & 0x0FU) + ((~val) & 0x0FU) + (1U - cin)) > 0x0FU) ? I8080_FLAG_AC : 0U;
        uint8_t cy = (diff < 0) ? I8080_FLAG_C : 0U;
        *a = (uint8_t)(diff & 0xFF);
        *f = szp_table[*a] | ac | cy;
        break;
    }
    case 4: { /* ANA */
        uint8_t res = (uint8_t)(acc & val);
        uint8_t ac = (((acc | val) & 0x08U) != 0U) ? I8080_FLAG_AC : 0U;
        *a = res;
        *f = szp_table[res] | ac;
        break;
    }
    case 5: { /* XRA */
        uint8_t res = (uint8_t)(acc ^ val);
        *a = res;
        *f = szp_table[res];
        break;
    }
    case 6: { /* ORA */
        uint8_t res = (uint8_t)(acc | val);
        *a = res;
        *f = szp_table[res];
        break;
    }
    case 7: { /* CMP */
        int diff = (int)acc - (int)val;
        uint8_t ac = (((acc & 0x0FU) + ((~val) & 0x0FU) + 1U) > 0x0FU) ? I8080_FLAG_AC : 0U;
        uint8_t cy = (diff < 0) ? I8080_FLAG_C : 0U;
        *f = szp_table[(uint8_t)(diff & 0xFF)] | ac | cy;
        break;
    }
    }
}

static uint64_t i8080_exec_one(CpmVm *vm) {
    uint8_t A = (uint8_t)((vm->af >> 8) & 0xFFU);
    uint8_t F = norm_f((uint8_t)(vm->af & 0xFFU));
    uint16_t BC = (uint16_t)(vm->bc & 0xFFFFU);
    uint16_t DE = (uint16_t)(vm->de & 0xFFFFU);
    uint16_t HL = (uint16_t)(vm->hl & 0xFFFFU);
    uint16_t PC = (uint16_t)(vm->pc & 0xFFFFU);
    uint16_t SP = (uint16_t)(vm->sp & 0xFFFFU);

    if (PC == vm->bdos_entry) {
        if (bdos_call(vm)) {
            SP = (uint16_t)(vm->sp & 0xFFFFU);
            PC = pop16(vm, &SP);
            vm->pc = PC;
            vm->sp = SP;
        }
        vm->af = (vm->af & 0xFF00U) | norm_f((uint8_t)(vm->af & 0xFFU));
        vm->total_steps++;
        return 1;
    }

    if (PC >= vm->bios_base) {
        uint32_t max_bios = (vm->bios_base == 0xFF00U) ? 33U : 17U;
        uint32_t off = PC - vm->bios_base;
        if (off < max_bios * 3U && (off % 3U) == 0U) {
            if (bios_call(vm, (uint8_t)(off / 3U))) {
                SP = (uint16_t)(vm->sp & 0xFFFFU);
                PC = pop16(vm, &SP);
                vm->pc = PC;
                vm->sp = SP;
            }
            vm->af = (vm->af & 0xFF00U) | norm_f((uint8_t)(vm->af & 0xFFU));
            vm->total_steps++;
            return 1;
        }
    }

    uint16_t pc_before = PC;
    uint8_t op = rd8(vm, PC);
    PC = (uint16_t)(PC + 1U);

    /* Hard-trap all 12 undocumented / Z80-only opcodes */
    switch (op) {
    case 0x08:
    case 0x10:
    case 0x18:
    case 0x20:
    case 0x28:
    case 0x30:
    case 0x38:
    case 0xCB:
    case 0xD9:
    case 0xDD:
    case 0xED:
    case 0xFD:
        vm->pc = pc_before;
        vm->af = ((uint32_t)A << 8) | F;
        vm->bc = BC;
        vm->de = DE;
        vm->hl = HL;
        vm->sp = SP;
        vm->status = CPM_FAULT;
        vm->exit_code = 1;
        snprintf(vm->exit_reason, sizeof(vm->exit_reason),
                 "illegal_8080_op_0x%02X_at_0x%04X",
                 (unsigned)op, (unsigned)pc_before);
        return 0;
    default:
        break;
    }

    if (op == 0x76U) {
        /* HLT */
        PC = pc_before;
        vm->status = CPM_HALTED;
        vm->exit_code = 1;
        snprintf(vm->exit_reason, sizeof(vm->exit_reason), "halt");
    } else if (op >= 0x40U && op <= 0x7FU) {
        /* MOV dst, src */
        uint8_t v = get_reg(vm, op & 7U, A, BC, DE, HL);
        set_reg(vm, (op >> 3) & 7U, v, &A, &BC, &DE, &HL);
    } else if (op >= 0x80U && op <= 0xBFU) {
        /* ALU r/M */
        uint8_t v = get_reg(vm, op & 7U, A, BC, DE, HL);
        alu_exec((op >> 3) & 7U, v, &A, &F);
    } else {
        switch (op) {
        case 0x00: /* NOP */
            break;

        case 0x01: case 0x11: case 0x21: case 0x31: { /* LXI rp, d16 */
            uint16_t imm = rd16(vm, PC);
            PC = (uint16_t)(PC + 2U);
            set_rp((op >> 4) & 3U, imm, &BC, &DE, &HL, &SP);
            break;
        }

        case 0x02: wr8(vm, BC, A); break;          /* STAX B */
        case 0x12: wr8(vm, DE, A); break;          /* STAX D */
        case 0x0A: A = rd8(vm, BC); break;         /* LDAX B */
        case 0x1A: A = rd8(vm, DE); break;         /* LDAX D */

        case 0x22: { /* SHLD a16 */
            uint16_t adr = rd16(vm, PC);
            PC = (uint16_t)(PC + 2U);
            wr16(vm, adr, HL);
            break;
        }
        case 0x2A: { /* LHLD a16 */
            uint16_t adr = rd16(vm, PC);
            PC = (uint16_t)(PC + 2U);
            HL = rd16(vm, adr);
            break;
        }
        case 0x32: { /* STA a16 */
            uint16_t adr = rd16(vm, PC);
            PC = (uint16_t)(PC + 2U);
            wr8(vm, adr, A);
            break;
        }
        case 0x3A: { /* LDA a16 */
            uint16_t adr = rd16(vm, PC);
            PC = (uint16_t)(PC + 2U);
            A = rd8(vm, adr);
            break;
        }

        case 0x03: case 0x13: case 0x23: case 0x33: { /* INX rp */
            uint8_t rp = (op >> 4) & 3U;
            set_rp(rp, (uint16_t)(get_rp(rp, BC, DE, HL, SP) + 1U), &BC, &DE, &HL, &SP);
            break;
        }
        case 0x0B: case 0x1B: case 0x2B: case 0x3B: { /* DCX rp */
            uint8_t rp = (op >> 4) & 3U;
            set_rp(rp, (uint16_t)(get_rp(rp, BC, DE, HL, SP) - 1U), &BC, &DE, &HL, &SP);
            break;
        }
        case 0x09: case 0x19: case 0x29: case 0x39: { /* DAD rp */
            uint32_t rhs = get_rp((op >> 4) & 3U, BC, DE, HL, SP);
            uint32_t sum = (uint32_t)HL + rhs;
            HL = (uint16_t)(sum & 0xFFFFU);
            F = (uint8_t)((F & ~I8080_FLAG_C) | ((sum > 0xFFFFU) ? I8080_FLAG_C : 0U));
            break;
        }

        case 0x04: case 0x0C: case 0x14: case 0x1C:
        case 0x24: case 0x2C: case 0x34: case 0x3C: { /* INR dst */
            uint8_t reg = (op >> 3) & 7U;
            uint8_t old = get_reg(vm, reg, A, BC, DE, HL);
            uint8_t res = (uint8_t)(old + 1U);
            set_reg(vm, reg, res, &A, &BC, &DE, &HL);
            F = (uint8_t)((F & I8080_FLAG_C) | szp_table[res] |
                          (((old & 0x0FU) == 0x0FU) ? I8080_FLAG_AC : 0U));
            break;
        }

        case 0x05: case 0x0D: case 0x15: case 0x1D:
        case 0x25: case 0x2D: case 0x35: case 0x3D: { /* DCR dst */
            uint8_t reg = (op >> 3) & 7U;
            uint8_t old = get_reg(vm, reg, A, BC, DE, HL);
            uint8_t res = (uint8_t)(old - 1U);
            set_reg(vm, reg, res, &A, &BC, &DE, &HL);
            F = (uint8_t)((F & I8080_FLAG_C) | szp_table[res] |
                          (((old & 0x0FU) != 0x00U) ? I8080_FLAG_AC : 0U));
            break;
        }

        case 0x06: case 0x0E: case 0x16: case 0x1E:
        case 0x26: case 0x2E: case 0x36: case 0x3E: { /* MVI dst, d8 */
            uint8_t imm = rd8(vm, PC);
            PC = (uint16_t)(PC + 1U);
            set_reg(vm, (op >> 3) & 7U, imm, &A, &BC, &DE, &HL);
            break;
        }

        case 0x07: { /* RLC */
            uint8_t cy = (A >> 7) & 1U;
            A = (uint8_t)((A << 1) | cy);
            F = (uint8_t)((F & ~I8080_FLAG_C) | cy);
            break;
        }
        case 0x0F: { /* RRC */
            uint8_t cy = A & 1U;
            A = (uint8_t)((A >> 1) | (cy << 7));
            F = (uint8_t)((F & ~I8080_FLAG_C) | cy);
            break;
        }
        case 0x17: { /* RAL */
            uint8_t old_c = F & 1U;
            uint8_t new_c = (A >> 7) & 1U;
            A = (uint8_t)((A << 1) | old_c);
            F = (uint8_t)((F & ~I8080_FLAG_C) | new_c);
            break;
        }
        case 0x1F: { /* RAR */
            uint8_t old_c = F & 1U;
            uint8_t new_c = A & 1U;
            A = (uint8_t)((A >> 1) | (old_c << 7));
            F = (uint8_t)((F & ~I8080_FLAG_C) | new_c);
            break;
        }

        case 0x27: { /* DAA (Intel 8080 addition-only BCD adjust) */
            uint8_t add = 0U;
            uint8_t c = (F & I8080_FLAG_C) ? 1U : 0U;
            uint8_t ac = (F & I8080_FLAG_AC) ? 1U : 0U;
            if ((A & 0x0FU) > 9U || ac) {
                add |= 0x06U;
            }
            if ((A >> 4) > 9U || c || ((A >> 4) >= 9U && (A & 0x0FU) > 9U)) {
                add |= 0x60U;
                c = 1U;
            }
            uint16_t sum = (uint16_t)A + (uint16_t)add;
            uint8_t new_ac = (((A & 0x0FU) + (add & 0x0FU)) > 0x0FU) ? I8080_FLAG_AC : 0U;
            A = (uint8_t)(sum & 0xFFU);
            F = szp_table[A] | new_ac | (c ? I8080_FLAG_C : 0U);
            break;
        }

        case 0x2F: /* CMA */
            A = (uint8_t)(~A);
            break;
        case 0x37: /* STC */
            F |= I8080_FLAG_C;
            break;
        case 0x3F: /* CMC */
            F ^= I8080_FLAG_C;
            break;

        case 0xC0: case 0xC8: case 0xD0: case 0xD8:
        case 0xE0: case 0xE8: case 0xF0: case 0xF8: /* Rcc */
            if (cond_true((op >> 3) & 7U, F)) {
                PC = pop16(vm, &SP);
            }
            break;
        case 0xC9: /* RET */
            PC = pop16(vm, &SP);
            break;

        case 0xC1: BC = pop16(vm, &SP); break;         /* POP B */
        case 0xD1: DE = pop16(vm, &SP); break;         /* POP D */
        case 0xE1: HL = pop16(vm, &SP); break;         /* POP H */
        case 0xF1: {                                   /* POP PSW */
            uint16_t psw = pop16(vm, &SP);
            A = (uint8_t)((psw >> 8) & 0xFFU);
            F = norm_f((uint8_t)(psw & 0xFFU));
            break;
        }

        case 0xC5: push16(vm, &SP, BC); break;         /* PUSH B */
        case 0xD5: push16(vm, &SP, DE); break;         /* PUSH D */
        case 0xE5: push16(vm, &SP, HL); break;         /* PUSH H */
        case 0xF5: push16(vm, &SP, (uint16_t)(((uint16_t)A << 8) | norm_f(F))); break; /* PUSH PSW */

        case 0xC2: case 0xCA: case 0xD2: case 0xDA:
        case 0xE2: case 0xEA: case 0xF2: case 0xFA: { /* Jcc a16 */
            uint16_t adr = rd16(vm, PC);
            PC = cond_true((op >> 3) & 7U, F) ? adr : (uint16_t)(PC + 2U);
            break;
        }
        case 0xC3: /* JMP a16 */
            PC = rd16(vm, PC);
            break;

        case 0xC4: case 0xCC: case 0xD4: case 0xDC:
        case 0xE4: case 0xEC: case 0xF4: case 0xFC: { /* Ccc a16 */
            uint16_t adr = rd16(vm, PC);
            PC = (uint16_t)(PC + 2U);
            if (cond_true((op >> 3) & 7U, F)) {
                push16(vm, &SP, PC);
                PC = adr;
            }
            break;
        }
        case 0xCD: { /* CALL a16 */
            uint16_t adr = rd16(vm, PC);
            PC = (uint16_t)(PC + 2U);
            push16(vm, &SP, PC);
            PC = adr;
            break;
        }

        case 0xC6: case 0xCE: case 0xD6: case 0xDE:
        case 0xE6: case 0xEE: case 0xF6: case 0xFE: { /* Immediate ALU */
            uint8_t imm = rd8(vm, PC);
            PC = (uint16_t)(PC + 1U);
            alu_exec((op >> 3) & 7U, imm, &A, &F);
            break;
        }

        case 0xC7: case 0xCF: case 0xD7: case 0xDF:
        case 0xE7: case 0xEF: case 0xF7: case 0xFF: /* RST n */
            push16(vm, &SP, PC);
            PC = (uint16_t)(op & 0x38U);
            break;

        case 0xD3: /* OUT d8 */
        case 0xDB: /* IN d8 */
            PC = (uint16_t)(PC + 1U);
            if (op == 0xDBU) {
                A = 0U;
            }
            break;

        case 0xE3: { /* XTHL */
            uint16_t top = rd16(vm, SP);
            wr16(vm, SP, HL);
            HL = top;
            break;
        }
        case 0xE9: /* PCHL */
            PC = HL;
            break;
        case 0xEB: { /* XCHG */
            uint16_t tmp = DE;
            DE = HL;
            HL = tmp;
            break;
        }
        case 0xF3: /* DI */
            vm->iff = 0U;
            break;
        case 0xFB: /* EI */
            vm->iff = 3U;
            break;
        case 0xF9: /* SPHL */
            SP = HL;
            break;
        }
    }

    vm->af = ((uint32_t)A << 8) | norm_f(F);
    vm->bc = BC;
    vm->de = DE;
    vm->hl = HL;
    vm->pc = PC;
    vm->sp = SP;
    vm->total_steps++;
    return 1;
}

CpmStatus i8080_run(CpmVm *vm, uint64_t max_steps) {
    uint64_t ran = 0;
    i8080_init_tables();
    vm->af = (vm->af & 0xFF00U) | norm_f((uint8_t)(vm->af & 0xFFU));
    while (vm->status == CPM_RUNNING) {
        if (vm->stop_flag && *vm->stop_flag) {
            vm->status = CPM_EXITED;
            vm->exit_code = 130;
            snprintf(vm->exit_reason, sizeof(vm->exit_reason), "signal");
            break;
        }
        if (max_steps > 0 && ran >= max_steps) {
            vm->status = CPM_STEP_LIMIT;
            break;
        }
        if (ran > 0 && vm->num_breakpoints > 0) {
            size_t bi;
            for (bi = 0; bi < vm->num_breakpoints; bi++) {
                if (vm->pc == vm->breakpoints[bi]) {
                    vm->status = CPM_BREAKPOINT;
                    return vm->status;
                }
            }
        }
        ran += i8080_exec_one(vm);
    }
    return vm->status;
}
