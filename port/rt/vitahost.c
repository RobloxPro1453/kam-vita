/* KaM Remake Vita - C side of the Pascal runtime.
 *
 * FPC's arm-embedded RTL has no OS. vitart.pas / vitaos.pas plug these
 * functions into the RTL hooks. Everything that touches VitaSDK structs
 * (pthread, stat, dirent, SceDateTime) stays here, so Pascal only sees plain
 * integers, pointers and C strings.
 *
 * SPDX-License-Identifier: AGPL-3.0-or-later
 */
#include <stdint.h>
#include <stdlib.h>
#include <malloc.h>
#include <string.h>
#include <stdarg.h>
#include <stdio.h>
#include <errno.h>
#include <fcntl.h>
#include <unistd.h>
#include <dirent.h>
#include <pthread.h>
#include <sys/stat.h>
#include <psp2/rtc.h>
#include <psp2/io/fcntl.h>
#include <psp2/io/devctl.h>
#include <psp2/kernel/clib.h>
#include <psp2/kernel/processmgr.h>
#include <psp2/kernel/threadmgr.h>

/* Main thread stack and newlib heap. KaM keeps its maps and resource tables in
 * the heap; vitaGL needs its own memory outside of it. */
unsigned int sceUserMainThreadStackSize = 4 * 1024 * 1024;
/* Needs the extended memory mode: param.sfo ATTRIBUTE2=12 as an INTEGER (vita-mksfoex -d);
 * as a string the console ignores it and gives ~256 MB in total (Vita3K ignores it either way).
 * newlib allocates this as one block before any constructor runs; if the block does not
 * fit, every malloc fails and the app aborts at boot (C2-12828-1).
 * With the extended mode: 120 MB free with a 224 MB heap on a real Vita, so 256 MB leaves room for the code and vitaGL (which takes the rest). Town Tutorial: 71 MB
 * Pascal / 95 MB newlib in game, but loading peaks above 150 MB (160 MB ran out of memory). */
int _newlib_heap_size_user = 256 * 1024 * 1024;

/* The embedded RTL's StackTop reads this symbol. Stack checking (-Ct) is
 * off, so it only needs to exist. */
uint32_t _stack_top;

/* ---------------------------------------------------------------- log ---- */

static SceUID g_log_fd = -1;
static pthread_mutex_t g_log_lock = PTHREAD_MUTEX_INITIALIZER;

void vr_log_open(const char *path)
{
    g_log_fd = sceIoOpen(path, SCE_O_WRONLY | SCE_O_CREAT | SCE_O_TRUNC, 0777);
}

void vr_log_write(const char *buf, int len)
{
    if (len <= 0)
        return;
    pthread_mutex_lock(&g_log_lock);
    sceClibPrintf("%.*s", len, buf);
    if (g_log_fd >= 0)
        sceIoWrite(g_log_fd, buf, len);
    pthread_mutex_unlock(&g_log_lock);
}

void vr_log_printf(const char *fmt, ...)
{
    char buf[512];
    va_list ap;
    va_start(ap, fmt);
    int n = vsnprintf(buf, sizeof(buf), fmt, ap);
    va_end(ap);
    if (n > (int)sizeof(buf) - 1)
        n = sizeof(buf) - 1;
    vr_log_write(buf, n);
}

/* Called by the Pascal RTL on Halt and on runtime errors. */
void _haltproc(int code)
{
    vr_log_printf("[vitart] exit code %d\n", code);
    if (g_log_fd >= 0)
        sceIoClose(g_log_fd);
    sceKernelExitProcess(code);
    for (;;) {}
}

/* --------------------------------------------------------------- heap ---- */
/* An 8-byte header keeps the requested size for FPC's MemSize and keeps the
 * returned block 8-byte aligned (AAPCS, VFP/NEON loads). */

/* Bytes currently handed out to Pascal (for out-of-memory reports). */
static volatile size_t g_mem_used;

static void mem_fail(size_t size)
{
    struct mallinfo mi = mallinfo();
    sceClibPrintf("[mem] OUT OF MEMORY: request %u bytes, pascal %u MB, newlib arena %u MB used %u MB free %u MB, heap %u MB\n",
                  (unsigned)size, (unsigned)(g_mem_used >> 20), (unsigned)(mi.arena >> 20),
                  (unsigned)(mi.uordblks >> 20), (unsigned)(mi.fordblks >> 20),
                  (unsigned)(_newlib_heap_size_user >> 20));
}

