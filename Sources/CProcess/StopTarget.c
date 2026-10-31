#include "CProcess.h"
#include <dlfcn.h>
#include <fcntl.h>
#include <poll.h>
#include <errno.h>
#include <libproc.h>
#include <mach/message.h>
#include <signal.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/proc.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

// ABI layout for PROC_PIDT_BSDINFOWITHUNIQID (18), isolated here because SDKs
// omit proc_info_private.h. Source and layout:
// https://github.com/apple-oss-distributions/xnu/blob/main/bsd/sys/proc_info_private.h
// A short read, invalid fields, or missing signalling symbol disables controls.
typedef struct {
    unsigned char executable_uuid[16];
    uint64_t lifetime_id, parent_lifetime_id;
    int32_t exec_version, original_parent_version;
    uint64_t reserved[2];
} lo_unique_metadata;
typedef struct {
    struct proc_bsdinfo bsd;
    lo_unique_metadata unique;
} lo_action_metadata;
_Static_assert(sizeof(lo_unique_metadata) == 56, "Unexpected process identity ABI");

struct lo_stop_target {
    int32_t pid;
    uint64_t start, boot, lifetime;
    uint32_t uid;
    int32_t version;
    int ordinary_requested;
    char executable[PROC_PIDPATHINFO_MAXSIZE];
};

typedef int (*lo_audit_signal)(audit_token_t *, int);

static lo_audit_signal lo_signal_function(void) {
    return (lo_audit_signal)dlsym(RTLD_DEFAULT, "proc_signal_with_audittoken");
}

static int lo_metadata(int32_t pid, lo_action_metadata *metadata) {
    memset(metadata, 0, sizeof(*metadata));
    errno = 0;
    int count = proc_pidinfo(pid, 18, 0, metadata, sizeof(*metadata));
    if (count != sizeof(*metadata)) return errno == ESRCH ? ESRCH : ENOTSUP;
    if (metadata->bsd.pbi_pid != (uint32_t)pid || metadata->bsd.pbi_start_tvsec == 0 ||
        metadata->bsd.pbi_start_tvusec >= 1000000 || metadata->unique.lifetime_id == 0 ||
        metadata->unique.exec_version == 0) return ENOTSUP;
    return 0;
}

static uint64_t lo_start(const lo_action_metadata *metadata) {
    return metadata->bsd.pbi_start_tvsec * 1000000 + metadata->bsd.pbi_start_tvusec;
}

static audit_token_t lo_token(const lo_stop_target *target) {
    // XNU proc_find_audit_token uses the PID and generation, then enforces the
    // caller's actual signal permissions. This token does not grant privileges.
    audit_token_t token = {{0}};
    token.val[5] = (uint32_t)target->pid;
    token.val[7] = (uint32_t)target->version;
    return token;
}

static int lo_not_ancestor(int32_t target) {
    int32_t pid = getpid();
    for (int depth = 0; depth < 128; depth++) {
        if (pid == target) return EACCES;
        if (pid <= 1) return 0;
        struct proc_bsdinfo info = {0};
        if (proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, sizeof(info)) != sizeof(info)) return ENOTSUP;
        if (info.pbi_ppid == (uint32_t)pid) return ENOTSUP;
        pid = info.pbi_ppid;
    }
    return ENOTSUP;
}

static int lo_runtime_allowed(const char *path) {
    if (path[0] != '/') return 0;
    const char *protected[] = {"/System/", "/usr/libexec/", "/usr/sbin/", "/sbin/", "/bin/", "/Library/Apple/"};
    for (size_t i = 0; i < sizeof(protected) / sizeof(*protected); i++) {
        if (strncmp(path, protected[i], strlen(protected[i])) == 0) return 0;
    }
    const char *name = strrchr(path, '/');
    if (!name) return 0;
    name++;
    const char *runtimes[] = {"node", "nodejs", "bun", "deno", "python", "python3", "ruby", "php", "uvicorn"};
    for (size_t i = 0; i < sizeof(runtimes) / sizeof(*runtimes); i++) {
        if (strcasecmp(name, runtimes[i]) == 0) return 1;
    }
    // Versioned Python interpreters, not arbitrary names beginning with python.
    if (strncasecmp(name, "python3.", 8) != 0 || !name[8]) return 0;
    for (const char *p = name + 8; *p; p++) if ((*p < '0' || *p > '9') && *p != '.') return 0;
    return 1;
}

static int lo_validate(const lo_stop_target *target) {
    if (!target || target->pid <= 1 || !target->start || !target->boot) return EINVAL;
    if (getuid() == 0 || getuid() != geteuid() || target->uid != getuid()) return EACCES;
    if (lo_boot_identity() != target->boot) return ESTALE;
    int error = lo_not_ancestor(target->pid);
    if (error) return error;
    lo_action_metadata current;
    if ((error = lo_metadata(target->pid, &current))) return error;
    if (lo_start(&current) != target->start || current.unique.lifetime_id != target->lifetime ||
        current.unique.exec_version != target->version) return ESTALE;
    if (current.bsd.pbi_status == SZOMB || (current.bsd.pbi_flags & PROC_FLAG_INEXIT)) return ESRCH;
    if (current.bsd.pbi_uid != target->uid || current.bsd.pbi_ruid != target->uid || current.bsd.pbi_svuid != target->uid ||
        (current.bsd.pbi_flags & (PROC_FLAG_SYSTEM | PROC_FLAG_TRACED | PROC_FLAG_PSUGID))) return EACCES;
    audit_token_t token = lo_token(target);
    char path[PROC_PIDPATHINFO_MAXSIZE] = {0};
    if (proc_pidpath_audittoken(&token, path, sizeof(path)) <= 0) return ENOTSUP;
    if (strcmp(path, target->executable) != 0) return ESTALE;
    if (!lo_runtime_allowed(path)) return EACCES;
    return 0;
}

