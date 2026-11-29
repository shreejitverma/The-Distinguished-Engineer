/*
 * tinysh.c - a teaching shell: lexer, parser, expander, redirections, pipelines, exit status.
 *
 * Non-interactive only: -c STRING, a script file, or standard input.
 * Supported: words with '...' "..." and backslash quoting; $? $$ $NAME ${NAME};
 * NAME=value prefixes; ! pipelines; | && || ; and newline; < > >> n> n< n>&m n<&m n>&-;
 * builtins : cd exit export set(-o pipefail) and :
 * Omitted on purpose: & and job control, here-documents, functions, field splitting,
 * pathname expansion, command substitution, control structures, traps, interactive mode.
 * Every variable is an exported environment variable (a deliberate simplification).
 */
#define _POSIX_C_SOURCE 200809L
#include <ctype.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>

#define MAXW 256 /* words per command */
#define MAXR 16 /* redirections per command */
#define MAXC 16 /* commands per pipeline */
#define MAXP 64 /* pipelines per input line */
#define SAVE_FD_BASE 10 /* saved descriptors live at 10 and up, as in bash redir.c */

enum kind { K_WORD, K_PIPE, K_ANDIF, K_ORIF, K_SEMI, K_NL, K_LESS, K_GREAT, K_DGREAT, K_LESSAND, K_GREATAND };

struct tok {
  enum kind kind;
  int fd; /* explicit descriptor of a redirection, or -1 */
  char *text; /* raw word text, quotes still in place */
};

struct redir {
  enum kind kind;
  int fd;
  char *target;
};

struct cmd {
  char *w[MAXW];
  int nw;
  struct redir r[MAXR];
  int nr;
};

struct pipeline {
  struct cmd c[MAXC];
  int nc;
  int negate;
  enum kind op; /* how this pipeline joins the previous one */
};

struct undo {
  int fd;
  int saved; /* -1: the descriptor was closed before */
};

struct undolist {
  struct undo u[MAXR];
  int n;
};

struct expanded {
  char *w[MAXW + 1];
  int n;
  int nass; /* leading NAME=value words */
};

extern char **environ;
static int last_status;
static int pipefail_opt;
static pid_t shell_pid;
static int in_child; /* set in forked children: leave with _exit so no stdio state is touched */

static void fatal(const char *msg)
{
  fprintf(stderr, "tinysh: %s\n", msg);
  exit(2);
}

/* ---------- lexer ---------- */

static int is_name_start(int c)
{
  return isalpha(c) || c == '_';
}

static int is_name_char(int c)
{
  return isalnum(c) || c == '_';
}

static int is_op_char(int c)
{
  return c == '|' || c == '&' || c == ';' || c == '<' || c == '>' || c == '\n';
}

static int add_tok(struct tok **v, size_t *n, size_t *cap, enum kind kind, int fd, char *text)
{
  if (*n == *cap) {
    size_t ncap = *cap ? *cap * 2 : 64;
    struct tok *nv = realloc(*v, ncap * sizeof **v);
    if (nv == NULL)
      fatal("out of memory");
    *v = nv;
    *cap = ncap;
  }
  (*v)[*n].kind = kind;
  (*v)[*n].fd = fd;
  (*v)[*n].text = text;
  (*n)++;
  return 0;
}

/* Find the end of the word starting at s (quotes honored); NULL on an unterminated quote. */
static const char *word_end(const char *s)
{
  while (*s != '\0' && !isblank((unsigned char)*s) && !is_op_char((unsigned char)*s)) {
    if (*s == '\\' && s[1] != '\0') {
      s += 2;
    } else if (*s == '\'') {
      s = strchr(s + 1, '\'');
      if (s == NULL)
        return NULL;
      s++;
    } else if (*s == '"') {
      s++;
      while (*s != '"') {
        if (*s == '\0')
          return NULL;
        s += (*s == '\\' && s[1] != '\0') ? 2 : 1;
      }
      s++;
    } else {
      s++;
    }
  }
  return s;
}