void *vr_mem_get(size_t size)
{
    uint64_t *p = malloc(size + 8);
    if (!p) {
        mem_fail(size);
        return NULL;
    }
    p[0] = size;
    __atomic_add_fetch(&g_mem_used, size, __ATOMIC_RELAXED);
    return p + 1;
}

size_t vr_mem_used(void) { return g_mem_used; }

/* Whole newlib heap in use (Pascal plus C libraries such as vitaGL's RAM textures). */
size_t vr_heap_used(void)
{
    struct mallinfo mi = mallinfo();
    return mi.uordblks;
}

void vr_mem_free(void *p)
{
    if (p) {
        __atomic_sub_fetch(&g_mem_used, (size_t)((uint64_t *)p)[-1], __ATOMIC_RELAXED);
        free((uint64_t *)p - 1);
    }
}

void *vr_mem_realloc(void *p, size_t size)
{
    if (!p)
        return vr_mem_get(size);
    size_t old = (size_t)((uint64_t *)p)[-1];
    uint64_t *q = realloc((uint64_t *)p - 1, size + 8);
    if (!q) {
        mem_fail(size);
        return NULL;
    }
    q[0] = size;
    __atomic_add_fetch(&g_mem_used, size - old, __ATOMIC_RELAXED);
    return q + 1;
}

size_t vr_mem_size(void *p)
{
    return p ? (size_t)((uint64_t *)p)[-1] : 0;
}

/* ------------------------------------------------------------ threads ---- */

typedef void *(*vr_thread_fn)(void *);

/* The main thread runs on CPU core 0 (vr_pin_main_thread); worker threads (resource loader,
 * campaign scanner, ...) go to cores 1 and 2, so they no longer slow the main thread down. */
#define CORE_MAIN    0x10000              /* SCE_KERNEL_CPU_MASK_USER_0 */
#define CORE_WORKERS (0x20000 | 0x40000)  /* USER_1 | USER_2 */

void vr_pin_main_thread(void)
{
    sceKernelChangeThreadCpuAffinityMask(sceKernelGetThreadId(), CORE_MAIN);
}

struct thread_start { vr_thread_fn fn; void *arg; };

static void *thread_trampoline(void *p)
{
    struct thread_start st = *(struct thread_start *)p;
    free(p);
    sceKernelChangeThreadCpuAffinityMask(sceKernelGetThreadId(), CORE_WORKERS);
    return st.fn(st.arg);
}

int vr_thread_create(vr_thread_fn fn, void *arg, unsigned stack, uintptr_t *out_id)
{
    pthread_t t;
    pthread_attr_t attr;
    struct thread_start *st = malloc(sizeof(*st));
    if (!st)
        return -1;
    st->fn = fn;
    st->arg = arg;
    pthread_attr_init(&attr);
    if (stack < 256 * 1024)
        stack = 256 * 1024;
    pthread_attr_setstacksize(&attr, stack);
    int r = pthread_create(&t, &attr, thread_trampoline, st);
    pthread_attr_destroy(&attr);
    if (r != 0) {
        free(st);
        return r;
    }
    *out_id = (uintptr_t)t;
    return 0;
}

int vr_thread_join(uintptr_t id, void **ret)
{
    return pthread_join((pthread_t)id, ret);
}

void vr_thread_detach(uintptr_t id) { pthread_detach((pthread_t)id); }
void vr_thread_exit(void *ret) { pthread_exit(ret); }
uintptr_t vr_thread_self(void) { return (uintptr_t)pthread_self(); }
void vr_thread_yield(void) { sceKernelDelayThread(0); }

/* Thread-local storage for FPC threadvars. */
uintptr_t vr_tls_create(void (*dtor)(void *))
{
    pthread_key_t k;
    if (pthread_key_create(&k, dtor) != 0)
        return 0;
    return (uintptr_t)k;
}
void *vr_tls_get(uintptr_t key) { return pthread_getspecific((pthread_key_t)key); }
void vr_tls_set(uintptr_t key, void *v) { pthread_setspecific((pthread_key_t)key, v); }

