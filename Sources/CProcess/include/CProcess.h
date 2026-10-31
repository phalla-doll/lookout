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

// Collection helpers only. Opaque handles can only be obtained by spawning a new child.
// All operations on a handle must be serialized by its owner. No other code may reap
// these children (including waitpid(-1)); their unreaped PID reserves their identity.
typedef struct lo_owned_child lo_owned_child;
int lo_child_spawn(const char *executable, char *const argv[], int stdout_fd, int stderr_fd, lo_owned_child **child);
int32_t lo_child_pid(const lo_owned_child *child);
// 0 = running, 1 = reaped, -1 = wait error. A wait error disables further signalling.
int lo_child_poll(lo_owned_child *child);
// Accepts only SIGTERM/SIGKILL, never process groups or arbitrary monitored PIDs.
int lo_child_signal(lo_owned_child *child, int signal);
int lo_child_wait(lo_owned_child *child);
int32_t lo_child_status(const lo_owned_child *child);
// Final fallback: kill/reap an unreaped owned child, then release the handle.
void lo_child_destroy(lo_owned_child *child);

// Single monitored development runtime, pinned to its current exec generation.
// Private libproc metadata is a compatibility boundary; failure never falls back
// to PID-only signalling. Each target is confined to one controller actor.
typedef struct lo_stop_target lo_stop_target;
int lo_stop_prepare(int32_t pid, uint64_t start_microseconds, uint64_t boot, uint32_t uid,
                    const char *executable, lo_stop_target **target);
const char *lo_stop_executable(const lo_stop_target *target);
// 0 = same running generation, 1 = exited, 2 = identity/exec changed, -1 = unavailable.
int lo_stop_observe(const lo_stop_target *target);
// Force requires a prior ordinary request on this handle. Caller also reviews it separately.
int lo_stop_send(lo_stop_target *target, int force);
// Dismissing a review releases memory only; it never sends a signal.
void lo_stop_release(lo_stop_target *target);

// Read-only Unix peer inspection. Sends no bytes and never starts or signals a process.
// Requires a kernel peer audit token matching the observed exec generation.
int lo_socket_peer_matches(const char *path, int32_t pid, uint64_t start_microseconds,
                           uint64_t boot, uint32_t uid, const char *executable, int timeout_ms);
#endif