static int lex(const char *s, struct tok **out, size_t *nout)
{
  struct tok *v = NULL;
  size_t n = 0, cap = 0;

  for (;;) {
    int fd = -1;
    const char *p;

    while (*s == ' ' || *s == '\t')
      s++;
    if (*s == '\0')
      break;
    if (*s == '#') {
      while (*s != '\0' && *s != '\n')
        s++;
      continue;
    }
    p = s;
    if (isdigit((unsigned char)*p)) {
      while (isdigit((unsigned char)*p))
        p++;
      if (*p == '<' || *p == '>')
        fd = atoi(s);
      else
        p = s;
    }
    switch (*p) {
    case '\n':
      add_tok(&v, &n, &cap, K_NL, -1, NULL);
      s = p + 1;
      continue;
    case ';':
      add_tok(&v, &n, &cap, K_SEMI, -1, NULL);
      s = p + 1;
      continue;
    case '|':
      if (p[1] == '|') {
        add_tok(&v, &n, &cap, K_ORIF, -1, NULL);
        s = p + 2;
      } else {
        add_tok(&v, &n, &cap, K_PIPE, -1, NULL);
        s = p + 1;
      }
      continue;
    case '&':
      if (p[1] == '&') {
        add_tok(&v, &n, &cap, K_ANDIF, -1, NULL);
        s = p + 2;
        continue;
      }
      fprintf(stderr, "tinysh: syntax error: '&' (background jobs) is not supported\n");
      goto fail;
    case '<':
      if (p[1] == '&') {
        add_tok(&v, &n, &cap, K_LESSAND, fd < 0 ? 0 : fd, NULL);
        s = p + 2;
      } else {
        add_tok(&v, &n, &cap, K_LESS, fd < 0 ? 0 : fd, NULL);
        s = p + 1;
      }
      continue;
    case '>':
      if (p[1] == '>') {
        add_tok(&v, &n, &cap, K_DGREAT, fd < 0 ? 1 : fd, NULL);
        s = p + 2;
      } else if (p[1] == '&') {
        add_tok(&v, &n, &cap, K_GREATAND, fd < 0 ? 1 : fd, NULL);
        s = p + 2;
      } else {
        add_tok(&v, &n, &cap, K_GREAT, fd < 0 ? 1 : fd, NULL);
        s = p + 1;
      }
      continue;
    default: {
      const char *e = word_end(s);
      char *text;
      if (e == NULL) {
        fprintf(stderr, "tinysh: syntax error: unterminated quote\n");
        goto fail;
      }
      text = strndup(s, (size_t)(e - s));
      if (text == NULL)
        fatal("out of memory");
      add_tok(&v, &n, &cap, K_WORD, -1, text);
      s = e;
    }
    }
  }
  *out = v;
  *nout = n;
  return 0;
fail:
  for (size_t i = 0; i < n; i++)
    free(v[i].text);
  free(v);
  return -1;
}

/* ---------- parser ---------- */

static int syntax(const char *what)
{
  fprintf(stderr, "tinysh: syntax error: %s\n", what);
  return -1;
}

static int parse_cmd(const struct tok *t, size_t n, size_t *ip, struct cmd *c)
{
  size_t i = *ip;

  memset(c, 0, sizeof *c);
  while (i < n) {
    if (t[i].kind == K_WORD) {
      if (c->nw == MAXW)
        return syntax("too many words in one command");
      c->w[c->nw++] = t[i].text;
      i++;
    } else if (t[i].kind >= K_LESS) {
      if (c->nr == MAXR)
        return syntax("too many redirections in one command");
      if (i + 1 >= n || t[i + 1].kind != K_WORD)
        return syntax("a redirection needs a file or descriptor");
      c->r[c->nr].kind = t[i].kind;
      c->r[c->nr].fd = t[i].fd;
      c->r[c->nr].target = t[i + 1].text;
      c->nr++;
      i += 2;
    } else {
      break;
    }
  }
  if (c->nw == 0 && c->nr == 0)
    return syntax("empty command");
  *ip = i;
  return 0;
}

static void skip_newlines(const struct tok *t, size_t n, size_t *ip)
{
  while (*ip < n && t[*ip].kind == K_NL)
    (*ip)++;
}