/* Recursive mutex for TRTLCriticalSection (Delphi/FPC semantics). */
void *vr_mutex_new(void)
{
    pthread_mutex_t *m = malloc(sizeof(*m));
    pthread_mutexattr_t a;
    pthread_mutexattr_init(&a);
    pthread_mutexattr_settype(&a, PTHREAD_MUTEX_RECURSIVE);
    pthread_mutex_init(m, &a);
    pthread_mutexattr_destroy(&a);
    return m;
}
void vr_mutex_free(void *m) { if (m) { pthread_mutex_destroy(m); free(m); } }
void vr_mutex_lock(void *m) { pthread_mutex_lock(m); }
int  vr_mutex_trylock(void *m) { return pthread_mutex_trylock(m) == 0; }
void vr_mutex_unlock(void *m) { pthread_mutex_unlock(m); }

/* Events for RTLEvent* and BasicEvent*. */
typedef struct {
    pthread_mutex_t m;
    pthread_cond_t c;
    int manual;
    int set;
} vr_event;

void *vr_event_new(int manual, int initial)
{
    vr_event *e = malloc(sizeof(*e));
    pthread_mutex_init(&e->m, NULL);
    pthread_cond_init(&e->c, NULL);
    e->manual = manual;
    e->set = initial;
    return e;
}

void vr_event_free(void *p)
{
    vr_event *e = p;
    if (!e)
        return;
    pthread_cond_destroy(&e->c);
    pthread_mutex_destroy(&e->m);
    free(e);
}

void vr_event_set(void *p)
{
    vr_event *e = p;
    pthread_mutex_lock(&e->m);
    e->set = 1;
    pthread_cond_broadcast(&e->c);
    pthread_mutex_unlock(&e->m);
}

void vr_event_reset(void *p)
{
    vr_event *e = p;
    pthread_mutex_lock(&e->m);
    e->set = 0;
    pthread_mutex_unlock(&e->m);
}

/* timeout_ms < 0 waits forever. Returns 1 when signalled, 0 on timeout. */
int vr_event_wait(void *p, int timeout_ms)
{
    vr_event *e = p;
    int ok = 1;
    pthread_mutex_lock(&e->m);
    if (timeout_ms < 0) {
        while (!e->set)
            pthread_cond_wait(&e->c, &e->m);
    } else {
        /* pthread-embedded on the Vita takes absolute CLOCK_REALTIME */
        struct timespec ts;
        clock_gettime(CLOCK_REALTIME, &ts);
        ts.tv_sec += timeout_ms / 1000;
        ts.tv_nsec += (long)(timeout_ms % 1000) * 1000000L;
        if (ts.tv_nsec >= 1000000000L) {
            ts.tv_sec++;
            ts.tv_nsec -= 1000000000L;
        }
        while (!e->set)
            if (pthread_cond_timedwait(&e->c, &e->m, &ts) != 0)
                break;
        ok = e->set;
    }
    if (ok && !e->manual)
        e->set = 0;
    pthread_mutex_unlock(&e->m);
    return ok;
}

/* -------------------------------------------------------------- clock ---- */

/* DOS-packed local date/time, what FPC's FileDateToDateTime expects on
 * non-unix targets. newlib's localtime is unreliable here, so go through
 * the RTC. */
static int32_t dt_to_dos(const SceDateTime *d)
{
    if (d->year < 1980)
        return 0x00210000; /* 1980-01-01 */
    return ((int32_t)(d->year - 1980) << 25) | ((int32_t)d->month << 21) |
           ((int32_t)d->day << 16) | ((int32_t)d->hour << 11) |
           ((int32_t)d->minute << 5) | (d->second >> 1);
}

static int32_t unix_to_dos_local(time_t t)
{
    SceDateTime d;
    SceRtcTick utc, loc;
    sceRtcSetTime_t(&d, t);
    sceRtcGetTick(&d, &utc);
    sceRtcConvertUtcToLocalTime(&utc, &loc);
    sceRtcSetTick(&d, &loc);
    return dt_to_dos(&d);
}

/* Local time offset from UTC in seconds (system settings). */
int32_t vr_tz_seconds(void)
{
    SceRtcTick utc, loc;
    sceRtcGetCurrentTick(&utc);
    sceRtcConvertUtcToLocalTime(&utc, &loc);
    return (int32_t)(((int64_t)loc.tick - (int64_t)utc.tick) / 1000000);
}

/* out[8]: year, month, dow(0), day, hour, minute, second, millisecond */
void vr_local_time(uint16_t *out)
{
    SceDateTime d;
    sceRtcGetCurrentClockLocalTime(&d);
    out[0] = d.year;
    out[1] = d.month;
    out[2] = 0;
    out[3] = d.day;
    out[4] = d.hour;
    out[5] = d.minute;
    out[6] = d.second;
    out[7] = d.microsecond / 1000;
}