int lo_stop_prepare(int32_t pid, uint64_t start, uint64_t boot, uint32_t uid,
                    const char *executable, lo_stop_target **target) {
    if (!target) return EINVAL;
    *target = NULL;
    if (pid <= 1 || !start || !boot || !executable || !executable[0]) return EINVAL;
    if (!lo_signal_function()) return ENOTSUP;
    lo_action_metadata metadata;
    int error = lo_metadata(pid, &metadata);
    if (error) return error;
    lo_stop_target candidate = {0};
    candidate.pid = pid; candidate.start = start; candidate.boot = boot; candidate.uid = uid;
    candidate.lifetime = metadata.unique.lifetime_id;
    candidate.version = metadata.unique.exec_version;
    if (strlcpy(candidate.executable, executable, sizeof(candidate.executable)) >= sizeof(candidate.executable)) return EINVAL;
    if ((error = lo_validate(&candidate))) return error;
    lo_stop_target *result = malloc(sizeof(*result));
    if (!result) return ENOMEM;
    *result = candidate;
    *target = result;
    return 0;
}

const char *lo_stop_executable(const lo_stop_target *target) { return target->executable; }

int lo_stop_observe(const lo_stop_target *target) {
    if (lo_boot_identity() != target->boot) return -1;
    lo_action_metadata current;
    int error = lo_metadata(target->pid, &current);
    if (error == ESRCH) return 1;
    if (error) return -1;
    if (lo_start(&current) != target->start || current.unique.lifetime_id != target->lifetime ||
        current.unique.exec_version != target->version) return 2;
    if (current.bsd.pbi_status == SZOMB) return 1;
    if (current.bsd.pbi_uid != target->uid) return -1;
    return 0;
}

int lo_stop_send(lo_stop_target *target, int force) {
    if (!target || (force != 0 && force != 1)) return EINVAL;
    if (force && !target->ordinary_requested) return EACCES;
    int error = lo_validate(target);
    if (error) return error;
    lo_audit_signal send = lo_signal_function();
    if (!send) return ENOTSUP;
    audit_token_t token = lo_token(target);
    error = send(&token, force ? SIGKILL : SIGTERM);
    if (!error && !force) target->ordinary_requested = 1;
    return error;
}

void lo_stop_release(lo_stop_target *target) { free(target); }

int lo_socket_peer_matches(const char *path, int32_t pid, uint64_t start,
                           uint64_t boot, uint32_t uid, const char *executable, int timeout_ms) {
    if (!path || !executable || pid <= 1 || !start || !boot || boot != lo_boot_identity() ||
        uid != getuid() || timeout_ms < 1 || timeout_ms > 25) return 0;
    struct sockaddr_un address = {0};
    size_t length = strlen(path);
    if (!length || length >= sizeof(address.sun_path)) return 0;
    address.sun_family = AF_UNIX;
    memcpy(address.sun_path, path, length + 1);
    address.sun_len = (unsigned char)(offsetof(struct sockaddr_un, sun_path) + length + 1);
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return 0;
    int matched = 0;
    if (fcntl(fd, F_SETFD, FD_CLOEXEC) < 0 || fcntl(fd, F_SETFL, O_NONBLOCK) < 0) goto done;
    if (connect(fd, (struct sockaddr *)&address, address.sun_len) < 0) {
        if (errno != EINPROGRESS && errno != EAGAIN) goto done;
        struct pollfd waiting = {.fd = fd, .events = POLLOUT};
        if (poll(&waiting, 1, timeout_ms) <= 0 || !(waiting.revents & POLLOUT)) goto done;
        int error = 0;
        socklen_t size = sizeof(error);
        if (getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &size) < 0 || error) goto done;
    }
    uid_t peer_uid;
    gid_t peer_gid;
    audit_token_t peer = {{0}};
    socklen_t size = sizeof(peer);
    if (getpeereid(fd, &peer_uid, &peer_gid) < 0 || peer_uid != uid ||
        getsockopt(fd, SOL_LOCAL, LOCAL_PEERTOKEN, &peer, &size) < 0 || size != sizeof(peer) ||
        peer.val[5] != (uint32_t)pid) goto done;
    lo_action_metadata current, after;
    if (lo_metadata(pid, &current) || lo_start(&current) != start || current.bsd.pbi_uid != uid ||
        (uint32_t)current.unique.exec_version != peer.val[7]) goto done;
    char actual[PROC_PIDPATHINFO_MAXSIZE] = {0};
    if (proc_pidpath(pid, actual, sizeof(actual)) <= 0 || strcmp(actual, executable) != 0) goto done;
    if (lo_metadata(pid, &after) || lo_start(&after) != start || after.bsd.pbi_uid != uid ||
        after.unique.lifetime_id != current.unique.lifetime_id ||
        (uint32_t)after.unique.exec_version != peer.val[7]) goto done;
    matched = 1;
done:
    // No protocol requests: closing an empty connection does not execute a browser action.
    close(fd);
    return matched;
}