/* A word "!" in first position negates the pipeline; [!] cmd [| cmd ...] (POSIX XCU 2.9.2). */
static int parse(const struct tok *t, size_t n, struct pipeline *pl, int *np)
{
  size_t i = 0;
  enum kind op = K_SEMI;

  *np = 0;
  skip_newlines(t, n, &i);
  while (i < n) {
    struct pipeline *p;
    if (*np == MAXP)
      return syntax("too many pipelines on one line");
    p = &pl[(*np)++];
    p->negate = 0;
    p->nc = 0;
    p->op = op;
    if (t[i].kind == K_WORD && strcmp(t[i].text, "!") == 0) {
      p->negate = 1;
      i++;
    }
    for (;;) {
      if (p->nc == MAXC)
        return syntax("too many commands in one pipeline");
      if (parse_cmd(t, n, &i, &p->c[p->nc]) < 0)
        return -1;
      p->nc++;
      if (i < n && t[i].kind == K_PIPE) {
        i++;
        skip_newlines(t, n, &i);
        if (i >= n)
          return syntax("a pipeline cannot end with '|'");
        continue;
      }
      break;
    }
    if (i >= n)
      break;
    op = t[i].kind;
    if (op == K_NL)
      op = K_SEMI;
    if (op != K_SEMI && op != K_ANDIF && op != K_ORIF)
      return syntax("unexpected token");
    i++;
    if (op == K_ANDIF || op == K_ORIF) {
      skip_newlines(t, n, &i);
      if (i >= n)
        return syntax("a list cannot end with '&&' or '||'");
    } else {
      skip_newlines(t, n, &i);
    }
  }
  return 0;
}

/* ---------- expansion: quote removal, $? $$ $NAME ${NAME}; no field splitting ---------- */

struct sbuf {
  char *p;
  size_t len, cap;
};

static void sput(struct sbuf *b, char c)
{
  if (b->len + 1 >= b->cap) {
    b->cap = b->cap ? b->cap * 2 : 64;
    b->p = realloc(b->p, b->cap);
    if (b->p == NULL)
      fatal("out of memory");
  }
  b->p[b->len++] = c;
  b->p[b->len] = '\0';
}

static void sputs(struct sbuf *b, const char *s)
{
  while (*s != '\0')
    sput(b, *s++);
}

static const char *expand_dollar(const char *s, struct sbuf *b)
{
  char name[256];
  size_t n = 0;
  const char *v;

  s++; /* skip '$' */
  if (*s == '?') {
    char num[16];
    snprintf(num, sizeof num, "%d", last_status);
    sputs(b, num);
    return s + 1;
  }
  if (*s == '$') {
    char num[32];
    snprintf(num, sizeof num, "%ld", (long)shell_pid);
    sputs(b, num);
    return s + 1;
  }
  if (*s == '{') {
    const char *e = strchr(s, '}');
    if (e == NULL || e - s - 1 <= 0 || (size_t)(e - s - 1) >= sizeof name || !is_name_start((unsigned char)s[1])) {
      sput(b, '$');
      return s;
    }
    memcpy(name, s + 1, (size_t)(e - s - 1));
    name[e - s - 1] = '\0';
    v = getenv(name);
    sputs(b, v ? v : "");
    return e + 1;
  }
  if (!is_name_start((unsigned char)*s)) {
    sput(b, '$');
    return s;
  }
  while (is_name_char((unsigned char)*s) && n + 1 < sizeof name)
    name[n++] = *s++;
  name[n] = '\0';
  v = getenv(name);
  sputs(b, v ? v : "");
  return s;
}

static char *expand(const char *s)
{
  struct sbuf b = {NULL, 0, 0};

  sput(&b, '\0');
  b.len = 0;
  while (*s != '\0') {
    if (*s == '\\') {
      if (s[1] == '\n')
        s += 2;
      else if (s[1] != '\0') {
        sput(&b, s[1]);
        s += 2;
      } else {
        sput(&b, '\\');
        s++;
      }
    } else if (*s == '\'') {
      s++;
      while (*s != '\'' && *s != '\0')
        sput(&b, *s++);
      if (*s == '\'')
        s++;
    } else if (*s == '"') {
      s++;
      while (*s != '"' && *s != '\0') {
        if (*s == '\\' && (s[1] == '$' || s[1] == '"' || s[1] == '\\')) {
          sput(&b, s[1]);
          s += 2;
        } else if (*s == '\\' && s[1] == '\n') {
          s += 2;
        } else if (*s == '$') {
          s = expand_dollar(s, &b);
        } else {
          sput(&b, *s++);
        }
      }
      if (*s == '"')
        s++;
    } else if (*s == '$') {
      s = expand_dollar(s, &b);
    } else {
      sput(&b, *s++);
    }
  }
  return b.p;
}

