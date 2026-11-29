/*
 * tsh: the shell of Ritchie and Thompson, "The UNIX Time-Sharing System", section 6.5, in C.
 *
 * The loop is the paper's: read a line, fork, the child makes the standard descriptors refer to
 * the named files and execs the command, the parent waits.
 * Redirection uses the paper's trick: close descriptor 0 or 1, then open the file, relying on the
 * rule that the lowest unused descriptor is assigned (POSIX.1-2024 XSH 2.6).
 * Supported: words separated by blanks, "<file", ">file", ">>file", "|", ";", "&", and the
 * builtin "cd". Not supported: quoting, parentheses, "2>&1", variables, globbing.
 * Command search is the paper's (the name as given, then "/bin/" + name); -p uses PATH instead.
 * Differences from a real shell, all for lab hygiene: stdin is read one byte at a time so a child
 * that shares stdin never loses data, at end of input tsh waits for background children, and a
 * 30-second alarm stops a hung test.
 */
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

#define MAXWORDS 32
#define MAXCMDS 8
#define LINELEN 4096

struct cmd {
  char *argv[MAXWORDS + 1];
  char *in;
  char *out;
  int append;
};

static int use_path;

/* Make descriptor TARGET refer to PATH: close it, open, and insist on getting TARGET back. */
static void reopen(int target, const char *path, int flags)
{
  int fd;

  close(target);
  fd = open(path, flags, 0666);
  if (fd < 0) {
    fprintf(stderr, "tsh: %s: %s\n", path, strerror(errno));
    _exit(1);
  }
  if (fd != target) {
    fprintf(stderr, "tsh: lowest-unused-descriptor rule violated: %d != %d\n", fd, target);
    _exit(1);
  }
}

/* Make descriptor TARGET a copy of FD, again by closing TARGET first. */
static void refd(int target, int fd)
{
  close(target);
  if (dup(fd) != target) {
    fprintf(stderr, "tsh: dup did not return descriptor %d\n", target);
    _exit(1);
  }
}

static void run_exec(struct cmd *c)
{
  char path[LINELEN];

  if (use_path) {
    execvp(c->argv[0], c->argv);
  } else {
    execv(c->argv[0], c->argv);
    if (strchr(c->argv[0], '/') == NULL) {
      snprintf(path, sizeof path, "/bin/%s", c->argv[0]);
      execv(path, c->argv);
    }
  }
  fprintf(stderr, "tsh: %s: not found\n", c->argv[0]);
  _exit(127);
}

static pid_t spawn(struct cmd *c, int i, int n, int pp[][2])
{
  pid_t pid;
  int k;

  pid = fork();
  if (pid < 0)
    fprintf(stderr, "tsh: fork: %s\n", strerror(errno));
  if (pid != 0)
    return pid;
  if (i > 0)
    refd(0, pp[i - 1][0]);
  if (i < n - 1)
    refd(1, pp[i][1]);
  for (k = 0; k < n - 1; k++) {
    close(pp[k][0]);
    close(pp[k][1]);
  }
  if (c->in != NULL)
    reopen(0, c->in, O_RDONLY);
  if (c->out != NULL)
    reopen(1, c->out, O_WRONLY | O_CREAT | (c->append ? O_APPEND : O_TRUNC));
  run_exec(c);
  return 0;
}

static char *next_word(char **sp)
{
  char *s = *sp;
  char *w;

  while (*s == ' ' || *s == '\t')
    s++;
  if (*s == '\0') {
    *sp = s;
    return NULL;
  }
  w = s;
  while (*s != '\0' && *s != ' ' && *s != '\t')
    s++;
  if (*s != '\0')
    *s++ = '\0';
  *sp = s;
  return w;
}

static int parse(char *s, struct cmd *c)
{
  char *w;
  int argc = 0;

  memset(c, 0, sizeof *c);
  while ((w = next_word(&s)) != NULL) {
    if (w[0] == '<' || w[0] == '>') {
      char op = w[0];
      char *name = w + 1;

      if (op == '>' && *name == '>') {
        c->append = 1;
        name++;
      }
      if (*name == '\0')
        name = next_word(&s);
      if (name == NULL) {
        fprintf(stderr, "tsh: missing file name after %c\n", op);
        return -1;
      }
      if (op == '<')
        c->in = name;
      else
        c->out = name;
    } else if (argc < MAXWORDS) {
      c->argv[argc++] = w;
    }
  }
  c->argv[argc] = NULL;
  return argc;
}

static void run_pipeline(char *s, int background)
{
  struct cmd cmds[MAXCMDS];
  pid_t pids[MAXCMDS];
  int pp[MAXCMDS][2];
  int n = 0;
  int i;
  char *bar;

  for (;;) {
    int argc;

    bar = strchr(s, '|');
    if (bar != NULL)
      *bar = '\0';
    if (n == MAXCMDS) {
      fprintf(stderr, "tsh: pipeline too long\n");
      return;
    }
    argc = parse(s, &cmds[n]);
    if (argc < 0)
      return;
    if (argc == 0) {
      if (n == 0 && bar == NULL)
        return;
      fprintf(stderr, "tsh: empty command in pipeline\n");
      return;
    }
    n++;
    if (bar == NULL)
      break;
    s = bar + 1;
  }
  if (n == 1 && strcmp(cmds[0].argv[0], "cd") == 0) {
    if (cmds[0].argv[1] == NULL || chdir(cmds[0].argv[1]) < 0)
      fprintf(stderr, "tsh: cd: %s\n", strerror(errno));
    return;
  }
  for (i = 0; i < n - 1; i++) {
    if (pipe(pp[i]) < 0) {
      fprintf(stderr, "tsh: pipe: %s\n", strerror(errno));
      return;
    }
  }
  for (i = 0; i < n; i++)
    pids[i] = spawn(&cmds[i], i, n, pp);
  for (i = 0; i < n - 1; i++) {
    close(pp[i][0]);
    close(pp[i][1]);
  }
  if (background) {
    fprintf(stderr, "%d\n", (int)pids[n - 1]);
    return;
  }
  for (i = 0; i < n; i++) {
    if (pids[i] > 0)
      waitpid(pids[i], NULL, 0);
  }
}

static void run_line(char *line)
{
  char *p = line;

  while (*p != '\0') {
    char *start = p;
    char term;

    while (*p != '\0' && *p != ';' && *p != '&')
      p++;
    term = *p;
    if (term != '\0')
      *p++ = '\0';
    run_pipeline(start, term == '&');
  }
}

static int read_line(char *buf, size_t size)
{
  size_t len = 0;
  char ch;
  ssize_t r;

  for (;;) {
    r = read(0, &ch, 1);
    if (r < 0 && errno == EINTR)
      continue;
    if (r <= 0)
      break;
    if (ch == '\n')
      break;
    if (len + 1 < size)
      buf[len++] = ch;
  }
  buf[len] = '\0';
  return (r <= 0 && len == 0) ? -1 : 0;
}

int main(int argc, char **argv)
{
  char line[LINELEN];

  if (argc > 1 && strcmp(argv[1], "-p") == 0)
    use_path = 1;
  alarm(30);
  while (read_line(line, sizeof line) == 0) {
    while (waitpid(-1, NULL, WNOHANG) > 0)
      ;
    run_line(line);
  }
  while (wait(NULL) > 0 || errno == EINTR)
    ;
  return 0;
}
