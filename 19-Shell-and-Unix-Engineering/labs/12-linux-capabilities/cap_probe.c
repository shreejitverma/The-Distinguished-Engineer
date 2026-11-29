/*
 * cap_probe.c - exercise the Linux capability system calls an unprivileged process may use.
 * Part of 19-Shell-and-Unix-Engineering/12-Linux-System-Interfaces/Linux-Capabilities
 *
 *   cap_probe version     capget(2) version negotiation
 *   cap_probe sets        capget(2) against /proc/self/status
 *   cap_probe capset      the capset(2) subset rules, after dropping every capability
 *   cap_probe ambient     PR_CAP_AMBIENT rules, after dropping every capability
 *   cap_probe bset        the bounding set through PR_CAPBSET_READ and PR_CAPBSET_DROP
 *   cap_probe securebits  PR_SET_SECUREBITS needs CAP_SETPCAP
 *   cap_probe nnp         no_new_privs is sticky and survives execve(2)
 *   cap_probe keepcaps    SECBIT_KEEP_CAPS is cleared by execve(2)
 *   cap_probe userns      a new user namespace starts with a full set, then execve(2) as its root
 *
 * Every line is "key=value".  Every mode works for uid 0 and for an unprivileged user:
 * a mode that needs an empty capability set first drops all of its own.
 * Linux only; elsewhere every mode prints "unsupported".
 */
#define _GNU_SOURCE
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#if defined(__linux__)

#include <fcntl.h>
#include <linux/capability.h>
#include <linux/securebits.h>
#include <sched.h>
#include <sys/prctl.h>
#include <sys/syscall.h>
#include <sys/types.h>
#include <sys/wait.h>

typedef struct __user_cap_data_struct cap_data_t;

static const char *errname(int e)
{
    switch (e) {
    case 0: return "OK";
    case EPERM: return "EPERM";
    case EINVAL: return "EINVAL";
    case EACCES: return "EACCES";
    case ENOSPC: return "ENOSPC";
    case ENOSYS: return "ENOSYS";
    case EFAULT: return "EFAULT";
    case ESRCH: return "ESRCH";
    default: return "E-OTHER";
    }
}

static uint64_t join64(uint32_t lo, uint32_t hi)
{
    return ((uint64_t)hi << 32) | lo;
}

static long cap_get(cap_data_t d[2])
{
    struct __user_cap_header_struct h = { _LINUX_CAPABILITY_VERSION_3, 0 };
    return syscall(SYS_capget, &h, d);
}

static long cap_set(const cap_data_t d[2])
{
    struct __user_cap_header_struct h = { _LINUX_CAPABILITY_VERSION_3, 0 };
    return syscall(SYS_capset, &h, d);
}

/* Read "Key:\t<hex>" from /proc/self/status; return 0 and fill *out, or -1. */
static int proc_mask(const char *key, uint64_t *out)
{
    char line[256];
    size_t klen = strlen(key);
    FILE *f = fopen("/proc/self/status", "r");
    if (f == NULL)
        return -1;
    while (fgets(line, sizeof line, f) != NULL) {
        if (strncmp(line, key, klen) == 0 && line[klen] == ':') {
            *out = strtoull(line + klen + 1, NULL, 16);
            fclose(f);
            return 0;
        }
    }
    fclose(f);
    return -1;
}

static int last_cap(void)
{
    char buf[32];
    ssize_t n;
    int fd = open("/proc/sys/kernel/cap_last_cap", O_RDONLY | O_CLOEXEC);
    if (fd < 0)
        return -1;
    n = read(fd, buf, sizeof buf - 1);
    close(fd);
    if (n <= 0)
        return -1;
    buf[n] = '\0';
    return atoi(buf);
}

static int popcount_upto(uint64_t m, int last)
{
    int i, n = 0;
    for (i = 0; i <= last; i++)
        if ((m >> i) & 1)
            n++;
    return n;
}

/* Lowering is always allowed: empty effective, permitted, and inheritable sets. */
static int drop_all(void)
{
    cap_data_t d[2];
    memset(d, 0, sizeof d);
    return cap_set(d) == 0 ? 0 : -1;
}

static void print_sets(const char *prefix, const cap_data_t d[2])
{
    printf("%seff=%016llx %sprm=%016llx %sinh=%016llx\n", prefix,
           (unsigned long long)join64(d[0].effective, d[1].effective), prefix,
           (unsigned long long)join64(d[0].permitted, d[1].permitted), prefix,
           (unsigned long long)join64(d[0].inheritable, d[1].inheritable));
}