static int is_assignment(const char *raw)
{
  const char *p = raw;

  if (!is_name_start((unsigned char)*p))
    return 0;
  while (is_name_char((unsigned char)*p))
    p++;
  return *p == '=';
}

static void expand_cmd(const struct cmd *c, struct expanded *x)
{
  int i;

  x->n = 0;
  x->nass = 0;
  for (i = 0; i < c->nw && is_assignment(c->w[i]); i++)
    x->nass++;
  for (i = 0; i < c->nw; i++)
    x->w[x->n++] = expand(c->w[i]);
  x->w[x->n] = NULL;
}

static void free_expanded(struct expanded *x)
{
  for (int i = 0; i < x->n; i++)
    free(x->w[i]);
}

/* ---------- redirections ---------- */

/* Remember the descriptor so the shell can restore it after a builtin (bash redir.c add_undo_redirect). */
static int save_fd(struct undolist *ul, int fd)
{
  int s;

  if (ul == NULL)
    return 0;
  for (int i = 0; i < ul->n; i++)
    if (ul->u[i].fd == fd)
      return 0;
  if (ul->n == MAXR)
    return -1;
  s = fcntl(fd, F_DUPFD_CLOEXEC, SAVE_FD_BASE);
  if (s < 0 && errno != EBADF)
    return -1;
  ul->u[ul->n].fd = fd;
  ul->u[ul->n].saved = s < 0 ? -1 : s;
  ul->n++;
  return 0;
}

static void undo_redirs(struct undolist *ul)
{
  while (ul->n > 0) {
    struct undo *u = &ul->u[--ul->n];
    if (u->saved >= 0) {
      if (dup2(u->saved, u->fd) < 0)
        fprintf(stderr, "tinysh: cannot restore descriptor %d: %s\n", u->fd, strerror(errno));
      close(u->saved);
    } else {
      close(u->fd);
    }
  }
}

static int apply_redirs(const struct cmd *c, struct undolist *ul)
{
  for (int i = 0; i < c->nr; i++) {
    const struct redir *r = &c->r[i];
    char *target = expand(r->target);
    int fd = r->fd, nfd, rc = 0;

    if (save_fd(ul, fd) < 0) {
      fprintf(stderr, "tinysh: %d: cannot save descriptor: %s\n", fd, strerror(errno));
      free(target);
      return -1;
    }
    switch (r->kind) {
    case K_LESS:
    case K_GREAT:
    case K_DGREAT:
      nfd = open(target,
                 r->kind == K_LESS ? O_RDONLY
                 : r->kind == K_GREAT ? O_WRONLY | O_CREAT | O_TRUNC
                                      : O_WRONLY | O_CREAT | O_APPEND,
                 0666);
      if (nfd < 0) {
        fprintf(stderr, "tinysh: %s: %s\n", target, strerror(errno));
        rc = -1;
      } else if (nfd != fd) {
        if (dup2(nfd, fd) < 0)
          rc = -1;
        close(nfd);
      }
      break;
    default: /* K_LESSAND, K_GREATAND: n>&m duplicates, n>&- closes */
      if (strcmp(target, "-") == 0) {
        close(fd);
      } else if (target[0] != '\0' && strspn(target, "0123456789") == strlen(target)) {
        nfd = atoi(target);
        if (fcntl(nfd, F_GETFD) < 0) {
          fprintf(stderr, "tinysh: %d: %s\n", nfd, strerror(errno));
          rc = -1;
        } else if (nfd != fd && dup2(nfd, fd) < 0) {
          rc = -1;
        }
      } else {
        fprintf(stderr, "tinysh: %s: bad descriptor\n", target);
        rc = -1;
      }
      break;
    }
    free(target);
    if (rc < 0)
      return -1;
  }
  return 0;
}

