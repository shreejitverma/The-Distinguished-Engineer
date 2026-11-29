/* _GNU_SOURCE exposes F_OFD_SETLK in glibc and musl; it is harmless elsewhere. */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>

/*
 * fd_lock: minimal helper to test kernel file locks on a descriptor.
 *
 * Usage:
 *   fd_lock [-b] [-r] <flock|fcntl|ofd> <filepath> <command> [args...]
 *
 * Opens <filepath> (creating it), moves the descriptor to fd 9 (the `exec 9>file`
 * idiom of shell scripts), takes an exclusive lock of the named kind on it
 * (non-blocking unless -b), and execs <command>.
 * Descriptor 9 is deliberately left inheritable, so the command and every child
 * it starts keep the lock alive.
 *
 *   flock - flock(2): the lock belongs to the open file description.
 *   fcntl - fcntl(F_SETLK): a POSIX process-owned record lock.
 *   ofd   - fcntl(F_OFD_SETLK): an open-file-description-owned record lock.
 *   -b    - block until the lock is free (the "queue" policy) instead of failing
 *           at once with BUSY (the "drop" policy).
 *   -r    - after locking, open and close a second descriptor on the same
 *           file, the way a library or a log reader might.
 *
 * Exit status: 75 (EX_TEMPFAIL) and "BUSY" on stderr when another holder has
 * the lock; 76 and "UNSUPPORTED" when the lock kind does not exist on this
 * system (F_OFD_SETLK missing); 127 when exec fails; 1 for other errors.
 */

#define LOCK_FD 9

enum lock_result { LOCK_OK, LOCK_BUSY, LOCK_ERROR, LOCK_UNSUPPORTED };

static void write_err(const char *msg) {
  size_t len = strlen(msg);
  ssize_t written = write(STDERR_FILENO, msg, len);
  if (written < 0) {
    /* stderr is gone; there is nowhere left to report that. */
  }
}

static enum lock_result lock_record(int fd, int cmd) {
  struct flock fl;
  memset(&fl, 0, sizeof(fl));
  fl.l_type = F_WRLCK;
  fl.l_whence = SEEK_SET;
  fl.l_start = 0;
  fl.l_len = 0; /* the whole file */
  while (fcntl(fd, cmd, &fl) != 0) {
    if (errno == EINTR) {
      continue; /* only the blocking commands can be interrupted */
    }
    if (errno == EACCES || errno == EAGAIN) {
      return LOCK_BUSY;
    }
    return LOCK_ERROR;
  }
  return LOCK_OK;
}

static enum lock_result take_lock(int fd, const char *kind, int block) {
  if (strcmp(kind, "flock") == 0) {
    while (flock(fd, block ? LOCK_EX : (LOCK_EX | LOCK_NB)) != 0) {
      if (errno == EINTR) {
        continue;
      }
      return (errno == EWOULDBLOCK || errno == EAGAIN) ? LOCK_BUSY : LOCK_ERROR;
    }
    return LOCK_OK;
  }
  if (strcmp(kind, "fcntl") == 0) {
    return lock_record(fd, block ? F_SETLKW : F_SETLK);
  }
  if (strcmp(kind, "ofd") == 0) {
#ifdef F_OFD_SETLK
    return lock_record(fd, block ? F_OFD_SETLKW : F_OFD_SETLK);
#else
    (void)block;
    return LOCK_UNSUPPORTED;
#endif
  }
  errno = EINVAL;
  return LOCK_ERROR;
}

int main(int argc, char *argv[]) {
  int reopen = 0;
  int block = 0;
  int arg = 1;

  while (arg < argc && (strcmp(argv[arg], "-r") == 0 || strcmp(argv[arg], "-b") == 0)) {
    if (strcmp(argv[arg], "-r") == 0) {
      reopen = 1;
    } else {
      block = 1;
    }
    arg++;
  }
  if (argc - arg < 3) {
    write_err("Usage: fd_lock [-b] [-r] <flock|fcntl|ofd> <filepath> <command> [args...]\n");
    return 1;
  }

  const char *kind = argv[arg];
  const char *path = argv[arg + 1];
  char **cmd_argv = &argv[arg + 2];

  int fd = open(path, O_RDWR | O_CREAT, 0666);
  if (fd < 0) {
    perror("open");
    return 1;
  }

  if (fd != LOCK_FD) {
    /* Move the descriptor before locking: closing any descriptor of the file after a
     * POSIX record lock is taken would drop that lock. */
    if (dup2(fd, LOCK_FD) < 0) {
      perror("dup2");
      return 1;
    }
    close(fd);
    fd = LOCK_FD;
  }

  switch (take_lock(fd, kind, block)) {
  case LOCK_OK:
    break;
  case LOCK_BUSY:
    write_err("BUSY\n");
    return 75;
  case LOCK_UNSUPPORTED:
    write_err("UNSUPPORTED\n");
    return 76;
  case LOCK_ERROR:
  default:
    perror(kind);
    return 1;
  }

  if (reopen) {
    int second = open(path, O_RDONLY);
    if (second < 0) {
      perror("reopen");
      return 1;
    }
    close(second);
  }

  /* The locked descriptor stays open across exec: the command holds the lock. */
  execvp(cmd_argv[0], cmd_argv);
  perror("execvp");
  return 127;
}
