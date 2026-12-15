#ifndef C_BATTERY_PROCESS_H
#define C_BATTERY_PROCESS_H
#include "Monitor.h"

#include <stddef.h>
#include <stdint.h>

typedef struct {
    int32_t pid;
    uint64_t start;
    uint64_t nanojoules;
    char name[256];
} BatteryProcessRecord;

/* Samples processes owned by the current effective user. Returns record count. */
size_t battery_process_sample(BatteryProcessRecord *records, size_t capacity);

double seconds_since_any_input(void);

#endif
