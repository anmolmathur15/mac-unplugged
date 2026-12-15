#include "CBatteryProcess.h"

#include <libproc.h>
#include <sys/proc.h>
#include <sys/resource.h>
#include <unistd.h>
#include <stdlib.h>
#include <string.h>

size_t battery_process_sample(BatteryProcessRecord *records, size_t capacity) {
    if (records == NULL || capacity == 0) return 0;

    uid_t effective_uid = geteuid();
    int bytes = proc_listpids(PROC_UID_ONLY, effective_uid, NULL, 0);
    if (bytes <= 0) return 0;
    size_t pid_capacity = (size_t)bytes / sizeof(pid_t) + 64;
    pid_t *pids = calloc(pid_capacity, sizeof(pid_t));
    if (pids == NULL) return 0;
    int actual = proc_listpids(PROC_UID_ONLY, effective_uid, pids,
                               (int)(pid_capacity * sizeof(pid_t)));
    if (actual <= 0) {
        free(pids);
        return 0;
    }

    size_t count = 0;
    size_t pid_count = (size_t)actual / sizeof(pid_t);
    for (size_t i = 0; i < pid_count && count < capacity; ++i) {
        pid_t pid = pids[i];
        if (pid <= 0) continue;

        struct proc_bsdinfo info;
        memset(&info, 0, sizeof(info));
        if (proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, sizeof(info)) != sizeof(info)) continue;
        if (info.pbi_uid != effective_uid) continue;

        struct rusage_info_v6 usage = {0};
        if (proc_pid_rusage(pid, RUSAGE_INFO_V6, (rusage_info_t *)&usage) != 0) continue;

        BatteryProcessRecord *record = &records[count];
        memset(record, 0, sizeof(*record));
        record->pid = (int32_t)pid;
        record->start = usage.ri_proc_start_abstime;
        record->nanojoules = usage.ri_energy_nj;
        if (proc_name(pid, record->name, (int)sizeof(record->name)) <= 0) {
            record->name[0] = '\0';
        }
        ++count;
    }
    free(pids);
    return count;
}

#include <CoreGraphics/CoreGraphics.h>

double seconds_since_any_input(void) {
    return CGEventSourceSecondsSinceLastEventType(kCGEventSourceStateCombinedSessionState, kCGAnyInputEventType);
}