static int mode_version(void)
{
    struct __user_cap_header_struct h = { 0, 0 };
    cap_data_t d[2];
    long r;

    r = syscall(SYS_capget, &h, NULL);
    printf("null_data_ret=%ld null_data_preferred=0x%08x\n", r, (unsigned)h.version);

    h.version = 0;
    h.pid = 0;
    errno = 0;
    r = syscall(SYS_capget, &h, d);
    printf("with_data_ret=%ld with_data_errno=%s with_data_preferred=0x%08x\n", r,
           errname(errno), (unsigned)h.version);
    return 0;
}

static int mode_sets(void)
{
    cap_data_t d[2];
    uint64_t pe, pp, pi, bnd, amb, nnp;
    uint64_t ke, kp, ki;

    if (cap_get(d) != 0) {
        printf("capget=%s\n", errname(errno));
        return 1;
    }
    print_sets("", d);
    ke = join64(d[0].effective, d[1].effective);
    kp = join64(d[0].permitted, d[1].permitted);
    ki = join64(d[0].inheritable, d[1].inheritable);
    if (proc_mask("CapEff", &pe) || proc_mask("CapPrm", &pp) || proc_mask("CapInh", &pi) ||
        proc_mask("CapBnd", &bnd) || proc_mask("CapAmb", &amb) || proc_mask("NoNewPrivs", &nnp)) {
        printf("proc=unreadable\n");
        return 1;
    }
    printf("proc_eff=%016llx proc_prm=%016llx proc_inh=%016llx\n", (unsigned long long)pe,
           (unsigned long long)pp, (unsigned long long)pi);
    printf("proc_bnd=%016llx proc_amb=%016llx\n", (unsigned long long)bnd, (unsigned long long)amb);
    printf("match=%s\n", (pe == ke && pp == kp && pi == ki) ? "yes" : "no");
    printf("uid=%ld\n", (long)geteuid());
    return 0;
}

static int mode_capset(void)
{
    cap_data_t before[2], d[2], after[2];
    uint64_t prm0;
    long r;

    if (cap_get(before) != 0)
        return 1;
    prm0 = join64(before[0].permitted, before[1].permitted);
    printf("had_permitted=%s\n", prm0 != 0 ? "yes" : "no");

    printf("drop_all=%s\n", drop_all() == 0 ? "OK" : "FAILED");
    if (cap_get(after) != 0)
        return 1;
    print_sets("after_", after);

    /* grow the permitted set: not allowed, whatever the uid */
    memset(d, 0, sizeof d);
    d[0].permitted = 1U << CAP_NET_RAW;
    errno = 0;
    r = cap_set(d);
    printf("grow_permitted=%s\n", r == 0 ? "OK" : errname(errno));

    /* effective must be a subset of permitted */
    memset(d, 0, sizeof d);
    d[0].effective = 1U << CAP_NET_RAW;
    errno = 0;
    r = cap_set(d);
    printf("effective_not_in_permitted=%s\n", r == 0 ? "OK" : errname(errno));

    /* without CAP_SETPCAP the inheritable set can only come from inheritable | permitted */
    memset(d, 0, sizeof d);
    d[0].inheritable = 1U << CAP_NET_RAW;
    errno = 0;
    r = cap_set(d);
    printf("grow_inheritable=%s\n", r == 0 ? "OK" : errname(errno));

    /* a dropped permitted capability is gone for good */
    if (prm0 != 0) {
        memset(d, 0, sizeof d);
        d[0].permitted = (uint32_t)(prm0 & 0xffffffffU);
        d[1].permitted = (uint32_t)(prm0 >> 32);
        errno = 0;
        r = cap_set(d);
        printf("restore=%s\n", r == 0 ? "OK" : errname(errno));
    } else {
        printf("restore=n/a\n");
    }
    return 0;
}