uint64_t vr_ticks_ms(void) { return sceKernelGetProcessTimeWide() / 1000; }
void vr_sleep_ms(unsigned ms) { sceKernelDelayThread(ms * 1000); }

/* -------------------------------------------------------------- files ---- */

int vr_errno(void) { return errno; }

/* FPC sysutils modes: fmOpenRead=0, fmOpenWrite=1, fmOpenReadWrite=2 */
int vr_file_open(const char *path, int mode)
{
    int fl;
    switch (mode & 3) {
    case 1: fl = O_WRONLY; break;
    case 2: fl = O_RDWR; break;
    default: fl = O_RDONLY; break;
    }
    return open(path, fl);
}

/* Truncating create. Vita3K can ignore O_TRUNC and keep stale bytes, so
 * remove a non-empty file first. */
int vr_file_create(const char *path)
{
    struct stat st;
    if (stat(path, &st) == 0 && S_ISREG(st.st_mode) && st.st_size > 0)
        unlink(path);
    return open(path, O_RDWR | O_CREAT | O_TRUNC, 0666);
}

/* RTL do_open: flags as in FPC's unix sysfile.inc */
int vr_file_open_rtl(const char *path, int flags)
{
    int fl;
    switch (flags & 3) {
    case 1: fl = O_WRONLY; break;
    case 2: fl = O_RDWR; break;
    default: fl = O_RDONLY; break;
    }
    if (flags & 0x1000)
        return vr_file_create(path); /* read/write, which covers Rewrite */
    if (flags & 0x100)
        fl |= O_APPEND | O_CREAT;
    return open(path, fl, 0666);
}

int vr_file_read(int fd, void *buf, int n) { return read(fd, buf, n); }
int vr_file_write(int fd, const void *buf, int n) { return write(fd, buf, n); }
int64_t vr_file_seek(int fd, int64_t off, int whence) { return lseek(fd, off, whence); }
void vr_file_close(int fd) { if (fd > 2) close(fd); }
int vr_file_truncate(int fd, int64_t size) { return ftruncate(fd, size) == 0; }

int64_t vr_file_size(int fd)
{
    struct stat st;
    if (fstat(fd, &st) != 0)
        return -1;
    return st.st_size;
}

int vr_file_delete(const char *p) { return unlink(p) == 0; }
int vr_file_rename(const char *a, const char *b) { return rename(a, b) == 0; }
int vr_mkdir(const char *p) { return mkdir(p, 0777) == 0 ? 0 : errno; }
int vr_chdir(const char *p) { return chdir(p) == 0 ? 0 : errno; }
int vr_getcwd(char *buf, int len) { return getcwd(buf, len) ? 0 : errno; }
int vr_rmdir(const char *p) { return rmdir(p) == 0 ? 0 : errno; }

int32_t vr_file_age(const char *path)
{
    struct stat st;
    if (stat(path, &st) != 0)
        return -1;
    return unix_to_dos_local(st.st_mtime);
}

int32_t vr_fd_age(int fd)
{
    struct stat st;
    if (fstat(fd, &st) != 0)
        return -1;
    return unix_to_dos_local(st.st_mtime);
}

/* Minimal POSIX stat for the BaseUnix shim. Returns 0 or -1 (errno set). */
typedef struct {
    uint32_t mode;
    uint32_t nlink;
    int64_t size;
    int64_t mtime;
} vr_stat_t;

static int vr_fill_stat(int r, const struct stat *st, vr_stat_t *out)
{
    if (r != 0)
        return -1;
    out->mode = st->st_mode;
    out->nlink = st->st_nlink;
    out->size = st->st_size;
    out->mtime = st->st_mtime;
    return 0;
}

int vr_stat(const char *path, vr_stat_t *out)
{
    struct stat st;
    return vr_fill_stat(stat(path, &st), &st, out);
}

int vr_fstat(int fd, vr_stat_t *out)
{
    struct stat st;
    return vr_fill_stat(fstat(fd, &st), &st, out);
}

/* -1 = missing, otherwise faDirectory ($10) or faArchive ($20). Device roots
 * like "ux0:" can fail stat(), so fall back to opendir. */
int vr_file_attr(const char *path)
{
    struct stat st;
    if (stat(path, &st) == 0)
        return S_ISDIR(st.st_mode) ? 0x10 : 0x20;
    DIR *d = opendir(path);
    if (d) {
        closedir(d);
        return 0x10;
    }
    return -1;
}