/* ---------- builtins ---------- */

static int is_builtin(const char *name)
{
  return strcmp(name, ":") == 0 || strcmp(name, "cd") == 0 || strcmp(name, "exit") == 0 ||
         strcmp(name, "export") == 0 || strcmp(name, "set") == 0;
}

static int run_builtin(char **av)
{
  const char *name = av[0];

  if (strcmp(name, ":") == 0)
    return 0;
  if (strcmp(name, "exit") == 0) {
    int code = last_status;
    if (av[1] != NULL) {
      char *end;
      long v = strtol(av[1], &end, 10);
      if (*end != '\0' || av[1][0] == '\0') {
        fprintf(stderr, "tinysh: exit: %s: numeric argument required\n", av[1]);
        exit(2);
      }
      code = (int)(v & 0xff);
    }
    if (in_child)
      _exit(code);
    exit(code);
  }
  if (strcmp(name, "cd") == 0) {
    const char *dir = av[1] ? av[1] : getenv("HOME");
    char old[4096], cur[4096];
    if (dir == NULL || *dir == '\0') {
      fprintf(stderr, "tinysh: cd: HOME not set\n");
      return 1;
    }
    if (getcwd(old, sizeof old) == NULL)
      old[0] = '\0';
    if (chdir(dir) < 0) {
      fprintf(stderr, "tinysh: cd: %s: %s\n", dir, strerror(errno));
      return 1;
    }
    if (old[0] != '\0')
      setenv("OLDPWD", old, 1);
    if (getcwd(cur, sizeof cur) != NULL)
      setenv("PWD", cur, 1);
    return 0;
  }
  if (strcmp(name, "export") == 0) {
    for (int i = 1; av[i] != NULL; i++) {
      char *eq = strchr(av[i], '=');
      if (eq != NULL) {
        *eq = '\0';
        if (!is_name_start((unsigned char)av[i][0]) || setenv(av[i], eq + 1, 1) < 0) {
          fprintf(stderr, "tinysh: export: bad name\n");
          return 1;
        }
      }
    }
    return 0;
  }
  /* set -o pipefail | set +o pipefail */
  if (av[1] != NULL && av[2] != NULL && av[3] == NULL && strcmp(av[2], "pipefail") == 0 &&
      (strcmp(av[1], "-o") == 0 || strcmp(av[1], "+o") == 0)) {
    pipefail_opt = av[1][0] == '-';
    return 0;
  }
  fprintf(stderr, "tinysh: set: only -o pipefail and +o pipefail are supported\n");
  return 2;
}

/* ---------- execution ---------- */

static int status_of(int ws)
{
  if (WIFEXITED(ws))
    return WEXITSTATUS(ws);
  if (WIFSIGNALED(ws))
    return 128 + WTERMSIG(ws);
  return 1;
}

static pid_t xfork(void)
{
  unsigned delay = 1;
  pid_t pid;

  /* Same policy as bash make_child (jobs.c): retry EAGAIN with a doubling sleep. */
  while ((pid = fork()) < 0 && errno == EAGAIN && delay < 16) {
    fprintf(stderr, "tinysh: fork: retry in %us\n", delay);
    sleep(delay);
    delay <<= 1;
  }
  return pid;
}

static int wait_for(pid_t pid)
{
  int ws;

  while (waitpid(pid, &ws, 0) < 0) {
    if (errno != EINTR) {
      fprintf(stderr, "tinysh: waitpid: %s\n", strerror(errno));
      return 1;
    }
  }
  return status_of(ws);
}

/* Command search (POSIX XCU 2.9.1.4): first executable regular file along PATH.
 * If only a non-executable file exists, return it so that execve reports EACCES (status 126). */
