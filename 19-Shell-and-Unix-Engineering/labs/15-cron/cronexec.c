/*
 * cronexec - run one crontab command field the way cronie's do_command.c child_process() does.
 *
 *   cronexec [-n] [-m MAILTO] [-u USER] [-H HOME] [-s SHELL] [-p PATH] [-e NAME=VALUE]... FIELD
 *
 * FIELD is the sixth field of a crontab line.  The job gets a from-scratch environment (SHELL,
 * HOME, LOGNAME, USER, PATH, then -e settings), a new session, stdin from a pipe, and stdout
 * and stderr joined on one pipe.  The text before the first unescaped % is run as SHELL -c
 * COMMAND and the text after it is fed to the job's stdin.  The captured output is printed,
 * followed by one report line: "[cronexec] status=S bytes=B mail=WHO".
 * This is a model for the lab; it does not change user ids and it does not send mail.
 */
#include <ctype.h>
#include <errno.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>

#define MAX_ENV 64

static int write_all(int fd, const char *buf, size_t len) {
  while (len > 0) {
    ssize_t n = write(fd, buf, len);
    if (n < 0) {
      if (errno == EINTR) {
        continue;
      }
      return -1;
    }
    buf += (size_t)n;
    len -= (size_t)n;
  }
  return 0;
}

/* Same walk as do_command.c: cut at the first unescaped %, turn \% into %, keep other backslashes. */
static char *split_command(char *cmd) {
  int escaped = 0;
  char *input_data;
  char *p;
  int ch;

  for (input_data = p = cmd; (ch = *input_data) != '\0'; input_data++, p++) {
    if (p != input_data) {
      *p = (char)ch;
    }
    if (escaped) {
      if (ch == '%') {
        *--p = (char)ch;
      }
      escaped = 0;
      continue;
    }
    if (ch == '\\') {
      escaped = 1;
      continue;
    }
    if (ch == '%') {
      *input_data++ = '\0';
      break;
    }
  }
  *p = '\0';
  return input_data;
}

/* Same translation as the data-feeding child: \% -> %, % -> newline, \x -> \x, final newline. */
static int feed_stdin(int fd, const char *input_data) {
  int need_newline = 0;
  int escaped = 0;
  int ch;
  char one;

  while ((ch = (unsigned char)*input_data++) != '\0') {
    if (escaped) {
      if (ch != '%') {
        if (write_all(fd, "\\", 1) < 0) {
          return -1;
        }
      }
    } else if (ch == '%') {
      ch = '\n';
    }
    if (!(escaped = (ch == '\\'))) {
      one = (char)ch;
      if (write_all(fd, &one, 1) < 0) {
        return -1;
      }
      need_newline = (ch != '\n');
    }
  }
  if (escaped && write_all(fd, "\\", 1) < 0) {
    return -1;
  }
  if (need_newline && write_all(fd, "\n", 1) < 0) {
    return -1;
  }
  return 0;
}

static int safe_mailto(const char *s) {
  static const char safe_delim[] = "@!:%-.,_+";
  int first = 1;

  for (; *s != '\0'; s++, first = 0) {
    if (isalnum((unsigned char)*s) || (!first && strchr(safe_delim, *s) != NULL)) {
      continue;
    }
    return 0;
  }
  return 1;
}

