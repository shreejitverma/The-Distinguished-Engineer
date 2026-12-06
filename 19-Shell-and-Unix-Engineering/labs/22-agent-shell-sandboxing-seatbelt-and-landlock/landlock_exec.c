/*
 * landlock_exec: enter a Landlock domain, then exec a command in it.  Linux only.
 *
 *   landlock_exec [-v] [-r DIR]... [-w DIR]... [-d FILE]...
 *                 [--no-bind-tcp] [--no-connect-tcp] [--layers N] [--no-nnp] -- CMD [ARG...]
 *
 *   -r DIR   read, list and execute beneath DIR
 *   -w DIR   every handled filesystem right beneath DIR
 *   -d FILE  read, write and truncate one file (for example /dev/null)
 *   --no-bind-tcp, --no-connect-tcp   handle that TCP right and allow no port (needs ABI >= 4)
 *   --layers N   enforce the same ruleset N times in a row, to reach the stacking limit
 *   --no-nnp     skip prctl(PR_SET_NO_NEW_PRIVS); restrict_self then needs CAP_SYS_ADMIN
 *   -v           print the ABI version and handled masks on stderr
 *
 * Fail closed: any error exits before exec, so CMD never runs un-sandboxed.
 * Exit status: 64 usage, 66 path error, 71 kernel refused, 78 not enforceable here.
 * The constants are copied from include/uapi/linux/landlock.h so the file builds without
 * recent kernel headers; the syscall numbers are the generic table's (444, 445, 446).
 */
#define _GNU_SOURCE
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#ifdef __linux__
#include <fcntl.h>
#include <stdint.h>
#include <sys/prctl.h>
#include <sys/syscall.h>

#ifndef SYS_landlock_create_ruleset
#define SYS_landlock_create_ruleset 444
#endif
#ifndef SYS_landlock_add_rule
#define SYS_landlock_add_rule 445
#endif
#ifndef SYS_landlock_restrict_self
#define SYS_landlock_restrict_self 446
#endif
#ifndef PR_SET_NO_NEW_PRIVS
#define PR_SET_NO_NEW_PRIVS 38
#endif

#define LL_CREATE_RULESET_VERSION (1U << 0)
#define LL_RULE_PATH_BENEATH 1
#define LL_FS_EXECUTE (1ULL << 0)
#define LL_FS_WRITE_FILE (1ULL << 1)
#define LL_FS_READ_FILE (1ULL << 2)
#define LL_FS_READ_DIR (1ULL << 3)
#define LL_FS_ABI1_ALL ((1ULL << 13) - 1)
#define LL_FS_REFER (1ULL << 13)
#define LL_FS_TRUNCATE (1ULL << 14)
#define LL_NET_BIND_TCP (1ULL << 0)
#define LL_NET_CONNECT_TCP (1ULL << 1)

struct ll_ruleset_attr {
  uint64_t handled_access_fs;
  uint64_t handled_access_net;
};

struct ll_path_beneath_attr {
  uint64_t allowed_access;
  int32_t parent_fd;
} __attribute__((packed));

enum rule_kind { RULE_READ, RULE_WRITE, RULE_DEVICE };
struct path_rule {
  enum rule_kind kind;
  const char *path;
};

static int usage(void) {
  fprintf(stderr, "usage: landlock_exec [-v] [-r DIR] [-w DIR] [-d FILE] [--no-bind-tcp] "
                  "[--no-connect-tcp] [--layers N] [--no-nnp] -- CMD [ARG...]\n");
  return 64;
}