static int mode_ambient(void)
{
    int last = last_cap();
    long r;

    if (drop_all() != 0)
        return 1;
    errno = 0;
    r = prctl(PR_CAP_AMBIENT, PR_CAP_AMBIENT_RAISE, CAP_NET_RAW, 0, 0);
    printf("raise=%s\n", r == 0 ? "OK" : errname(errno));
    errno = 0;
    r = prctl(PR_CAP_AMBIENT, PR_CAP_AMBIENT_IS_SET, CAP_NET_RAW, 0, 0);
    printf("is_set=%ld\n", r);
    errno = 0;
    r = prctl(PR_CAP_AMBIENT, PR_CAP_AMBIENT_IS_SET, last + 1, 0, 0);
    printf("is_set_beyond_last=%s\n", r >= 0 ? "OK" : errname(errno));
    errno = 0;
    r = prctl(PR_CAP_AMBIENT, PR_CAP_AMBIENT_CLEAR_ALL, 0, 0, 0);
    printf("clear_all=%s\n", r == 0 ? "OK" : errname(errno));
    return 0;
}

static int mode_bset(void)
{
    int last = last_cap();
    int i, count = 0;
    uint64_t bnd;
    long r;

    if (last < 0 || proc_mask("CapBnd", &bnd) != 0)
        return 1;
    for (i = 0; i <= last; i++)
        if (prctl(PR_CAPBSET_READ, i, 0, 0, 0) == 1)
            count++;
    printf("last_cap=%d bset_count=%d proc_bnd_count=%d\n", last, count, popcount_upto(bnd, last));
    errno = 0;
    r = prctl(PR_CAPBSET_READ, last + 1, 0, 0, 0);
    printf("read_beyond_last=%s\n", r >= 0 ? "OK" : errname(errno));

    if (drop_all() != 0)
        return 1;
    errno = 0;
    r = prctl(PR_CAPBSET_DROP, CAP_NET_RAW, 0, 0, 0);
    printf("drop_without_setpcap=%s\n", r == 0 ? "OK" : errname(errno));
    return 0;
}

static int mode_securebits(void)
{
    long r;

    if (drop_all() != 0)
        return 1;
    errno = 0;
    r = prctl(PR_SET_SECUREBITS, SECBIT_NOROOT, 0, 0, 0);
    printf("set_noroot_without_setpcap=%s\n", r == 0 ? "OK" : errname(errno));
    return 0;
}

static int reexec(const char *mode)
{
    char *argv[3];
    fflush(stdout);
    argv[0] = (char *)"cap_probe";
    argv[1] = (char *)mode;
    argv[2] = NULL;
    execv("/proc/self/exe", argv);
    printf("reexec=%s\n", errname(errno));
    return 1;
}

static int mode_nnp(void)
{
    uint64_t proc_nnp = 99;
    long r;

    printf("get_before_set=%d\n", (int)prctl(PR_GET_NO_NEW_PRIVS, 0, 0, 0, 0));
    r = prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0);
    printf("set=%s\n", r == 0 ? "OK" : errname(errno));
    printf("get_after_set=%d\n", (int)prctl(PR_GET_NO_NEW_PRIVS, 0, 0, 0, 0));
    if (proc_mask("NoNewPrivs", &proc_nnp) != 0)
        proc_nnp = 99;
    printf("proc_nnp=%llu\n", (unsigned long long)proc_nnp);
    errno = 0;
    r = prctl(PR_SET_NO_NEW_PRIVS, 0, 0, 0, 0);
    printf("unset=%s\n", r == 0 ? "OK" : errname(errno));
    return reexec("nnp-child");
}

static int mode_nnp_child(void)
{
    printf("get_after_exec=%d\n", (int)prctl(PR_GET_NO_NEW_PRIVS, 0, 0, 0, 0));
    return 0;
}

static int mode_keepcaps(void)
{
    long r;

    printf("get_before_set=%d\n", (int)prctl(PR_GET_KEEPCAPS, 0, 0, 0, 0));
    r = prctl(PR_SET_KEEPCAPS, 1, 0, 0, 0);
    printf("set=%s\n", r == 0 ? "OK" : errname(errno));
    printf("get_after_set=%d\n", (int)prctl(PR_GET_KEEPCAPS, 0, 0, 0, 0));
    return reexec("keepcaps-child");
}

static int mode_keepcaps_child(void)
{
    printf("get_after_exec=%d\n", (int)prctl(PR_GET_KEEPCAPS, 0, 0, 0, 0));
    return 0;
}

static int write_file(const char *path, const char *text)
{
    int fd = open(path, O_WRONLY | O_CLOEXEC);
    ssize_t n;
    if (fd < 0)
        return -1;
    n = write(fd, text, strlen(text));
    close(fd);
    return n < 0 ? -1 : 0;
}

