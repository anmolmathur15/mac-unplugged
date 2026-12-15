#ifndef MAC_UNPLUGGED_MONITOR_H
#define MAC_UNPLUGGED_MONITOR_H

#include <stdint.h>
#include <stddef.h>

typedef struct {
    uint32_t user, system, idle, nice;
} MonitorCoreTicks;

typedef struct {
    uint64_t start, total, time;
} MonitorTaskTicks;

/* Zero signals a missing sample or an unsupported processor count. */
size_t monitor_core_ticks(MonitorCoreTicks *output, size_t capacity);
int monitor_task_ticks(int32_t pid, MonitorTaskTicks *output);
#endif
