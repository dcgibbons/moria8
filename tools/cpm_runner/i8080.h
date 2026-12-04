#ifndef CPM_RUNNER_I8080_H
#define CPM_RUNNER_I8080_H

#include "vm.h"

void i8080_init_tables(void);
CpmStatus i8080_run(CpmVm *vm, uint64_t max_steps);

#endif
