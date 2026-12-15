#include "Monitor.h"
#include <libproc.h>
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <sys/proc.h>
#include <sys/resource.h>
#include <unistd.h>

size_t monitor_core_ticks(MonitorCoreTicks *output, size_t capacity) {
    if (!output || !capacity) return 0;
    natural_t count = 0;
    processor_info_array_t info = NULL;
    mach_msg_type_number_t length = 0;
    host_t host = mach_host_self();
    kern_return_t result = host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &count, &info, &length);
    mach_port_deallocate(mach_task_self(), host);
    if (result != KERN_SUCCESS || !info) return 0;

    size_t written = 0;
    if (count <= capacity && count <= length / CPU_STATE_MAX) {
        processor_cpu_load_info_t loads = (processor_cpu_load_info_t)info;
        for (size_t i = 0; i < count; ++i) {
            output[i] = (MonitorCoreTicks){
                loads[i].cpu_ticks[CPU_STATE_USER], loads[i].cpu_ticks[CPU_STATE_SYSTEM],
                loads[i].cpu_ticks[CPU_STATE_IDLE], loads[i].cpu_ticks[CPU_STATE_NICE]
            };
        }
        written = count;
    }
    vm_deallocate(mach_task_self(), (vm_address_t)info, (vm_size_t)length * sizeof(integer_t));
    return written;
}

int monitor_task_ticks(int32_t pid, MonitorTaskTicks *output) {
    if (pid <= 0 || !output) return 0;
    struct proc_bsdinfo info = {0};
    if (proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, sizeof(info)) != sizeof(info) ||
        info.pbi_uid != geteuid()) return 0;
    struct rusage_info_v0 usage = {0};
    if (proc_pid_rusage(pid, RUSAGE_INFO_V0, (rusage_info_t *)&usage) != 0 ||
        !usage.ri_proc_start_abstime || usage.ri_proc_exit_abstime ||
        usage.ri_user_time > UINT64_MAX - usage.ri_system_time) return 0;
    /* CPU and elapsed ticks share the Mach absolute timebase. Their ratio cancels it. */
    *output = (MonitorTaskTicks){usage.ri_proc_start_abstime,
        usage.ri_user_time + usage.ri_system_time, mach_absolute_time()};
    return 1;
}