int main(int argc, char **argv) {
  const char *user = "lab";
  const char *home = "/";
  const char *shell = "/bin/sh";
  const char *path = "/usr/bin:/bin";
  const char *mailto = NULL;
  int mail_when_err = 0;
  char *extra[MAX_ENV];
  int nextra = 0;
  int opt;
  int i;

  while ((opt = getopt(argc, argv, "nm:u:H:s:p:e:")) != -1) {
    switch (opt) {
      case 'n':
        mail_when_err = 1;
        break;
      case 'm':
        mailto = optarg;
        break;
      case 'u':
        user = optarg;
        break;
      case 'H':
        home = optarg;
        break;
      case 's':
        shell = optarg;
        break;
      case 'p':
        path = optarg;
        break;
      case 'e':
        if (nextra >= MAX_ENV || strchr(optarg, '=') == NULL) {
          fprintf(stderr, "cronexec: bad -e %s\n", optarg);
          return 64;
        }
        extra[nextra++] = optarg;
        break;
      default:
        return 64;
    }
  }
  if (optind != argc - 1) {
    fprintf(stderr, "usage: cronexec [options] FIELD\n");
    return 64;
  }

  /* Environment: defaults first, crontab settings override all but LOGNAME and USER. */
  char *envp[MAX_ENV + 8];
  int nenv = 0;
  char buf_shell[4096];
  char buf_home[4096];
  char buf_path[4096];
  char buf_logname[256];
  char buf_user[256];
  const char *jobhome = home;
  const char *jobshell = shell;

  for (i = 0; i < nextra; i++) {
    if (strncmp(extra[i], "HOME=", 5) == 0) {
      jobhome = extra[i] + 5;
    } else if (strncmp(extra[i], "SHELL=", 6) == 0) {
      jobshell = extra[i] + 6;
    }
  }
  snprintf(buf_shell, sizeof buf_shell, "SHELL=%s", shell);
  snprintf(buf_home, sizeof buf_home, "HOME=%s", home);
  snprintf(buf_path, sizeof buf_path, "PATH=%s", path);
  snprintf(buf_logname, sizeof buf_logname, "LOGNAME=%s", user);
  snprintf(buf_user, sizeof buf_user, "USER=%s", user);
  envp[nenv++] = buf_shell;
  envp[nenv++] = buf_home;
  envp[nenv++] = buf_path;
  for (i = 0; i < nextra; i++) {
    if (strncmp(extra[i], "LOGNAME=", 8) == 0 || strncmp(extra[i], "USER=", 5) == 0) {
      continue;
    }
    envp[nenv++] = extra[i];
  }
  envp[nenv++] = buf_logname;
  envp[nenv++] = buf_user;
  envp[nenv] = NULL;

  char *cmd = strdup(argv[optind]);
  if (cmd == NULL) {
    return 70;
  }
  char *input_data = split_command(cmd);

  int stdin_pipe[2];
  int stdout_pipe[2];
  if (pipe(stdin_pipe) == -1 || pipe(stdout_pipe) == -1) {
    perror("cronexec: pipe");
    return 70;
  }

  signal(SIGPIPE, SIG_IGN);
  pid_t jobpid = fork();
  if (jobpid < 0) {
    perror("cronexec: fork");
    return 70;
  }
  if (jobpid == 0) {
    int fd;
    int fdmax = (int)sysconf(_SC_OPEN_MAX);

    setsid();
    signal(SIGPIPE, SIG_DFL);
    close(stdin_pipe[1]);
    close(stdout_pipe[0]);
    dup2(stdin_pipe[0], 0);
    dup2(stdout_pipe[1], 1);
    dup2(1, 2);
    if (fdmax > 10000) {
      fdmax = 10000;
    }
    for (fd = 3; fd < fdmax; fd++) {
      close(fd);
    }
    if (chdir(jobhome) != 0) {
      fprintf(stderr, "cronexec: chdir %s: %s\n", jobhome, strerror(errno));
      _exit(126);
    }
    execle(jobshell, jobshell, "-c", cmd, (char *)NULL, envp);
    fprintf(stderr, "cronexec: couldn't exec %s: %s\n", jobshell, strerror(errno));
    _exit(127);
  }

  close(stdin_pipe[0]);
  close(stdout_pipe[1]);

  /* A second child feeds stdin so a job that never reads it cannot block us. */
  if (*input_data != '\0') {
    pid_t feeder = fork();
    if (feeder == 0) {
      int rc;

      signal(SIGPIPE, SIG_DFL);
      close(stdout_pipe[0]);
      rc = feed_stdin(stdin_pipe[1], input_data);
      close(stdin_pipe[1]);
      _exit(rc < 0 ? 1 : 0);
    }
  }
  close(stdin_pipe[1]);

  char chunk[4096];
  long bytes = 0;
  int first = 1;
  ssize_t n;
  while ((n = read(stdout_pipe[0], chunk, sizeof chunk)) != 0) {
    if (n < 0) {
      if (errno == EINTR) {
        continue;
      }
      break;
    }
    /* cronie drops carriage returns after the first byte of output. */
    for (ssize_t k = 0; k < n; k++) {
      if (chunk[k] == '\r' && !first) {
        continue;
      }
      first = 0;
      bytes++;
      if (write_all(1, &chunk[k], 1) < 0) {
        return 70;
      }
    }
  }
  close(stdout_pipe[0]);

  int status = 0;
  while (waitpid(jobpid, &status, 0) < 0 && errno == EINTR) {
  }
  int code = WIFEXITED(status) ? WEXITSTATUS(status) : 128 + WTERMSIG(status);

  /* Mail decision, as in child_process(): output must exist, MAILTO defaults to the owner, an
   * empty MAILTO means none, an unsafe address is dropped, and -n mails only on failure. */
  const char *who = "none";
  if (bytes > 0) {
    const char *rcpt = (mailto == NULL) ? user : mailto;
    if (*rcpt != '\0' && safe_mailto(rcpt)) {
      who = rcpt;
    }
    if (mail_when_err && code == 0) {
      who = "none";
    }
  }
  printf("[cronexec] status=%d bytes=%ld mail=%s\n", code, bytes, who);
  return 0;
}