int main(int argc, char **argv) {
  struct path_rule rules[64];
  int nrules = 0, verbose = 0, layers = 1, use_nnp = 1, i, cmd;
  uint64_t net = 0, fs, handled_fs;
  long abi;
  int ruleset_fd;
  struct ll_ruleset_attr attr;

  for (i = 1; i < argc; i++) {
    if (strcmp(argv[i], "--") == 0) {
      i++;
      break;
    } else if (strcmp(argv[i], "-v") == 0) {
      verbose = 1;
    } else if (strcmp(argv[i], "--no-bind-tcp") == 0) {
      net |= LL_NET_BIND_TCP;
    } else if (strcmp(argv[i], "--no-connect-tcp") == 0) {
      net |= LL_NET_CONNECT_TCP;
    } else if (strcmp(argv[i], "--no-nnp") == 0) {
      use_nnp = 0;
    } else if (strcmp(argv[i], "--layers") == 0 && i + 1 < argc) {
      layers = atoi(argv[++i]);
      if (layers < 1)
        return usage();
    } else if ((strcmp(argv[i], "-r") == 0 || strcmp(argv[i], "-w") == 0 ||
                strcmp(argv[i], "-d") == 0) &&
               i + 1 < argc) {
      if (nrules == (int)(sizeof rules / sizeof rules[0]))
        return usage();
      rules[nrules].kind = argv[i][1] == 'r' ? RULE_READ : argv[i][1] == 'w' ? RULE_WRITE : RULE_DEVICE;
      rules[nrules].path = argv[++i];
      nrules++;
    } else {
      return usage();
    }
  }
  if (i >= argc)
    return usage();
  cmd = i; /* argv[cmd] is CMD; i is reused by the loops below */

  abi = syscall(SYS_landlock_create_ruleset, NULL, 0, LL_CREATE_RULESET_VERSION);
  if (abi < 1) {
    fprintf(stderr, "landlock_exec: Landlock unavailable: %s\n", strerror(errno));
    return 71;
  }
  if (net != 0 && abi < 4) {
    fprintf(stderr, "landlock_exec: TCP rules need ABI 4, kernel has ABI %ld\n", abi);
    return 78;
  }

  handled_fs = LL_FS_ABI1_ALL;
  if (abi >= 2)
    handled_fs |= LL_FS_REFER;
  if (abi >= 3)
    handled_fs |= LL_FS_TRUNCATE;
  memset(&attr, 0, sizeof attr);
  attr.handled_access_fs = handled_fs;
  attr.handled_access_net = net;
  if (verbose)
    fprintf(stderr, "landlock_exec: abi=%ld handled_fs=0x%llx handled_net=0x%llx\n", abi,
            (unsigned long long)handled_fs, (unsigned long long)net);

  /* A 16-byte attr is accepted by kernels with a smaller struct only if the tail is zero. */
  ruleset_fd = (int)syscall(SYS_landlock_create_ruleset, &attr, net ? sizeof attr : sizeof attr.handled_access_fs, 0);
  if (ruleset_fd < 0) {
    fprintf(stderr, "landlock_exec: create_ruleset: %s\n", strerror(errno));
    return 71;
  }

  for (i = 0; i < nrules; i++) {
    struct ll_path_beneath_attr pb;
    int fd = open(rules[i].path, O_PATH | O_CLOEXEC);
    if (fd < 0) {
      fprintf(stderr, "landlock_exec: %s: %s\n", rules[i].path, strerror(errno));
      return 66;
    }
    switch (rules[i].kind) {
    case RULE_READ:
      fs = LL_FS_READ_FILE | LL_FS_READ_DIR | LL_FS_EXECUTE;
      break;
    case RULE_WRITE:
      fs = handled_fs;
      break;
    default:
      fs = LL_FS_READ_FILE | LL_FS_WRITE_FILE | (abi >= 3 ? LL_FS_TRUNCATE : 0);
      break;
    }
    pb.allowed_access = fs;
    pb.parent_fd = fd;
    if (syscall(SYS_landlock_add_rule, ruleset_fd, LL_RULE_PATH_BENEATH, &pb, 0) < 0) {
      fprintf(stderr, "landlock_exec: add_rule %s: %s\n", rules[i].path, strerror(errno));
      return 71;
    }
    close(fd);
  }

  if (use_nnp && prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0) < 0) {
    fprintf(stderr, "landlock_exec: no_new_privs: %s\n", strerror(errno));
    return 71;
  }
  for (i = 1; i <= layers; i++) {
    if (syscall(SYS_landlock_restrict_self, ruleset_fd, 0) < 0) {
      fprintf(stderr, "landlock_exec: restrict_self layer %d: %s\n", i, strerror(errno));
      return 71;
    }
  }
  close(ruleset_fd);
  execvp(argv[cmd], argv + cmd);
  fprintf(stderr, "landlock_exec: exec %s: %s\n", argv[cmd], strerror(errno));
  return 127;
}
#else
int main(void) {
  fprintf(stderr, "landlock_exec: Landlock is Linux only\n");
  return 78;
}
#endif
