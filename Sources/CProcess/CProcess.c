#include "CProcess.h"
#include <libproc.h>
#include <sys/sysctl.h>
#include <sys/resource.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <signal.h>
#include <errno.h>

static void lo_clear(void *buffer, size_t length) {
    volatile unsigned char *cursor = buffer;
    while (length--) *cursor++ = 0;
}

int lo_list_pids(int32_t *buffer, int capacity) {
    int bytes = proc_listpids(PROC_ALL_PIDS, 0, buffer, capacity * (int)sizeof(int32_t));
    return bytes > 0 ? bytes / (int)sizeof(int32_t) : -1;
}

int lo_read_process(int32_t pid, lo_process_info *info) {
    memset(info, 0, sizeof(*info));
    info->pid = pid;
    struct proc_bsdinfo bsd = {0};
    if (proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, sizeof(bsd)) == sizeof(bsd)) {
        info->flags |= 1;
        info->uid = bsd.pbi_uid;
        info->parent_pid = bsd.pbi_ppid;
        info->start_seconds = bsd.pbi_start_tvsec;
        info->start_microseconds = bsd.pbi_start_tvusec;
        strlcpy(info->name, bsd.pbi_name[0] ? bsd.pbi_name : bsd.pbi_comm, sizeof(info->name));
    }
    if (!info->name[0]) proc_name(pid, info->name, sizeof(info->name));
    if (info->name[0]) info->flags |= 16;
    if (proc_pidpath(pid, info->executable, sizeof(info->executable)) > 0) info->flags |= 2;
    struct proc_vnodepathinfo vnode = {0};
    if (proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &vnode, sizeof(vnode)) == sizeof(vnode)) {
        strlcpy(info->cwd, vnode.pvi_cdir.vip_path, sizeof(info->cwd));
        if (info->cwd[0]) info->flags |= 4;
    }
    struct proc_taskinfo task = {0};
    if (proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &task, sizeof(task)) == sizeof(task)) {
        info->flags |= 8;
        info->resident_bytes = task.pti_resident_size;
        info->cpu_nanoseconds = task.pti_total_user + task.pti_total_system;
    }
    return info->flags != 0;
}

int lo_read_identity(int32_t pid, lo_process_identity *identity) {
    memset(identity, 0, sizeof(*identity));
    identity->pid = pid;
    if (pid <= 0) return 0;
    struct proc_bsdinfo bsd = {0};
    if (proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, sizeof(bsd)) == sizeof(bsd)) {
        identity->start_seconds = bsd.pbi_start_tvsec;
        identity->start_microseconds = bsd.pbi_start_tvusec;
        return 1;
    }
    // Retain read-only entries when permission prevents verification; never invent a start time.
    return kill(pid, 0) == 0 || errno == EPERM;
}

char *lo_copy_arguments(int32_t pid, size_t *length) {
    *length = 0;
    int mib[] = {CTL_KERN, KERN_PROCARGS2, pid};
    size_t size = 0;
    if (sysctl(mib, 3, NULL, &size, NULL, 0) != 0 || size < sizeof(int) || size > 1024 * 1024) return NULL;
    size_t capacity = size;
    char *raw = calloc(1, capacity);
    if (!raw) return NULL;
    if (sysctl(mib, 3, raw, &size, NULL, 0) != 0 || size > capacity) { lo_clear(raw, capacity); free(raw); return NULL; }
    int argc = 0;
    memcpy(&argc, raw, sizeof(argc));
    char *cursor = raw + sizeof(argc), *end = raw + size;
    char *result = NULL;
    if (argc <= 0 || argc > 16384) goto done;
    // Skip the executable path and its padding before argv[0].
    char *nul = memchr(cursor, 0, end - cursor);
    if (!nul) goto done;
    cursor = nul + 1;
    while (cursor < end && *cursor == 0) cursor++;
    char *begin = cursor;
    for (int i = 0; i < argc; i++) {
        if (cursor >= end) goto done;
        nul = memchr(cursor, 0, end - cursor);
        if (!nul) goto done;
        cursor = nul + 1;
    }
    *length = (size_t)(cursor - begin);
    result = malloc(*length);
    if (result) memcpy(result, begin, *length);
    else *length = 0;
 done:
    lo_clear(raw, size);
    free(raw);
    return result;
}
void lo_free_arguments(char *buffer, size_t length) {
    if (buffer) { lo_clear(buffer, length); free(buffer); }
}
uint64_t lo_boot_identity(void) {
    struct timeval boot = {0};
    size_t size = sizeof(boot);
    int mib[] = {CTL_KERN, KERN_BOOTTIME};
    if (sysctl(mib, 2, &boot, &size, NULL, 0) != 0) return 0;
    return (uint64_t)boot.tv_sec;
}
double lo_cpu_seconds(int include_children) {
    struct rusage self = {0}, children = {0};
    getrusage(RUSAGE_SELF, &self);
    if (include_children) getrusage(RUSAGE_CHILDREN, &children);
    return self.ru_utime.tv_sec + self.ru_stime.tv_sec + children.ru_utime.tv_sec + children.ru_stime.tv_sec
        + (self.ru_utime.tv_usec + self.ru_stime.tv_usec + children.ru_utime.tv_usec + children.ru_stime.tv_usec) / 1e6;
}