int64_t vr_disk_free(int total)
{
    SceIoDevInfo info;
    memset(&info, 0, sizeof(info));
    if (sceIoDevctl("ux0:", 0x3001, NULL, 0, &info, sizeof(info)) < 0)
        return -1;
    return total ? (int64_t)info.max_size : (int64_t)info.free_size;
}

/* ------------------------------------------------------------- search ---- */

typedef struct {
    DIR *dir;
    char base[512];
    char pattern[256];
} vr_find;

static int lower(int c) { return (c >= 'A' && c <= 'Z') ? c + 32 : c; }

/* Case-insensitive * and ? match (the Vita file system ignores case). */
static int wild_match(const char *p, const char *s)
{
    while (*p) {
        if (*p == '*') {
            while (*p == '*')
                p++;
            if (!*p)
                return 1;
            for (; *s; s++)
                if (wild_match(p, s))
                    return 1;
            return 0;
        }
        if (!*s)
            return 0;
        if (*p != '?' && lower(*p) != lower(*s))
            return 0;
        p++;
        s++;
    }
    return *s == 0;
}

/* Fills name/size/time/attr of the next match. Returns 0 on success. */
static int find_fill(vr_find *f, char *name, int name_len, int64_t *size, int32_t *time, int32_t *attr)
{
    struct dirent *e;
    while ((e = readdir(f->dir)) != NULL) {
        if (!wild_match(f->pattern, e->d_name))
            continue;
        if (strcmp(e->d_name, ".") == 0 || strcmp(e->d_name, "..") == 0)
            continue;
        char full[800];
        snprintf(full, sizeof(full), "%s%s", f->base, e->d_name);
        struct stat st;
        if (stat(full, &st) != 0)
            continue;
        snprintf(name, name_len, "%s", e->d_name);
        *size = S_ISDIR(st.st_mode) ? 0 : st.st_size;
        *time = unix_to_dos_local(st.st_mtime);
        *attr = S_ISDIR(st.st_mode) ? 0x10 : 0x20;
        return 0;
    }
    return 1;
}

/* path: "dir/pattern". Returns a handle or NULL, plus the first match. */
void *vr_find_first(const char *path, char *name, int name_len, int64_t *size, int32_t *time, int32_t *attr)
{
    vr_find *f = calloc(1, sizeof(*f));
    const char *slash = strrchr(path, '/');
    const char *colon = strrchr(path, ':');
    const char *cut = slash > colon ? slash : colon;
    if (cut) {
        size_t n = (size_t)(cut - path + 1);
        if (n >= sizeof(f->base))
            n = sizeof(f->base) - 1;
        memcpy(f->base, path, n);
        f->base[n] = 0;
        snprintf(f->pattern, sizeof(f->pattern), "%s", cut + 1);
    } else {
        strcpy(f->base, "./");
        snprintf(f->pattern, sizeof(f->pattern), "%s", path);
    }
    if (strcmp(f->pattern, "*.*") == 0)
        strcpy(f->pattern, "*");
    f->dir = opendir(f->base);
    if (!f->dir || find_fill(f, name, name_len, size, time, attr) != 0) {
        if (f->dir)
            closedir(f->dir);
        free(f);
        return NULL;
    }
    return f;
}

int vr_find_next(void *h, char *name, int name_len, int64_t *size, int32_t *time, int32_t *attr)
{
    return find_fill(h, name, name_len, size, time, attr);
}

void vr_find_close(void *h)
{
    vr_find *f = h;
    if (!f)
        return;
    if (f->dir)
        closedir(f->dir);
    free(f);
}

/* ---- dlopen/dlsym: dglOpenGL looks up GL entry points this way. There are no
 * shared libraries here; symbols come from a lookup hook that the GL backend
 * (vitaGL, phase 2) installs. Without one, every lookup fails cleanly. ---- */
typedef void *(*vr_proc_lookup_fn)(const char *name);
static vr_proc_lookup_fn vr_proc_lookup;

void vr_set_proc_lookup(vr_proc_lookup_fn fn) { vr_proc_lookup = fn; }

void *dlopen(const char *name, int flags)
{
    (void)name;
    (void)flags;
    return (void *)1;
}

int dlclose(void *lib)
{
    (void)lib;
    return 0;
}

void *dlsym(void *lib, const char *name)
{
    (void)lib;
    return vr_proc_lookup ? vr_proc_lookup(name) : NULL;
}
