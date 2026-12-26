#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#define DYLD_INTERPOSE(_replacement, _replacee) \
    __attribute__((used)) static struct { const void *replacement; const void *replacee; } \
    _interpose_##_replacee __attribute__((section("__DATA,__interpose"))) = { \
        (const void *)(unsigned long)&_replacement, \
        (const void *)(unsigned long)&_replacee \
    }

static pthread_mutex_t g_lock = PTHREAD_MUTEX_INITIALIZER;
static int g_tracked_fds[128];
static size_t g_tracked_count = 0;

static const char *canonical_path(const char *path) {
    // Foundation's resolvingSymlinksInPath() strips /private from existing /private/var and /private/tmp paths.
    if (path && strncmp(path, "/private/", 9) == 0) {
        if (strncmp(path + 8, "/var/", 5) == 0 || strncmp(path + 8, "/tmp/", 5) == 0) {
            return path + 8;
        }
    }
    return path;
}

static int has_prefix(const char *path, const char *prefix) {
    if (!path || !prefix || prefix[0] == '\0') return 0;
    const char *p = canonical_path(path);
    const char *pre = canonical_path(prefix);
    return strncmp(p, pre, strlen(pre)) == 0;
}

static const char *watch_prefix(void) {
    return getenv("CRA_TEST_FS_PREFIX");
}

static void log_event(const char *fmt, ...) {
    const char *log_path = getenv("CRA_TEST_FS_LOG");
    if (!log_path || log_path[0] == '\0') return;
    int saved = errno;
    char line[PATH_MAX + 256];
    va_list ap;
    va_start(ap, fmt);
    int len = vsnprintf(line, sizeof(line), fmt, ap);
    va_end(ap);
    if (len > 0) {
        size_t n = (size_t)len < sizeof(line) ? (size_t)len : sizeof(line) - 1;
        int fd = open(log_path, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0600);
        if (fd >= 0) {
            (void)write(fd, line, n);
            close(fd);
        }
    }
    errno = saved;
}

static void track_fd_locked(int fd) {
    if (fd < 0) return;
    for (size_t i = 0; i < g_tracked_count; i++) {
        if (g_tracked_fds[i] == fd) return;
    }
    if (g_tracked_count < sizeof(g_tracked_fds) / sizeof(g_tracked_fds[0])) {
        g_tracked_fds[g_tracked_count++] = fd;
    }
}

static int is_tracked_fd_locked(int fd) {
    for (size_t i = 0; i < g_tracked_count; i++) {
        if (g_tracked_fds[i] == fd) return 1;
    }
    return 0;
}

static void untrack_fd_locked(int fd) {
    for (size_t i = 0; i < g_tracked_count; i++) {
        if (g_tracked_fds[i] == fd) {
            g_tracked_fds[i] = g_tracked_fds[--g_tracked_count];
            return;
        }
    }
}

static int is_tracked_fd(int fd) {
    pthread_mutex_lock(&g_lock);
    int found = is_tracked_fd_locked(fd);
    pthread_mutex_unlock(&g_lock);
    return found;
}

// Fault control file contains "<op>:<arg>", consumed once when the named op fires on a watched path/fd.
static int consume_fault(const char *op, int *arg_out) {
    const char *fault_path = getenv("CRA_TEST_FS_FAULT");
    if (!fault_path || fault_path[0] == '\0') return 0;
    int saved = errno;
    pthread_mutex_lock(&g_lock);
    int matched = 0;
    int fd = open(fault_path, O_RDONLY | O_CLOEXEC);
    if (fd >= 0) {
        char buf[64];
        ssize_t n = read(fd, buf, sizeof(buf) - 1);
        close(fd);
        if (n > 0) {
            buf[n] = '\0';
            char *colon = strchr(buf, ':');
            if (colon) {
                *colon = '\0';
                if (strcmp(buf, op) == 0) {
                    *arg_out = atoi(colon + 1);
                    unlink(fault_path);
                    matched = 1;
                }
            }
        }
    }
    pthread_mutex_unlock(&g_lock);
    errno = saved;
    return matched;
}

static int resolve_at_path(int dfd, const char *name, char *out, size_t out_size) {
    if (!name) return 0;
    if (name[0] == '/') {
        return snprintf(out, out_size, "%s", name) < (int)out_size;
    }
    char dir[PATH_MAX];
    if (dfd == AT_FDCWD) {
        if (!getcwd(dir, sizeof(dir))) return 0;
    } else if (fcntl(dfd, F_GETPATH, dir) != 0) {
        return 0;
    }
    return snprintf(out, out_size, "%s/%s", dir, name) < (int)out_size;
}

static int obs_open(const char *path, int oflag, ...) {
    mode_t mode = 0;
    int has_mode = (oflag & O_CREAT) != 0;
    if (has_mode) {
        va_list ap;
        va_start(ap, oflag);
        mode = (mode_t)va_arg(ap, int);
        va_end(ap);
    }
    const char *prefix = watch_prefix();
    int watched = has_prefix(path, prefix);
    if (watched && has_mode) {
        int err = 0;
        if (consume_fault("open", &err)) {
            log_event("fault op=open err=%d path=%s\n", err, path);
            errno = err;
            return -1;
        }
    }
    int fd = has_mode ? open(path, oflag, mode) : open(path, oflag);
    if (watched && has_mode) {
        int saved = errno;
        struct stat st;
        unsigned actual = (fd >= 0 && fstat(fd, &st) == 0) ? (unsigned)(st.st_mode & 0777) : 0;
        if (fd >= 0) {
            pthread_mutex_lock(&g_lock);
            track_fd_locked(fd);
            pthread_mutex_unlock(&g_lock);
        }
        log_event("open mode=%04o actual=%04o flags=%#x path=%s\n", (unsigned)(mode & 0777), actual, (unsigned)oflag, path);
        errno = saved;
    }
    return fd;
}

