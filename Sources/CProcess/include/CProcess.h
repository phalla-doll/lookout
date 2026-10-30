#ifndef LOOKOUT_PROCESS_H
#define LOOKOUT_PROCESS_H
#include <stdint.h>
#include <stddef.h>
#include <sys/types.h>

// libproc is a compatibility boundary. Missing fields remain explicitly absent.
typedef struct {
    int32_t pid;
    int32_t parent_pid;
    uint32_t uid;
    uint64_t start_seconds;
    uint64_t start_microseconds;
    uint64_t resident_bytes;
    uint64_t cpu_nanoseconds;
    uint32_t flags; // identity=1, executable=2, cwd=4, resources=8, name=16
    char name[64];
    char executable[4096];
    char cwd[4096];
} lo_process_info;
typedef struct {
    int32_t pid;
    uint64_t start_seconds;
    uint64_t start_microseconds;
} lo_process_identity;
int lo_list_pids(int32_t *buffer, int capacity);
int lo_read_process(int32_t pid, lo_process_info *info);
// Identity-only recheck. A zero start time means the process exists but identity is unavailable.
int lo_read_identity(int32_t pid, lo_process_identity *identity);
// Only argc argument strings are returned. Environment data is discarded.
char *lo_copy_arguments(int32_t pid, size_t *length);
void lo_free_arguments(char *buffer, size_t length);
uint64_t lo_boot_identity(void);
double lo_cpu_seconds(int include_children);
#endif