/* Child side of the user namespace demonstration. */
static int userns_child(uid_t uid, gid_t gid)
{
    char map[64];
    cap_data_t d[2];

    if (unshare(CLONE_NEWUSER) != 0) {
        printf("userns=denied errno=%s\n", errname(errno));
        return 0;
    }
    if (cap_get(d) != 0)
        return 1;
    print_sets("unshared_", d);
    if (write_file("/proc/self/setgroups", "deny") != 0) {
        printf("userns=partial step=setgroups errno=%s\n", errname(errno));
        return 1;
    }
    snprintf(map, sizeof map, "0 %lu 1\n", (unsigned long)gid);
    if (write_file("/proc/self/gid_map", map) != 0) {
        printf("userns=partial step=gid_map errno=%s\n", errname(errno));
        return 1;
    }
    snprintf(map, sizeof map, "0 %lu 1\n", (unsigned long)uid);
    if (write_file("/proc/self/uid_map", map) != 0) {
        printf("userns=partial step=uid_map errno=%s\n", errname(errno));
        return 1;
    }
    printf("userns=ok\n");
    return reexec("userns-child");
}

static int mode_userns(void)
{
    cap_data_t before[2], after[2];
    uint64_t eff_before, eff_after;
    int status = 0;
    pid_t pid;

    if (cap_get(before) != 0)
        return 1;
    fflush(stdout);
    pid = fork();
    if (pid < 0)
        return 1;
    if (pid == 0)
        _exit(userns_child(geteuid(), getegid()));
    if (waitpid(pid, &status, 0) < 0)
        return 1;
    printf("child_exit=%d\n", WIFEXITED(status) ? WEXITSTATUS(status) : 255);
    if (cap_get(after) != 0)
        return 1;
    eff_before = join64(before[0].effective, before[1].effective);
    eff_after = join64(after[0].effective, after[1].effective);
    printf("parent_effective_unchanged=%s\n", eff_before == eff_after ? "yes" : "no");
    return 0;
}

static int mode_userns_child(void)
{
    uint64_t eff, prm, inh, bnd, amb;

    if (proc_mask("CapEff", &eff) || proc_mask("CapPrm", &prm) || proc_mask("CapInh", &inh) ||
        proc_mask("CapBnd", &bnd) || proc_mask("CapAmb", &amb))
        return 1;
    printf("exec_uid=%ld\n", (long)geteuid());
    printf("exec_eff=%016llx exec_prm=%016llx exec_inh=%016llx exec_bnd=%016llx exec_amb=%016llx\n",
           (unsigned long long)eff, (unsigned long long)prm, (unsigned long long)inh,
           (unsigned long long)bnd, (unsigned long long)amb);
    printf("exec_eff_equals_bnd=%s\n", eff == bnd ? "yes" : "no");
    printf("exec_eff_equals_prm=%s\n", eff == prm ? "yes" : "no");
    return 0;
}

int main(int argc, char **argv)
{
    const char *m = argc > 1 ? argv[1] : "";

    setvbuf(stdout, NULL, _IOLBF, 0);
    if (strcmp(m, "version") == 0) return mode_version();
    if (strcmp(m, "sets") == 0) return mode_sets();
    if (strcmp(m, "capset") == 0) return mode_capset();
    if (strcmp(m, "ambient") == 0) return mode_ambient();
    if (strcmp(m, "bset") == 0) return mode_bset();
    if (strcmp(m, "securebits") == 0) return mode_securebits();
    if (strcmp(m, "nnp") == 0) return mode_nnp();
    if (strcmp(m, "nnp-child") == 0) return mode_nnp_child();
    if (strcmp(m, "keepcaps") == 0) return mode_keepcaps();
    if (strcmp(m, "keepcaps-child") == 0) return mode_keepcaps_child();
    if (strcmp(m, "userns") == 0) return mode_userns();
    if (strcmp(m, "userns-child") == 0) return mode_userns_child();
    fprintf(stderr, "usage: cap_probe version|sets|capset|ambient|bset|securebits|nnp|keepcaps|userns\n");
    return 2;
}

#else /* not Linux: capabilities are a Linux interface */

int main(int argc, char **argv)
{
    (void)argc;
    (void)argv;
    printf("unsupported\n");
    return 0;
}

#endif