static int search_path(const char *name, char *out, size_t cap)
{
  const char *path = getenv("PATH");
  char fallback[4096];
  int have_fallback = 0;

  if (path == NULL)
    path = "/usr/bin:/bin";
  while (path != NULL) {
    const char *colon = strchr(path, ':');
    size_t dirlen = colon ? (size_t)(colon - path) : strlen(path);
    struct stat st;

    if (dirlen == 0)
      snprintf(out, cap, "./%s", name); /* an empty PATH element means the current directory */
    else
      snprintf(out, cap, "%.*s/%s", (int)dirlen, path, name);
    if (stat(out, &st) == 0 && S_ISREG(st.st_mode)) {
      if (access(out, X_OK) == 0)
        return 0;
      if (!have_fallback) {
        snprintf(fallback, sizeof fallback, "%s", out);
        have_fallback = 1;
      }
    }
    path = colon ? colon + 1 : NULL;
  }
  if (have_fallback) {
    snprintf(out, cap, "%s", fallback);
    return 0;
  }
  return -1;
}

/* execve with the ENOEXEC fallback: run the file as a script through sh (POSIX XCU 2.9.1.6). Never returns. */
static void exec_command(char **av)
{
  char buf[4096];
  const char *path = av[0];
  int e, n = 0;

  if (strchr(av[0], '/') == NULL) {
    if (search_path(av[0], buf, sizeof buf) < 0) {
      fprintf(stderr, "tinysh: %s: not found\n", av[0]);
      _exit(127);
    }
    path = buf;
  }
  execve(path, av, environ);
  if (errno == ENOEXEC) {
    char **nav;
    while (av[n] != NULL)
      n++;
    nav = malloc((size_t)(n + 2) * sizeof *nav);
    if (nav == NULL)
      _exit(126);
    nav[0] = "sh";
    nav[1] = (char *)path;
    for (int i = 1; i <= n; i++)
      nav[i + 1] = av[i];
    execve("/bin/sh", nav, environ);
  }
  e = errno;
  fprintf(stderr, "tinysh: %s: %s\n", av[0], strerror(e));
  /* Same mapping as bash shell_execve and dash shellexec: not found is 127, anything else 126. */
  _exit(e == ENOENT || e == ENOTDIR ? 127 : 126);
}

/* In a forked child: assignments, redirections, then builtin or exec. Never returns. */
static void child_run(const struct cmd *c, struct expanded *x)
{
  struct expanded local;
  char **av;

  in_child = 1;
  if (x == NULL) {
    expand_cmd(c, &local);
    x = &local;
  }
  for (int i = 0; i < x->nass; i++) {
    char *eq = strchr(x->w[i], '=');
    *eq = '\0';
    setenv(x->w[i], eq + 1, 1);
  }
  if (apply_redirs(c, NULL) < 0)
    _exit(1);
  av = x->w + x->nass;
  if (av[0] == NULL)
    _exit(0);
  if (is_builtin(av[0])) {
    int st = run_builtin(av);
    fflush(NULL);
    _exit(st);
  }
  exec_command(av);
}

/* One command, no pipe: builtins and assignment-only commands run in the shell itself. */
static int run_single(const struct cmd *c)
{
  struct expanded x;
  struct undolist ul;
  int st;
  pid_t pid;

  ul.n = 0;
  expand_cmd(c, &x);
  if (x.n == x.nass || is_builtin(x.w[x.nass])) {
    if (x.n > x.nass && x.nass > 0) {
      fprintf(stderr, "tinysh: assignments before a builtin are not supported\n");
      free_expanded(&x);
      return 2;
    }
    if (apply_redirs(c, &ul) < 0) {
      undo_redirs(&ul);
      free_expanded(&x);
      return 1;
    }
    for (int i = 0; i < x.nass; i++) {
      char *eq = strchr(x.w[i], '=');
      *eq = '\0';
      setenv(x.w[i], eq + 1, 1);
    }
    st = x.n > x.nass ? run_builtin(x.w + x.nass) : 0;
    undo_redirs(&ul);
    free_expanded(&x);
    return st;
  }
  pid = xfork();
  if (pid < 0) {
    fprintf(stderr, "tinysh: fork: %s\n", strerror(errno));
    free_expanded(&x);
    return 1;
  }
  if (pid == 0)
    child_run(c, &x);
  free_expanded(&x);
  return wait_for(pid);
}

