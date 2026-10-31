#include "CProcess.h"
#include <crt_externs.h>
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <spawn.h>
#include <stdlib.h>
#include <sys/wait.h>
#include <unistd.h>

struct lo_owned_child {
    pid_t pid;
    int status;
    int reaped;
    int wait_error;
};

int lo_child_spawn(const char *executable, char *const argv[], int stdout_fd, int stderr_fd, lo_owned_child **child) {
    if (!child) return EINVAL;
    *child = NULL;
    if (!executable || !argv || !argv[0] || stdout_fd <= STDERR_FILENO || stderr_fd <= STDERR_FILENO) return EINVAL;

    // Auto-reaping would allow PID reuse behind the handle's back.
    struct sigaction action;
    if (sigaction(SIGCHLD, NULL, &action) != 0) return errno;
    if (action.sa_handler == SIG_IGN || (action.sa_flags & SA_NOCLDWAIT)) return ENOTSUP;

    lo_owned_child *owned = calloc(1, sizeof(*owned));
    if (!owned) return ENOMEM;
    posix_spawn_file_actions_t files;
    posix_spawnattr_t attributes;
    int result = posix_spawn_file_actions_init(&files);
    if (result) { free(owned); return result; }
    result = posix_spawnattr_init(&attributes);
    if (result) { posix_spawn_file_actions_destroy(&files); free(owned); return result; }

    sigset_t mask, defaults;
    sigemptyset(&mask);
    sigfillset(&defaults);
    sigdelset(&defaults, SIGKILL);
    sigdelset(&defaults, SIGSTOP);
    if (!(result = posix_spawn_file_actions_addopen(&files, STDIN_FILENO, "/dev/null", O_RDONLY, 0)) &&
        !(result = posix_spawn_file_actions_adddup2(&files, stdout_fd, STDOUT_FILENO)) &&
        !(result = posix_spawn_file_actions_adddup2(&files, stderr_fd, STDERR_FILENO)) &&
        !(result = posix_spawnattr_setsigmask(&attributes, &mask)) &&
        !(result = posix_spawnattr_setsigdefault(&attributes, &defaults)) &&
        !(result = posix_spawnattr_setflags(&attributes, POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF))) {
        result = posix_spawn(&owned->pid, executable, &files, &attributes, argv, *_NSGetEnviron());
    }
    posix_spawnattr_destroy(&attributes);
    posix_spawn_file_actions_destroy(&files);
    if (result) { free(owned); return result; }
    *child = owned;
    return 0;
}

int32_t lo_child_pid(const lo_owned_child *child) { return child->pid; }

static int lo_child_collect(lo_owned_child *child, int options) {
    if (child->wait_error) { errno = child->wait_error; return -1; }
    if (child->reaped) return 1;
    for (;;) {
        pid_t result = waitpid(child->pid, &child->status, options);
        if (result < 0 && errno == EINTR) continue;
        if (result == child->pid) {
            // A debugger can also produce wait statuses for a stopped child.
            // Only a terminal status releases the PID and spends the handle.
            if (!WIFEXITED(child->status) && !WIFSIGNALED(child->status)) {
                if (options & WNOHANG) return 0;
                continue;
            }
            child->reaped = 1;
            return 1;
        }
        if (result == 0) return 0;
        child->wait_error = errno;
        return -1;
    }
}

int lo_child_poll(lo_owned_child *child) { return lo_child_collect(child, WNOHANG); }

int lo_child_signal(lo_owned_child *child, int signal) {
    if (signal != SIGTERM && signal != SIGKILL) return EINVAL;
    if (!child || child->pid <= 1 || child->reaped || child->wait_error) return ESRCH;
    // No wait/reaper runs concurrently. Until we collect the exit, even a child
    // that exits here holds its PID as a zombie, so kill cannot hit a replacement.
    return kill(child->pid, signal) == 0 ? 0 : errno;
}

int lo_child_wait(lo_owned_child *child) {
    return lo_child_collect(child, 0) == 1 ? 0 : child->wait_error;
}

int32_t lo_child_status(const lo_owned_child *child) {
    if (!child->reaped) return -1;
    return WIFEXITED(child->status) ? WEXITSTATUS(child->status) : WTERMSIG(child->status);
}

void lo_child_destroy(lo_owned_child *child) {
    if (!child) return;
    if (!child->reaped && !child->wait_error) {
        lo_child_signal(child, SIGKILL);
        lo_child_wait(child);
    }
    free(child);
}