static ssize_t obs_write(int fd, const void *buf, size_t nbyte) {
    if (is_tracked_fd(fd)) {
        int arg = 0;
        if (consume_fault("write", &arg)) {
            log_event("fault op=write err=%d\n", arg);
            errno = arg;
            return -1;
        }
        if (consume_fault("eintr", &arg)) {
            log_event("fault op=eintr\n");
            errno = EINTR;
            return -1;
        }
        if (consume_fault("zero", &arg)) {
            log_event("fault op=zero\n");
            return 0;
        }
        if (consume_fault("short", &arg) && arg > 0 && nbyte > (size_t)arg) {
            ssize_t r = write(fd, buf, (size_t)arg);
            int saved = errno;
            log_event("short req=%zu wrote=%zd\n", nbyte, r);
            errno = saved;
            return r;
        }
    }
    return write(fd, buf, nbyte);
}

static int obs_fchmod(int fd, mode_t mode) {
    if (is_tracked_fd(fd)) {
        int err = 0;
        if (consume_fault("fchmod", &err)) {
            log_event("fault op=fchmod err=%d\n", err);
            errno = err;
            return -1;
        }
        int r = fchmod(fd, mode);
        int saved = errno;
        log_event("fchmod mode=%04o r=%d\n", (unsigned)(mode & 0777), r);
        errno = saved;
        return r;
    }
    return fchmod(fd, mode);
}

static int obs_fsync(int fd) {
    if (is_tracked_fd(fd)) {
        int err = 0;
        if (consume_fault("fsync", &err)) {
            log_event("fault op=fsync err=%d\n", err);
            errno = err;
            return -1;
        }
        int r = fsync(fd);
        int saved = errno;
        log_event("fsync r=%d\n", r);
        errno = saved;
        return r;
    }
    return fsync(fd);
}

static int obs_close(int fd) {
    pthread_mutex_lock(&g_lock);
    int tracked = is_tracked_fd_locked(fd);
    if (tracked) untrack_fd_locked(fd);
    pthread_mutex_unlock(&g_lock);
    if (tracked) {
        int err = 0;
        if (consume_fault("close", &err)) {
            (void)close(fd);
            log_event("fault op=close err=%d\n", err);
            errno = err;
            return -1;
        }
        int r = close(fd);
        int saved = errno;
        log_event("close r=%d\n", r);
        errno = saved;
        return r;
    }
    return close(fd);
}

static int obs_rename(const char *from, const char *to) {
    const char *prefix = watch_prefix();
    int watched = has_prefix(to, prefix);
    if (watched) {
        int err = 0;
        if (consume_fault("rename", &err)) {
            log_event("fault op=rename err=%d to=%s\n", err, to);
            errno = err;
            return -1;
        }
    }
    int r = rename(from, to);
    if (watched) {
        int saved = errno;
        struct stat st;
        unsigned mode = (r == 0 && lstat(to, &st) == 0) ? (unsigned)(st.st_mode & 0777) : 0;
        log_event("rename r=%d mode=%04o to=%s\n", r, mode, to);
        errno = saved;
    }
    return r;
}

static int obs_renameat(int fromfd, const char *from, int tofd, const char *to) {
    char resolved[PATH_MAX];
    const char *prefix = watch_prefix();
    int watched = resolve_at_path(tofd, to, resolved, sizeof(resolved)) && has_prefix(resolved, prefix);
    if (watched) {
        int err = 0;
        if (consume_fault("rename", &err)) {
            log_event("fault op=renameat err=%d to=%s\n", err, resolved);
            errno = err;
            return -1;
        }
    }
    int r = renameat(fromfd, from, tofd, to);
    if (watched) {
        int saved = errno;
        struct stat st;
        unsigned mode = (r == 0 && fstatat(tofd, to, &st, AT_SYMLINK_NOFOLLOW) == 0) ? (unsigned)(st.st_mode & 0777) : 0;
        log_event("renameat r=%d mode=%04o to=%s\n", r, mode, resolved);
        errno = saved;
    }
    return r;
}

static int obs_chmod(const char *path, mode_t mode) {
    const char *prefix = watch_prefix();
    int watched = has_prefix(path, prefix);
    int r = chmod(path, mode);
    if (watched) {
        int saved = errno;
        log_event("chmod mode=%04o r=%d path=%s\n", (unsigned)(mode & 0777), r, path);
        errno = saved;
    }
    return r;
}

static int obs_unlink(const char *path) {
    const char *prefix = watch_prefix();
    int watched = has_prefix(path, prefix);
    int r = unlink(path);
    if (watched) {
        int saved = errno;
        log_event("unlink r=%d path=%s\n", r, path);
        errno = saved;
    }
    return r;
}

DYLD_INTERPOSE(obs_open, open);
DYLD_INTERPOSE(obs_write, write);
DYLD_INTERPOSE(obs_fchmod, fchmod);
DYLD_INTERPOSE(obs_fsync, fsync);
DYLD_INTERPOSE(obs_close, close);
DYLD_INTERPOSE(obs_rename, rename);
DYLD_INTERPOSE(obs_renameat, renameat);
DYLD_INTERPOSE(obs_chmod, chmod);
DYLD_INTERPOSE(obs_unlink, unlink);