static int run_pipeline(const struct pipeline *p)
{
  int st;

  if (p->nc == 1) {
    st = run_single(&p->c[0]);
  } else {
    pid_t pids[MAXC];
    int prev = -1, nstarted = 0, last = 0, rightmost_fail = 0;

    for (int i = 0; i < p->nc; i++) {
      int fds[2] = {-1, -1};
      pid_t pid;

      if (i < p->nc - 1 && pipe(fds) < 0) {
        fprintf(stderr, "tinysh: pipe: %s\n", strerror(errno));
        break;
      }
      pid = xfork();
      if (pid < 0) {
        fprintf(stderr, "tinysh: fork: %s\n", strerror(errno));
        if (fds[0] >= 0) {
          close(fds[0]);
          close(fds[1]);
        }
        break;
      }
      if (pid == 0) {
        if (prev >= 0) {
          dup2(prev, 0);
          close(prev);
        }
        if (fds[1] >= 0) {
          close(fds[0]);
          dup2(fds[1], 1);
          close(fds[1]);
        }
        child_run(&p->c[i], NULL);
      }
      /* The parent must close its copies, or no reader ever sees EOF and no writer ever sees SIGPIPE. */
      if (prev >= 0)
        close(prev);
      if (fds[1] >= 0)
        close(fds[1]);
      prev = fds[0];
      pids[nstarted++] = pid;
    }
    if (prev >= 0)
      close(prev);
    for (int i = 0; i < nstarted; i++) {
      int s = wait_for(pids[i]);
      last = s;
      if (s != 0)
        rightmost_fail = s; /* ends as the rightmost non-zero status */
    }
    if (nstarted < p->nc)
      last = 1;
    st = pipefail_opt && rightmost_fail != 0 ? rightmost_fail : last;
  }
  if (p->negate)
    st = st == 0 ? 1 : 0;
  return st;
}

static void run_line(const char *line)
{
  struct tok *t;
  size_t nt;
  static struct pipeline pl[MAXP];
  int np;

  if (lex(line, &t, &nt) < 0)
    exit(2);
  if (parse(t, nt, pl, &np) < 0)
    exit(2); /* POSIX XCU 2.8.1: a non-interactive shell exits on a syntax error */
  for (int i = 0; i < np; i++) {
    if (i > 0 && ((pl[i].op == K_ANDIF && last_status != 0) || (pl[i].op == K_ORIF && last_status == 0)))
      continue; /* && and || are left associative with equal precedence (POSIX XCU 2.9.3) */
    last_status = run_pipeline(&pl[i]);
  }
  for (size_t i = 0; i < nt; i++)
    free(t[i].text);
  free(t);
}

/* ---------- input ---------- */

/* Read one line a byte at a time, so no byte meant for a child is consumed (POSIX XCU sh, STDIN). */
static char *read_line_unbuffered(int fd)
{
  struct sbuf b = {NULL, 0, 0};
  char c;
  ssize_t n;

  sput(&b, '\0');
  b.len = 0;
  for (;;) {
    n = read(fd, &c, 1);
    if (n < 0 && errno == EINTR)
      continue;
    if (n <= 0) {
      if (b.len == 0) {
        free(b.p);
        return NULL;
      }
      break;
    }
    if (c == '\n')
      break;
    sput(&b, c);
  }
  return b.p;
}

int main(int argc, char **argv)
{
  shell_pid = getpid();
  if (argc == 3 && strcmp(argv[1], "-c") == 0) {
    run_line(argv[2]);
  } else if (argc == 2 && argv[1][0] != '-') {
    FILE *f = fopen(argv[1], "r");
    char *line = NULL;
    size_t cap = 0;
    ssize_t n;
    if (f == NULL) {
      fprintf(stderr, "tinysh: %s: %s\n", argv[1], strerror(errno));
      return 127;
    }
    while ((n = getline(&line, &cap, f)) >= 0) {
      if (n > 0 && line[n - 1] == '\n')
        line[n - 1] = '\0';
      run_line(line);
    }
    free(line);
    fclose(f);
  } else if (argc == 1) {
    char *line;
    while ((line = read_line_unbuffered(0)) != NULL) {
      run_line(line);
      free(line);
    }
  } else {
    fprintf(stderr, "usage: tinysh [-c STRING | FILE]\n");
    return 2;
  }
  return last_status;
}
