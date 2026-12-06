/*
 * msh: a POSIX-subset shell in about 2700 lines of C99.
 *
 * Pipeline of work: read text -> tokens -> tree -> expansion -> fork/exec/wait.
 * Scope: non-interactive only (a script file, -c STRING, or standard input).
 * Not implemented on purpose: job control, traps, aliases, history, line editing,
 * brace/tilde-user/process expansion, arrays, [[ ]], $'..', and every
 * extension. See the note "Project: A POSIX-Subset Shell in C".
 *
 * Build: cc -std=c99 -O1 -Wall -Wextra -Werror -o msh msh.c
 */
#define _XOPEN_SOURCE 700 /* POSIX.1-2008 plus XSI, for realpath */

#include <ctype.h>
#include <errno.h>
#include <fcntl.h>
#include <fnmatch.h>
#include <glob.h>
#include <limits.h>
#include <signal.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>

extern char **environ;

/* ------------------------------------------------------------------ */
/* Small utilities: memory, buffers, string lists, diagnostics         */
/* ------------------------------------------------------------------ */

static int write_all(int fd, const char *p, size_t n) {
  while (n > 0) {
    ssize_t w = write(fd, p, n);
    if (w < 0) {
      if (errno == EINTR) continue;
      return -1;
    }
    p += w;
    n -= (size_t)w;
  }
  return 0;
}

static void shell_exit(int st) { _exit(st & 0xff); }

static void err(const char *fmt, ...) {
  char buf[1024];
  int n = snprintf(buf, sizeof buf, "msh: ");
  va_list ap;
  va_start(ap, fmt);
  n += vsnprintf(buf + n, sizeof buf - (size_t)n - 2, fmt, ap);
  va_end(ap);
  if (n > (int)sizeof buf - 2) n = (int)sizeof buf - 2;
  buf[n++] = '\n';
  if (write_all(2, buf, (size_t)n) < 0) { /* nowhere left to report */ }
}

static void *xmalloc(size_t n) {
  void *p = malloc(n ? n : 1);
  if (!p) {
    err("out of memory");
    shell_exit(2);
  }
  return p;
}

static void *xrealloc(void *p, size_t n) {
  p = realloc(p, n ? n : 1);
  if (!p) {
    err("out of memory");
    shell_exit(2);
  }
  return p;
}

static char *xstrndup(const char *s, size_t n) {
  char *p = xmalloc(n + 1);
  memcpy(p, s, n);
  p[n] = '\0';
  return p;
}

static char *xstrdup(const char *s) { return xstrndup(s, strlen(s)); }

typedef struct {
  char *p;
  size_t n, cap;
} Buf;

static void b_putn(Buf *b, const char *s, size_t n) {
  if (b->n + n + 1 > b->cap) {
    b->cap = (b->n + n + 1) * 2;
    b->p = xrealloc(b->p, b->cap);
  }
  memcpy(b->p + b->n, s, n);
  b->n += n;
  b->p[b->n] = '\0';
}

static void b_putc(Buf *b, int c) {
  char ch = (char)c;
  b_putn(b, &ch, 1);
}

static void b_puts(Buf *b, const char *s) { b_putn(b, s, strlen(s)); }

static const char *b_str(const Buf *b) { return b->p ? b->p : ""; }

typedef struct {
  char **v;
  int n, cap;
} SL;

static void sl_init(SL *l) { /* an empty, NULL-terminated vector */
  l->v = xmalloc(8 * sizeof *l->v);
  l->cap = 8;
  l->n = 0;
  l->v[0] = NULL;
}

static void sl_add(SL *l, char *s) { /* takes ownership of s */
  if (l->n + 2 > l->cap) {
    l->cap = l->cap ? l->cap * 2 : 8;
    l->v = xrealloc(l->v, (size_t)l->cap * sizeof *l->v);
  }
  l->v[l->n++] = s;
  l->v[l->n] = NULL;
}

static char *xfmt_int(long v) {
  char buf[32];
  snprintf(buf, sizeof buf, "%ld", v);
  return xstrdup(buf);
}

static int valid_name_n(const char *s, size_t n) {
  if (n == 0 || !(isalpha((unsigned char)s[0]) || s[0] == '_')) return 0;
  for (size_t i = 1; i < n; i++)
    if (!(isalnum((unsigned char)s[i]) || s[i] == '_')) return 0;
  return 1;
}

static int valid_name(const char *s) { return valid_name_n(s, strlen(s)); }

/* ------------------------------------------------------------------ */
/* Shell state: variables, parameters, functions, options              */
/* ------------------------------------------------------------------ */

typedef struct {
  char *name, *val; /* val == NULL means unset */
  int exported, readonly;
} Var;

static Var *vars;
static int nvars, capvars;

static int last_status;
static int cmdsub_status = -1; /* status of the last command substitution, -1 if none */
static pid_t main_pid, last_async;
static char *arg0 = "msh";
static char *self_path = "msh";
static char **pos; /* $1 ... */
static int npos;
static int opt_errexit, opt_nounset, opt_noglob, opt_pipefail;
static int noerr; /* >0 while a command's failure must not trigger errexit */

static Var *var_lookup(const char *name) {
  for (int i = 0; i < nvars; i++)
    if (!strcmp(vars[i].name, name)) return &vars[i];
  return NULL;
}

static Var *var_create(const char *name) {
  if (nvars == capvars) {
    capvars = capvars ? capvars * 2 : 32;
    vars = xrealloc(vars, (size_t)capvars * sizeof *vars);
  }
  Var *v = &vars[nvars++];
  v->name = xstrdup(name);
  v->val = NULL;
  v->exported = v->readonly = 0;
  return v;
}

static const char *var_get(const char *name) {
  Var *v = var_lookup(name);
  return v ? v->val : NULL;
}

static int var_set(const char *name, const char *val) {
  Var *v = var_lookup(name);
  if (!v) v = var_create(name);
  if (v->readonly) {
    err("%s: readonly variable", name);
    return -1;
  }
  free(v->val);
  v->val = xstrdup(val);
  return 0;
}

static int var_unset(const char *name) {
  Var *v = var_lookup(name);
  if (!v) return 0;
  if (v->readonly) {
    err("%s: readonly variable", name);
    return -1;
  }
  free(v->val);
  v->val = NULL;
  v->exported = 0;
  return 0;
}

static const char *ifs_value(void) {
  const char *v = var_get("IFS");
  return v ? v : " \t\n";
}

static char **build_env(void) {
  SL l = {0};
  for (int i = 0; i < nvars; i++) {
    if (!vars[i].exported || !vars[i].val) continue;
    size_t n = strlen(vars[i].name) + strlen(vars[i].val) + 2;
    char *e = xmalloc(n);
    snprintf(e, n, "%s=%s", vars[i].name, vars[i].val);
    sl_add(&l, e);
  }
  if (!l.v) sl_init(&l);
  return l.v;
}

static void set_positional(SL *l) {
  pos = l->v;
  npos = l->n;
}

/* ------------------------------------------------------------------ */
/* Syntax tree                                                         */
/* ------------------------------------------------------------------ */

enum { R_IN, R_OUT, R_APPEND, R_RDWR, R_DUPIN, R_DUPOUT, R_HERE };

typedef struct Redir Redir;
struct Redir {
  int fd, op;
  char *word; /* raw target word, or heredoc delimiter */
  char *body; /* heredoc body (raw text) */
  int expand; /* heredoc: expand the body */
  int strip;  /* heredoc: <<- strips leading tabs */
  Redir *next;
};

enum {
  N_SIMPLE, N_PIPE, N_AND, N_OR, N_SEQ, N_ASYNC, N_SUBSHELL, N_BRACE,
  N_IF, N_WHILE, N_UNTIL, N_FOR, N_CASE, N_FUNC
};

typedef struct Node Node;
typedef struct {
  SL pats;
  Node *body;
} CaseItem;

struct Node {
  int type;
  Node *a, *b, *c;
  SL words, assigns;
  Redir *redirs;
  Node **cmds;
  int ncmds, bang, has_in;
  char *name;
  CaseItem *items;
  int nitems;
};

static Node *mk(int type) {
  Node *n = xmalloc(sizeof *n);
  memset(n, 0, sizeof *n);
  n->type = type;
  return n;
}

typedef struct Func {
  char *name;
  Node *body;
} Func;
static Func *funcs;
static int nfuncs, capfuncs;

static Func *func_find(const char *name) {
  for (int i = 0; i < nfuncs; i++)
    if (!strcmp(funcs[i].name, name)) return &funcs[i];
  return NULL;
}

static void func_define(const char *name, Node *body) {
  Func *f = func_find(name);
  if (!f) {
    if (nfuncs == capfuncs) {
      capfuncs = capfuncs ? capfuncs * 2 : 16;
      funcs = xrealloc(funcs, (size_t)capfuncs * sizeof *funcs);
    }
    f = &funcs[nfuncs++];
    f->name = xstrdup(name);
  }
  f->body = body;
}

static void func_remove(const char *name) {
  for (int i = 0; i < nfuncs; i++)
    if (!strcmp(funcs[i].name, name)) {
      funcs[i] = funcs[--nfuncs];
      return;
    }
}

/* ------------------------------------------------------------------ */
/* Lexer (POSIX.1-2024 XCU 2.3 Token Recognition)                       */
/* ------------------------------------------------------------------ */

typedef enum {
  T_EOF, T_NL, T_WORD, T_IONUM, T_PIPE, T_ANDIF, T_ORIF, T_SEMI, T_DSEMI,
  T_AMP, T_LP, T_RP, T_LESS, T_GREAT, T_DGREAT, T_LESSAND, T_GREATAND,
  T_DLESS, T_DLESSDASH, T_LESSGREAT
} Tk;

typedef struct {
  Tk k;
  char *text;
} Tok;

typedef struct {
  char *buf;
  size_t len, cap, pos;
  int fd; /* >= 0: read more input a line at a time; -1: whole text is in buf */
  Tok tok;
  int have;
  Redir **pend;
  int npend, cappend;
  int line;
  const char *name;
} Parser;

static void syntax_error(Parser *p, const char *what) {
  err("%s: line %d: syntax error: %s", p->name, p->line, what);
  shell_exit(2); /* POSIX.1-2024 XCU 2.8.1: a non-interactive shell exits */
}

/* Read one more line from p->fd, one byte at a time, so that a child
 * process inherits the rest of the input (POSIX sh: no read-ahead). */
static int refill(Parser *p) {
  int got = 0;
  for (;;) {
    char c;
    ssize_t r = read(p->fd, &c, 1);
    if (r < 0 && errno == EINTR) continue;
    if (r <= 0) break;
    got = 1;
    if (c == '\0') continue;
    if (p->len + 2 > p->cap) {
      p->cap = (p->len + 2) * 2;
      p->buf = xrealloc(p->buf, p->cap);
    }
    p->buf[p->len++] = c;
    if (c == '\n') break;
  }
  if (p->buf) p->buf[p->len] = '\0';
  return got;
}

static int ch(Parser *p, size_t i) {
  while (i >= p->len) {
    if (p->fd < 0 || !refill(p)) return -1;
  }
  return (unsigned char)p->buf[i];
}

static int is_op_char(int c) {
  return c == '|' || c == '&' || c == ';' || c == '<' || c == '>' || c == '(' || c == ')';
}

/* Index just past the matching ')' of a "$(" whose body starts at i. */
static size_t scan_paren(const char *s, size_t i) {
  int depth = 1;
  for (; s[i]; i++) {
    if (s[i] == '\\' && s[i + 1]) {
      i++;
    } else if (s[i] == '\'') {
      while (s[i + 1] && s[i + 1] != '\'') i++;
      if (s[i + 1]) i++;
    } else if (s[i] == '"') {
      for (i++; s[i] && s[i] != '"'; i++)
        if (s[i] == '\\' && s[i + 1]) i++;
      if (!s[i]) return (size_t)-1;
    } else if (s[i] == '(') {
      depth++;
    } else if (s[i] == ')' && --depth == 0) {
      return i;
    }
  }
  return (size_t)-1;
}

/* Index of the matching '}' of a "${" whose body starts at i. */
static size_t scan_brace(const char *s, size_t i) {
  int depth = 1;
  for (; s[i]; i++) {
    if (s[i] == '\\' && s[i + 1]) {
      i++;
    } else if (s[i] == '\'') {
      while (s[i + 1] && s[i + 1] != '\'') i++;
      if (s[i + 1]) i++;
    } else if (s[i] == '"') {
      for (i++; s[i] && s[i] != '"'; i++)
        if (s[i] == '\\' && s[i + 1]) i++;
    } else if (s[i] == '$' && s[i + 1] == '{') {
      depth++;
      i++;
    } else if (s[i] == '}' && --depth == 0) {
      return i;
    }
  }
  return (size_t)-1;
}

/* Copy raw text from p at offset *i that starts a "$(" or "${" or "`" unit. */
static void lex_dollar(Parser *p, Buf *w) {
  /* p->pos is at '$'. Collect the whole unit verbatim into w. */
  int c1 = ch(p, p->pos + 1);
  if (c1 == '(' || c1 == '{') {
    int open = c1, depth = 0;
    b_putc(w, '$');
    p->pos++;
    for (;;) {
      int c = ch(p, p->pos);
      if (c < 0) syntax_error(p, "unterminated expansion");
      b_putc(w, c);
      p->pos++;
      if (c == '\\') {
        int d = ch(p, p->pos);
        if (d >= 0) {
          b_putc(w, d);
          p->pos++;
        }
      } else if (c == '\'' && open == '(') {
        int d;
        while ((d = ch(p, p->pos)) >= 0 && d != '\'') {
          b_putc(w, d);
          p->pos++;
        }
        if (d >= 0) {
          b_putc(w, d);
          p->pos++;
        }
      } else if (c == '"') {
        int d;
        while ((d = ch(p, p->pos)) >= 0 && d != '"') {
          b_putc(w, d);
          p->pos++;
          if (d == '\\') {
            int e = ch(p, p->pos);
            if (e >= 0) {
              b_putc(w, e);
              p->pos++;
            }
          }
        }
        if (d >= 0) {
          b_putc(w, d);
          p->pos++;
        }
      } else if (c == open) {
        depth++;
      } else if (c == (open == '(' ? ')' : '}')) {
        if (--depth == 0) return;
      }
    }
  }
  b_putc(w, '$');
  p->pos++;
}

static void read_heredocs(Parser *p) {
  for (int k = 0; k < p->npend; k++) {
    Redir *r = p->pend[k];
    Buf body = {0};
    int found = 0;
    for (;;) {
      Buf line = {0};
      int c, any = 0;
      while ((c = ch(p, p->pos)) >= 0) {
        any = 1;
        p->pos++;
        if (c == '\n') break;
        b_putc(&line, c);
      }
      if (!any) break;
      p->line++;
      const char *l = b_str(&line);
      if (r->strip)
        while (*l == '\t') l++;
      if (!strcmp(l, r->word)) {
        found = 1;
        free(line.p);
        break;
      }
      b_puts(&body, l);
      b_putc(&body, '\n');
      free(line.p);
    }
    if (!found) err("%s: warning: here-document delimited by end-of-file (wanted `%s')", p->name, r->word);
    r->body = body.p ? body.p : xstrdup("");
  }
  p->npend = 0;
}

static Tok next_tok(Parser *p) {
  Tok t = {T_EOF, NULL};
  for (;;) {
    int c = ch(p, p->pos);
    if (c == ' ' || c == '\t') {
      p->pos++;
    } else if (c == '\\' && ch(p, p->pos + 1) == '\n') {
      p->pos += 2;
      p->line++;
    } else if (c == '#') {
      while ((c = ch(p, p->pos)) >= 0 && c != '\n') p->pos++;
    } else {
      break;
    }
  }
  int c = ch(p, p->pos);
  if (c < 0) return t;
  if (c == '\n') {
    p->pos++;
    p->line++;
    t.k = T_NL;
    if (p->npend) read_heredocs(p);
    return t;
  }
  if (is_op_char(c)) {
    int d = ch(p, p->pos + 1);
    p->pos++;
    switch (c) {
    case '|':
      if (d == '|') { p->pos++; t.k = T_ORIF; } else t.k = T_PIPE;
      break;
    case '&':
      if (d == '&') { p->pos++; t.k = T_ANDIF; } else t.k = T_AMP;
      break;
    case ';':
      if (d == ';') { p->pos++; t.k = T_DSEMI; } else t.k = T_SEMI;
      break;
    case '(': t.k = T_LP; break;
    case ')': t.k = T_RP; break;
    case '<':
      if (d == '<') {
        p->pos++;
        if (ch(p, p->pos) == '-') { p->pos++; t.k = T_DLESSDASH; } else t.k = T_DLESS;
      } else if (d == '&') { p->pos++; t.k = T_LESSAND; }
      else if (d == '>') { p->pos++; t.k = T_LESSGREAT; }
      else t.k = T_LESS;
      break;
    default: /* '>' */
      if (d == '>') { p->pos++; t.k = T_DGREAT; }
      else if (d == '&') { p->pos++; t.k = T_GREATAND; }
      else if (d == '|') { p->pos++; t.k = T_GREAT; }
      else t.k = T_GREAT;
      break;
    }
    return t;
  }
  /* a word: everything up to an unquoted blank, newline or operator */
  Buf w = {0};
  for (;;) {
    c = ch(p, p->pos);
    if (c < 0 || c == ' ' || c == '\t' || c == '\n' || is_op_char(c)) break;
    if (c == '\\') {
      int d = ch(p, p->pos + 1);
      if (d == '\n') {
        p->pos += 2;
        p->line++;
        continue;
      }
      b_putc(&w, c);
      p->pos++;
      if (d >= 0) {
        b_putc(&w, d);
        p->pos++;
      }
    } else if (c == '\'') {
      b_putc(&w, c);
      p->pos++;
      int d;
      while ((d = ch(p, p->pos)) >= 0 && d != '\'') {
        if (d == '\n') p->line++;
        b_putc(&w, d);
        p->pos++;
      }
      if (d < 0) syntax_error(p, "unterminated single quote");
      b_putc(&w, d);
      p->pos++;
    } else if (c == '"') {
      b_putc(&w, c);
      p->pos++;
      int d;
      while ((d = ch(p, p->pos)) >= 0 && d != '"') {
        if (d == '\\') {
          b_putc(&w, d);
          p->pos++;
          d = ch(p, p->pos);
          if (d < 0) break;
          b_putc(&w, d);
          p->pos++;
        } else if (d == '$') {
          lex_dollar(p, &w);
        } else if (d == '`') {
          b_putc(&w, d);
          p->pos++;
          int e;
          while ((e = ch(p, p->pos)) >= 0 && e != '`') {
            b_putc(&w, e);
            p->pos++;
            if (e == '\\' && ch(p, p->pos) >= 0) {
              b_putc(&w, ch(p, p->pos));
              p->pos++;
            }
          }
          if (e >= 0) {
            b_putc(&w, e);
            p->pos++;
          }
        } else {
          if (d == '\n') p->line++;
          b_putc(&w, d);
          p->pos++;
        }
      }
      if (d < 0) syntax_error(p, "unterminated double quote");
      b_putc(&w, d);
      p->pos++;
    } else if (c == '$') {
      lex_dollar(p, &w);
    } else if (c == '`') {
      b_putc(&w, c);
      p->pos++;
      int d;
      while ((d = ch(p, p->pos)) >= 0 && d != '`') {
        b_putc(&w, d);
        p->pos++;
        if (d == '\\' && ch(p, p->pos) >= 0) {
          b_putc(&w, ch(p, p->pos));
          p->pos++;
        }
      }
      if (d < 0) syntax_error(p, "unterminated backquote");
      b_putc(&w, d);
      p->pos++;
    } else {
      b_putc(&w, c);
      p->pos++;
    }
  }
  t.text = w.p ? w.p : xstrdup("");
  t.k = T_WORD;
  /* IO_NUMBER: all digits, immediately followed by '<' or '>' (XCU 2.10.1) */
  c = ch(p, p->pos);
  if ((c == '<' || c == '>') && t.text[0]) {
    int digits = 1;
    for (const char *s = t.text; *s; s++)
      if (!isdigit((unsigned char)*s)) digits = 0;
    if (digits) t.k = T_IONUM;
  }
  return t;
}

static Tok *peek(Parser *p) {
  if (!p->have) {
    p->tok = next_tok(p);
    p->have = 1;
  }
  return &p->tok;
}

static Tok take(Parser *p) {
  Tok t = *peek(p);
  p->have = 0;
  return t;
}

static int is_kw(Tok *t, const char *kw) { return t->k == T_WORD && !strcmp(t->text, kw); }

/* ------------------------------------------------------------------ */
/* Parser (POSIX.1-2024 XCU 2.10 Shell Grammar, subset)                 */
/* ------------------------------------------------------------------ */

static Node *parse_and_or(Parser *p);
static Node *parse_command(Parser *p);

static void skip_nl(Parser *p) {
  while (peek(p)->k == T_NL) take(p);
}

static int is_closer(Tok *t) {
  if (t->k == T_EOF || t->k == T_RP || t->k == T_DSEMI) return 1;
  if (t->k != T_WORD) return 0;
  static const char *kws[] = {"then", "else", "elif", "fi", "do", "done", "esac", "}", NULL};
  for (int i = 0; kws[i]; i++)
    if (!strcmp(t->text, kws[i])) return 1;
  return 0;
}

static void expect_kw(Parser *p, const char *kw) {
  if (!is_kw(peek(p), kw)) {
    char m[96];
    snprintf(m, sizeof m, "expected `%s'", kw);
    syntax_error(p, m);
  }
  take(p);
}

static Node *mk_bin(int type, Node *a, Node *b) {
  Node *n = mk(type);
  n->a = a;
  n->b = b;
  return n;
}

static Node *parse_compound_list(Parser *p, int allow_empty) {
  Node *list = NULL;
  skip_nl(p);
  while (!is_closer(peek(p))) {
    Node *c = parse_and_or(p);
    Tok *t = peek(p);
    if (t->k == T_AMP) {
      take(p);
      Node *a = mk(N_ASYNC);
      a->a = c;
      c = a;
    } else if (t->k == T_SEMI) {
      take(p);
    } else if (t->k != T_NL && !is_closer(t)) {
      syntax_error(p, "unexpected token");
    }
    list = list ? mk_bin(N_SEQ, list, c) : c;
    skip_nl(p);
  }
  if (!list && !allow_empty) syntax_error(p, "empty command list");
  return list;
}

static int redir_start(Tok *t) {
  switch (t->k) {
  case T_IONUM: case T_LESS: case T_GREAT: case T_DGREAT: case T_LESSAND:
  case T_GREATAND: case T_DLESS: case T_DLESSDASH: case T_LESSGREAT:
    return 1;
  default:
    return 0;
  }
}

static char *unquote_raw(const char *s, int *had_quote) {
  Buf b = {0};
  *had_quote = 0;
  for (; *s; s++) {
    if (*s == '\\' && s[1]) {
      *had_quote = 1;
      b_putc(&b, *++s);
    } else if (*s == '\'') {
      *had_quote = 1;
      for (s++; *s && *s != '\''; s++) b_putc(&b, *s);
      if (!*s) break;
    } else if (*s == '"') {
      *had_quote = 1;
    } else {
      b_putc(&b, *s);
    }
  }
  return b.p ? b.p : xstrdup("");
}

static Redir *parse_redir(Parser *p) {
  Redir *r = xmalloc(sizeof *r);
  memset(r, 0, sizeof *r);
  r->fd = -1;
  if (peek(p)->k == T_IONUM) r->fd = atoi(take(p).text);
  Tok op = take(p);
  switch (op.k) {
  case T_LESS: r->op = R_IN; if (r->fd < 0) r->fd = 0; break;
  case T_GREAT: r->op = R_OUT; if (r->fd < 0) r->fd = 1; break;
  case T_DGREAT: r->op = R_APPEND; if (r->fd < 0) r->fd = 1; break;
  case T_LESSGREAT: r->op = R_RDWR; if (r->fd < 0) r->fd = 0; break;
  case T_LESSAND: r->op = R_DUPIN; if (r->fd < 0) r->fd = 0; break;
  case T_GREATAND: r->op = R_DUPOUT; if (r->fd < 0) r->fd = 1; break;
  case T_DLESS: case T_DLESSDASH:
    r->op = R_HERE;
    r->strip = op.k == T_DLESSDASH;
    if (r->fd < 0) r->fd = 0;
    break;
  default: syntax_error(p, "bad redirection");
  }
  Tok w = take(p);
  if (w.k != T_WORD) syntax_error(p, "redirection needs a word");
  if (r->op == R_HERE) {
    int quoted;
    r->word = unquote_raw(w.text, &quoted); /* delimiter after quote removal */
    r->expand = !quoted;
    if (p->npend == p->cappend) {
      p->cappend = p->cappend ? p->cappend * 2 : 4;
      p->pend = xrealloc(p->pend, (size_t)p->cappend * sizeof *p->pend);
    }
    p->pend[p->npend++] = r;
  } else {
    r->word = w.text;
  }
  return r;
}

static void parse_redirs(Parser *p, Redir **head) {
  Redir **tail = head;
  while (*tail) tail = &(*tail)->next;
  while (redir_start(peek(p))) {
    *tail = parse_redir(p);
    tail = &(*tail)->next;
  }
}

static int looks_assign_n(const char *s, size_t *namelen) {
  size_t i = 0;
  while (s[i] && s[i] != '=') i++;
  if (s[i] != '=' || !valid_name_n(s, i)) return 0;
  if (namelen) *namelen = i;
  return 1;
}

static Node *parse_simple(Parser *p) {
  Node *n = mk(N_SIMPLE);
  int any = 0;
  for (;;) {
    Tok *t = peek(p);
    if (redir_start(t)) {
      parse_redirs(p, &n->redirs);
      any = 1;
    } else if (t->k == T_WORD) {
      Tok w = take(p);
      any = 1;
      if (n->words.n == 0 && looks_assign_n(w.text, NULL)) {
        sl_add(&n->assigns, w.text);
      } else if (n->words.n == 0 && n->assigns.n == 0 && !n->redirs && peek(p)->k == T_LP && valid_name(w.text)) {
        take(p);
        if (take(p).k != T_RP) syntax_error(p, "expected `)' in function definition");
        skip_nl(p);
        Node *f = mk(N_FUNC);
        f->name = w.text;
        f->a = parse_command(p);
        return f;
      } else {
        sl_add(&n->words, w.text);
      }
    } else {
      break;
    }
  }
  if (!any) syntax_error(p, "unexpected token");
  return n;
}

static Node *parse_if(Parser *p) {
  Node *n = mk(N_IF);
  n->a = parse_compound_list(p, 0);
  expect_kw(p, "then");
  n->b = parse_compound_list(p, 0);
  if (is_kw(peek(p), "elif")) {
    take(p);
    n->c = parse_if(p);
    return n;
  }
  if (is_kw(peek(p), "else")) {
    take(p);
    n->c = parse_compound_list(p, 0);
  }
  expect_kw(p, "fi");
  return n;
}

static Node *parse_command(Parser *p) {
  Tok *t = peek(p);
  Node *n;
  if (t->k == T_LP) {
    take(p);
    n = mk(N_SUBSHELL);
    n->a = parse_compound_list(p, 0);
    if (take(p).k != T_RP) syntax_error(p, "expected `)'");
  } else if (is_kw(t, "{")) {
    take(p);
    n = mk(N_BRACE);
    n->a = parse_compound_list(p, 0);
    expect_kw(p, "}");
  } else if (is_kw(t, "if")) {
    take(p);
    n = parse_if(p);
  } else if (is_kw(t, "while") || is_kw(t, "until")) {
    n = mk(is_kw(t, "while") ? N_WHILE : N_UNTIL);
    take(p);
    n->a = parse_compound_list(p, 0);
    expect_kw(p, "do");
    n->b = parse_compound_list(p, 0);
    expect_kw(p, "done");
  } else if (is_kw(t, "for")) {
    take(p);
    n = mk(N_FOR);
    Tok v = take(p);
    if (v.k != T_WORD || !valid_name(v.text)) syntax_error(p, "bad for-loop variable");
    n->name = v.text;
    skip_nl(p);
    if (is_kw(peek(p), "in")) {
      take(p);
      n->has_in = 1;
      while (peek(p)->k == T_WORD) sl_add(&n->words, take(p).text);
      if (peek(p)->k != T_SEMI && peek(p)->k != T_NL) syntax_error(p, "expected `;' or newline");
      take(p);
    } else if (peek(p)->k == T_SEMI) {
      take(p);
    }
    skip_nl(p);
    expect_kw(p, "do");
    n->a = parse_compound_list(p, 0);
    expect_kw(p, "done");
  } else if (is_kw(t, "case")) {
    take(p);
    n = mk(N_CASE);
    Tok w = take(p);
    if (w.k != T_WORD) syntax_error(p, "case needs a word");
    n->name = w.text;
    skip_nl(p);
    expect_kw(p, "in");
    skip_nl(p);
    while (!is_kw(peek(p), "esac")) {
      n->items = xrealloc(n->items, (size_t)(n->nitems + 1) * sizeof *n->items);
      CaseItem *it = &n->items[n->nitems++];
      memset(it, 0, sizeof *it);
      if (peek(p)->k == T_LP) take(p);
      for (;;) {
        Tok pt = take(p);
        if (pt.k != T_WORD) syntax_error(p, "bad case pattern");
        sl_add(&it->pats, pt.text);
        if (peek(p)->k != T_PIPE) break;
        take(p);
      }
      if (take(p).k != T_RP) syntax_error(p, "expected `)' after case pattern");
      it->body = parse_compound_list(p, 1);
      if (peek(p)->k == T_DSEMI) take(p);
      else if (!is_kw(peek(p), "esac")) syntax_error(p, "expected `;;' or `esac'");
      skip_nl(p);
    }
    take(p);
  } else {
    return parse_simple(p); /* redirections are part of the simple command */
  }
  parse_redirs(p, &n->redirs);
  return n;
}

static Node *parse_pipeline(Parser *p) {
  int bang = 0;
  if (is_kw(peek(p), "!")) {
    take(p);
    bang = 1;
  }
  Node *first = parse_command(p);
  if (peek(p)->k != T_PIPE && !bang) return first;
  Node *n = mk(N_PIPE);
  n->bang = bang;
  n->cmds = xmalloc(sizeof *n->cmds);
  n->cmds[n->ncmds++] = first;
  while (peek(p)->k == T_PIPE) {
    take(p);
    skip_nl(p);
    n->cmds = xrealloc(n->cmds, (size_t)(n->ncmds + 1) * sizeof *n->cmds);
    n->cmds[n->ncmds++] = parse_command(p);
  }
  return n;
}

static Node *parse_and_or(Parser *p) {
  Node *left = parse_pipeline(p);
  while (peek(p)->k == T_ANDIF || peek(p)->k == T_ORIF) {
    int type = take(p).k == T_ANDIF ? N_AND : N_OR;
    skip_nl(p);
    left = mk_bin(type, left, parse_pipeline(p));
  }
  return left;
}

/* One complete_command: and-or lists up to an unquoted newline or EOF. */
static Node *parse_line(Parser *p) {
  skip_nl(p);
  if (peek(p)->k == T_EOF) return NULL;
  Node *list = NULL;
  for (;;) {
    Node *c = parse_and_or(p);
    int more = 0;
    Tok *t = peek(p);
    if (t->k == T_AMP) {
      take(p);
      Node *a = mk(N_ASYNC);
      a->a = c;
      c = a;
      more = 1;
    } else if (t->k == T_SEMI) {
      take(p);
      more = 1;
    } else if (t->k == T_NL) {
      take(p);
    } else if (t->k != T_EOF) {
      syntax_error(p, "unexpected token");
    }
    list = list ? mk_bin(N_SEQ, list, c) : c;
    if (!more) break;
    t = peek(p);
    if (t->k == T_NL || t->k == T_EOF) {
      if (t->k == T_NL) take(p);
      break;
    }
  }
  return list;
}

/* ------------------------------------------------------------------ */
/* Word expansion (POSIX.1-2024 XCU 2.6)                                */
/* ------------------------------------------------------------------ */

typedef struct {
  char *s, *q; /* text and a parallel mask: 1 = quoted (no split, no glob) */
  size_t n;
} Fld;

typedef struct {
  Fld *v;
  int n, cap;
} FL;

typedef struct {
  FL out;
  Buf s, q;
  int started; /* current field exists, even if empty (e.g. from "") */
  int d;       /* IFS state: 0 none, 1 after whitespace delimiter, 2 after non-white */
  int split;   /* 1 = field splitting; 0 = string mode (one field) */
} Ex;

static char *run_capture(const char *cmd);
static int run_string(const char *text, const char *name);
static long arith_eval(const char *expr);

static void ex_push(Ex *x) {
  if (x->out.n == x->out.cap) {
    x->out.cap = x->out.cap ? x->out.cap * 2 : 8;
    x->out.v = xrealloc(x->out.v, (size_t)x->out.cap * sizeof *x->out.v);
  }
  Fld *f = &x->out.v[x->out.n++];
  f->s = x->s.p ? x->s.p : xstrdup("");
  f->q = x->q.p ? x->q.p : xstrdup("");
  f->n = x->s.n;
  memset(&x->s, 0, sizeof x->s);
  memset(&x->q, 0, sizeof x->q);
  x->started = 0;
}

static void ex_close(Ex *x, int force) {
  if (x->started || force) ex_push(x);
}

static void ex_lit(Ex *x, int c, int quoted) {
  b_putc(&x->s, c);
  b_putc(&x->q, quoted);
  x->started = 1;
  x->d = 0;
}

/* Add the result of an expansion; split it on IFS unless quoted (XCU 2.6.5). */
static void ex_value(Ex *x, const char *v, int quoted) {
  if (quoted || !x->split) {
    for (; *v; v++) ex_lit(x, *v, 1);
    return;
  }
  const char *ifs = ifs_value();
  x->d = 0;
  for (; *v; v++) {
    int c = (unsigned char)*v;
    if (!strchr(ifs, c)) {
      ex_lit(x, c, 0);
      continue;
    }
    int ws = c == ' ' || c == '\t' || c == '\n';
    if (ws) {
      if (x->d == 0) ex_close(x, 0);
      if (x->d == 0) x->d = 1;
    } else {
      if (x->d == 1) x->d = 2; /* whitespace already ended the field: absorb */
      else {
        ex_close(x, 1);
        x->d = 2;
      }
    }
  }
}

static char *param_get(const char *nm) {
  if (!strcmp(nm, "?")) return xfmt_int(last_status);
  if (!strcmp(nm, "$")) return xfmt_int((long)main_pid);
  if (!strcmp(nm, "!")) return last_async ? xfmt_int((long)last_async) : NULL;
  if (!strcmp(nm, "#")) return xfmt_int(npos);
  if (!strcmp(nm, "0")) return xstrdup(arg0);
  if (!strcmp(nm, "-")) {
    Buf b = {0};
    if (opt_errexit) b_putc(&b, 'e');
    if (opt_noglob) b_putc(&b, 'f');
    if (opt_nounset) b_putc(&b, 'u');
    return b.p ? b.p : xstrdup("");
  }
  if (isdigit((unsigned char)nm[0])) {
    long i = atol(nm);
    return i >= 1 && i <= npos ? xstrdup(pos[i - 1]) : NULL;
  }
  const char *v = var_get(nm);
  return v ? xstrdup(v) : NULL;
}

static void ex_raw(Ex *x, const char *s, int heredoc);

static char *expand_str(const char *raw, int heredoc, char **mask);

/* "$@" and "$*" (XCU 2.5.2). */
static void ex_at(Ex *x, int star, int quoted) {
  if (!x->split) {
    const char *sep = star ? ifs_value() : " ";
    for (int i = 0; i < npos; i++) {
      if (i > 0 && sep[0]) ex_lit(x, sep[0], 1);
      ex_value(x, pos[i], 1);
    }
    return;
  }
  if (quoted && star) {
    const char *sep = ifs_value();
    for (int i = 0; i < npos; i++) {
      if (i > 0 && sep[0]) ex_lit(x, sep[0], 1);
      ex_value(x, pos[i], 1);
    }
    if (npos == 0) { /* "$*" with no parameters is one empty field */
      x->started = 1;
    }
    return;
  }
  for (int i = 0; i < npos; i++) {
    if (i > 0) ex_close(x, quoted);
    ex_value(x, pos[i], quoted);
    if (quoted) x->started = 1;
  }
}

static char *trim_pattern(const char *v, const char *pat, int suffix, int longest) {
  size_t n = strlen(v);
  if (suffix) {
    for (size_t k = longest ? 0 : n + 1; longest ? k <= n : k > 0;) {
      size_t i = longest ? k++ : --k;
      if (fnmatch(pat, v + i, 0) == 0) return xstrndup(v, i);
      if (!longest && i == 0) break;
    }
  } else {
    for (size_t k = longest ? n + 1 : 0; longest ? k > 0 : k <= n;) {
      size_t i = longest ? --k : k++;
      char *pre = xstrndup(v, i);
      int m = fnmatch(pat, pre, 0) == 0;
      free(pre);
      if (m) return xstrdup(v + i);
      if (longest && i == 0) break;
    }
  }
  return xstrdup(v);
}

static void fail_expansion(void) { shell_exit(2); }

/* ${...}: body is the text between the braces. Returns 1 if x was fed directly. */
static void ex_brace(Ex *x, const char *body, int quoted) {
  size_t n = strlen(body);
  if (n > 1 && body[0] == '#') { /* ${#name}: length in bytes */
    char *nm = xstrdup(body + 1);
    char *v = param_get(nm);
    if (!v && opt_nounset) {
      err("%s: parameter not set", nm);
      fail_expansion();
    }
    char *len = xfmt_int(v ? (long)strlen(v) : 0);
    ex_value(x, len, quoted);
    free(nm), free(v), free(len);
    return;
  }
  size_t k = 0;
  if (isdigit((unsigned char)body[0])) {
    while (isdigit((unsigned char)body[k])) k++;
  } else if (strchr("?$!#@*-", body[0]) && body[0]) {
    k = 1;
  } else {
    while (isalnum((unsigned char)body[k]) || body[k] == '_') k++;
  }
  if (k == 0) {
    err("bad substitution: ${%s}", body);
    fail_expansion();
  }
  char *nm = xstrndup(body, k);
  const char *rest = body + k;
  if (!*rest && (!strcmp(nm, "@") || !strcmp(nm, "*"))) {
    ex_at(x, nm[0] == '*', quoted);
    free(nm);
    return;
  }
  char *v = param_get(nm);
  if (!*rest) {
    if (!v && opt_nounset) {
      err("%s: parameter not set", nm);
      fail_expansion();
    }
    if (v) ex_value(x, v, quoted);
    free(nm), free(v);
    return;
  }
  int colon = 0;
  if (*rest == ':') {
    colon = 1;
    rest++;
  }
  char op = *rest++;
  int bad = !v || (colon && !*v);
  if (op == '-' || op == '=' || op == '?' || op == '+') {
    if (op == '+') {
      if (!bad) {
        char *w = expand_str(rest, 0, NULL);
        ex_value(x, w, quoted);
        free(w);
      }
    } else if (!bad) {
      ex_value(x, v, quoted);
    } else {
      char *w = expand_str(rest, 0, NULL);
      if (op == '=') {
        if (!valid_name(nm) || var_set(nm, w) < 0) {
          err("cannot assign to ${%s}", nm);
          fail_expansion();
        }
        ex_value(x, w, quoted);
      } else if (op == '?') {
        err("%s: %s", nm, *w ? w : "parameter null or not set");
        fail_expansion();
      } else {
        ex_value(x, w, quoted);
      }
      free(w);
    }
  } else if (op == '%' || op == '#') {
    int longest = *rest == op;
    if (longest) rest++;
    char *mask = NULL;
    char *w = expand_str(rest, 0, &mask);
    /* build an fnmatch pattern, escaping quoted metacharacters */
    Buf pat = {0};
    for (size_t i = 0; w[i]; i++) {
      if (mask[i] && strchr("*?[]\\", w[i])) b_putc(&pat, '\\');
      b_putc(&pat, w[i]);
    }
    char *t = trim_pattern(v ? v : "", b_str(&pat), op == '%', longest);
    ex_value(x, t, quoted);
    free(w), free(mask), free(pat.p), free(t);
  } else {
    err("bad substitution: ${%s}", body);
    fail_expansion();
  }
  free(nm);
  free(v);
}

static void ex_name(Ex *x, const char *nm, int quoted) {
  if (!strcmp(nm, "@") || !strcmp(nm, "*")) {
    ex_at(x, nm[0] == '*', quoted);
    return;
  }
  char *v = param_get(nm);
  if (!v && opt_nounset) {
    err("%s: parameter not set", nm);
    fail_expansion();
  }
  if (v) ex_value(x, v, quoted);
  free(v);
}

/* The core: expand raw word text s into x. heredoc != 0 means here-document rules. */
static void ex_raw(Ex *x, const char *s, int heredoc) {
  int in_dq = heredoc;
  size_t dq_len = 0;
  int dq_started = 0;
  for (size_t i = 0; s[i];) {
    int c = (unsigned char)s[i];
    if (c == '\\') {
      int d = (unsigned char)s[i + 1];
      if (d == '\n') {
        i += 2;
      } else if (!d) {
        ex_lit(x, '\\', 1);
        i++;
      } else if (in_dq && !strchr("$`\"\\", d)) {
        ex_lit(x, '\\', 1);
        i++;
      } else if (heredoc && d == '"') {
        ex_lit(x, '\\', 1);
        i++;
      } else {
        ex_lit(x, d, 1);
        i += 2;
      }
    } else if (c == '\'' && !in_dq) {
      i++;
      x->started = 1;
      while (s[i] && s[i] != '\'') ex_lit(x, (unsigned char)s[i++], 1);
      if (s[i]) i++;
    } else if (c == '"' && !heredoc) {
      if (!in_dq) {
        in_dq = 1;
        dq_len = x->s.n;
        dq_started = x->started;
        x->started = 1;
      } else {
        in_dq = 0;
      }
      i++;
    } else if (c == '$') {
      int d = (unsigned char)s[i + 1];
      if (d == '(') {
        size_t close = scan_paren(s, i + 2);
        if (close == (size_t)-1) {
          err("unterminated command substitution");
          fail_expansion();
        }
        if (s[i + 2] == '(' && close > i + 3 && s[close - 1] == ')') {
          char *inner = xstrndup(s + i + 3, close - 1 - (i + 3));
          char *e = expand_str(inner, 1, NULL);
          char *r = xfmt_int(arith_eval(e));
          ex_value(x, r, in_dq);
          free(inner), free(e), free(r);
        } else {
          char *cmd = xstrndup(s + i + 2, close - (i + 2));
          char *out = run_capture(cmd);
          ex_value(x, out, in_dq);
          free(cmd), free(out);
        }
        i = close + 1;
      } else if (d == '{') {
        size_t close = scan_brace(s, i + 2);
        if (close == (size_t)-1) {
          err("unterminated ${");
          fail_expansion();
        }
        char *body = xstrndup(s + i + 2, close - (i + 2));
        ex_brace(x, body, in_dq);
        free(body);
        i = close + 1;
      } else if (isalpha(d) || d == '_') {
        size_t k = i + 1;
        while (isalnum((unsigned char)s[k]) || s[k] == '_') k++;
        char *nm = xstrndup(s + i + 1, k - i - 1);
        ex_name(x, nm, in_dq);
        free(nm);
        i = k;
      } else if (isdigit(d) || (d && strchr("?$!#@*-", d))) {
        char nm[2] = {(char)d, 0};
        ex_name(x, nm, in_dq);
        i += 2;
      } else {
        ex_lit(x, '$', in_dq);
        i++;
      }
    } else if (c == '`') {
      size_t k = i + 1;
      Buf cmd = {0};
      while (s[k] && s[k] != '`') {
        if (s[k] == '\\' && s[k + 1] && strchr("$`\\", s[k + 1])) k++;
        b_putc(&cmd, (unsigned char)s[k++]);
      }
      char *out = run_capture(b_str(&cmd));
      ex_value(x, out, in_dq);
      free(out), free(cmd.p);
      i = s[k] ? k + 1 : k;
    } else if (c == '~' && i == 0 && !in_dq && (s[1] == '\0' || s[1] == '/')) {
      const char *h = var_get("HOME");
      if (h && *h) {
        ex_value(x, h, 1);
        i++;
      } else {
        ex_lit(x, '~', 0);
        i++;
      }
    } else {
      ex_lit(x, c, in_dq);
      i++;
    }
    if (c == '"' && !heredoc && !in_dq) {
      /* closing quote: a "$@" with no parameters must not leave an empty field */
      if (x->s.n == dq_len && !dq_started && x->split) x->started = 0;
    }
  }
}

static void ex_init(Ex *x, int split) {
  memset(x, 0, sizeof *x);
  x->split = split;
}

static int has_glob(const Fld *f) {
  for (size_t i = 0; i < f->n; i++)
    if (!f->q[i] && strchr("*?[", f->s[i])) return 1;
  return 0;
}

/* Expand raw into one string; *mask (optional) receives the quoted mask. */
static char *expand_str(const char *raw, int heredoc, char **mask) {
  Ex x;
  ex_init(&x, 0);
  ex_raw(&x, raw, heredoc);
  char *s = x.s.p ? x.s.p : xstrdup("");
  if (mask) *mask = x.q.p ? x.q.p : xstrdup("");
  else free(x.q.p);
  return s;
}

/* Expand raw into fields (split, glob) and append them to out. */
static void expand_fields(const char *raw, SL *out) {
  Ex x;
  ex_init(&x, 1);
  ex_raw(&x, raw, 0);
  ex_close(&x, 0);
  for (int i = 0; i < x.out.n; i++) {
    Fld *f = &x.out.v[i];
    if (!opt_noglob && has_glob(f)) {
      Buf pat = {0};
      for (size_t k = 0; k < f->n; k++) {
        if (f->q[k] && strchr("*?[]\\", f->s[k])) b_putc(&pat, '\\');
        b_putc(&pat, (unsigned char)f->s[k]);
      }
      glob_t g;
      memset(&g, 0, sizeof g);
      if (glob(b_str(&pat), 0, NULL, &g) == 0) {
        for (size_t k = 0; k < g.gl_pathc; k++) sl_add(out, xstrdup(g.gl_pathv[k]));
        globfree(&g);
        free(pat.p);
        free(f->s), free(f->q);
        continue;
      }
      globfree(&g);
      free(pat.p);
    }
    sl_add(out, f->s);
    free(f->q);
  }
  free(x.out.v);
}

static char *expand_assign_value(const char *raw) { return expand_str(raw, 0, NULL); }

/* ------------------------------------------------------------------ */
/* Arithmetic expansion (XCU 2.6.4): + - * / % << >> comparisons, && ||  */
/* ------------------------------------------------------------------ */

typedef struct {
  const char *s;
} Ar;

static void ar_skip(Ar *a) {
  while (*a->s == ' ' || *a->s == '\t' || *a->s == '\n') a->s++;
}

static long ar_binary(Ar *a, int minprec);

static long ar_primary(Ar *a) {
  ar_skip(a);
  if (*a->s == '(') {
    a->s++;
    long v = ar_binary(a, 0);
    ar_skip(a);
    if (*a->s != ')') {
      err("arithmetic: missing )");
      fail_expansion();
    }
    a->s++;
    return v;
  }
  if (*a->s == '-' || *a->s == '+' || *a->s == '!' || *a->s == '~') {
    char op = *a->s++;
    long v = ar_primary(a);
    return op == '-' ? -v : op == '!' ? !v : op == '~' ? ~v : v;
  }
  if (isdigit((unsigned char)*a->s)) {
    char *end;
    long v = strtol(a->s, &end, 0);
    a->s = end;
    return v;
  }
  if (isalpha((unsigned char)*a->s) || *a->s == '_') {
    const char *b = a->s;
    while (isalnum((unsigned char)*a->s) || *a->s == '_') a->s++;
    char *nm = xstrndup(b, (size_t)(a->s - b));
    const char *v = var_get(nm);
    long r = v ? strtol(v, NULL, 0) : 0;
    free(nm);
    return r;
  }
  err("arithmetic: syntax error in `%s'", a->s);
  fail_expansion();
  return 0;
}

static long ar_binary(Ar *a, int minprec) {
  static const struct {
    const char *op;
    int prec;
  } ops[] = {{"||", 1}, {"&&", 2}, {"|", 3}, {"^", 4}, {"&", 5}, {"==", 6}, {"!=", 6},
             {"<=", 7}, {">=", 7}, {"<<", 8}, {">>", 8}, {"<", 7}, {">", 7},
             {"+", 9}, {"-", 9}, {"*", 10}, {"/", 10}, {"%", 10}};
  long left = ar_primary(a);
  for (;;) {
    ar_skip(a);
    int found = -1;
    for (size_t i = 0; i < sizeof ops / sizeof ops[0]; i++) {
      size_t l = strlen(ops[i].op);
      if (!strncmp(a->s, ops[i].op, l)) {
        /* "|" must not match "||", "&" must not match "&&", "<" not "<<" */
        if (l == 1 && (a->s[1] == a->s[0] || (a->s[0] == '<' && a->s[1] == '=') || (a->s[0] == '>' && a->s[1] == '=')))
          continue;
        found = (int)i;
        break;
      }
    }
    if (found < 0 || ops[found].prec < minprec) return left;
    const char *op = ops[found].op;
    a->s += strlen(op);
    long right = ar_binary(a, ops[found].prec + 1);
    if (!strcmp(op, "||")) left = left || right;
    else if (!strcmp(op, "&&")) left = left && right;
    else if (!strcmp(op, "|")) left |= right;
    else if (!strcmp(op, "^")) left ^= right;
    else if (!strcmp(op, "&")) left &= right;
    else if (!strcmp(op, "==")) left = left == right;
    else if (!strcmp(op, "!=")) left = left != right;
    else if (!strcmp(op, "<=")) left = left <= right;
    else if (!strcmp(op, ">=")) left = left >= right;
    else if (!strcmp(op, "<<")) left = left << right;
    else if (!strcmp(op, ">>")) left = left >> right;
    else if (!strcmp(op, "<")) left = left < right;
    else if (!strcmp(op, ">")) left = left > right;
    else if (!strcmp(op, "+")) left += right;
    else if (!strcmp(op, "-")) left -= right;
    else if (!strcmp(op, "*")) left *= right;
    else {
      if (right == 0) {
        err("arithmetic: division by zero");
        fail_expansion();
      }
      left = !strcmp(op, "/") ? left / right : left % right;
    }
  }
}

static long arith_eval(const char *expr) {
  Ar a = {expr};
  ar_skip(&a);
  if (!*a.s) return 0;
  long v = ar_binary(&a, 0);
  ar_skip(&a);
  if (*a.s) {
    err("arithmetic: syntax error in `%s'", a.s);
    fail_expansion();
  }
  return v;
}

/* ------------------------------------------------------------------ */
/* Redirections (XCU 2.7), saved and restored for in-shell commands     */
/* ------------------------------------------------------------------ */

typedef struct {
  int fd[10], saved[10], n;
} RS;

static void rs_save(RS *rs, int fd) {
  for (int i = 0; i < rs->n; i++)
    if (rs->fd[i] == fd) return;
  rs->fd[rs->n] = fd;
  rs->saved[rs->n] = fcntl(fd, F_DUPFD_CLOEXEC, 10); /* -1 if fd was closed */
  rs->n++;
}

static void rs_restore(RS *rs) {
  for (int i = rs->n - 1; i >= 0; i--) {
    if (rs->saved[i] >= 0) {
      dup2(rs->saved[i], rs->fd[i]);
      close(rs->saved[i]);
    } else {
      close(rs->fd[i]);
    }
  }
  rs->n = 0;
}

static int heredoc_fd(const char *text) {
  const char *dir = var_get("TMPDIR");
  char tmpl[PATH_MAX];
  snprintf(tmpl, sizeof tmpl, "%s/msh-heredoc-XXXXXX", dir && *dir ? dir : "/tmp");
  int fd = mkstemp(tmpl);
  if (fd < 0) return -1;
  unlink(tmpl); /* the open descriptor keeps the file alive; nothing to clean up */
  if (write_all(fd, text, strlen(text)) < 0 || lseek(fd, 0, SEEK_SET) < 0) {
    close(fd);
    return -1;
  }
  return fd;
}

/* Apply redirections in order. rs == NULL means permanent (exec, or a child). */
static int apply_redirs(Redir *r, RS *rs) {
  for (; r; r = r->next) {
    if (r->fd > 9) {
      err("%d: file descriptor out of range (0-9 supported)", r->fd);
      return -1;
    }
    int src = -1;
    if (r->op == R_HERE) {
      char *text = r->expand ? expand_str(r->body, 1, NULL) : xstrdup(r->body);
      src = heredoc_fd(text);
      free(text);
      if (src < 0) {
        err("here-document: %s", strerror(errno));
        return -1;
      }
    } else if (r->op == R_DUPIN || r->op == R_DUPOUT) {
      char *w = expand_str(r->word, 0, NULL);
      if (!strcmp(w, "-")) {
        free(w);
        if (rs) rs_save(rs, r->fd);
        close(r->fd);
        continue;
      }
      char *end;
      long n = strtol(w, &end, 10);
      if (*w == '\0' || *end || n < 0 || n > 9 || fcntl((int)n, F_GETFD) < 0) {
        err("%s: bad file descriptor", w);
        free(w);
        return -1;
      }
      free(w);
      if (rs) rs_save(rs, r->fd);
      if (n != r->fd && dup2((int)n, r->fd) < 0) {
        err("dup2: %s", strerror(errno));
        return -1;
      }
      continue;
    } else {
      char *w = expand_str(r->word, 0, NULL);
      int flags = r->op == R_IN ? O_RDONLY
                : r->op == R_OUT ? O_WRONLY | O_CREAT | O_TRUNC
                : r->op == R_APPEND ? O_WRONLY | O_CREAT | O_APPEND
                : O_RDWR | O_CREAT;
      src = open(w, flags, 0666);
      if (src < 0) {
        err("%s: %s", w, strerror(errno));
        free(w);
        return -1;
      }
      free(w);
    }
    if (rs) rs_save(rs, r->fd);
    if (src != r->fd) {
      if (dup2(src, r->fd) < 0) {
        err("dup2: %s", strerror(errno));
        close(src);
        return -1;
      }
      close(src);
    }
  }
  return 0;
}

/* ------------------------------------------------------------------ */
/* Execution                                                           */
/* ------------------------------------------------------------------ */

enum { CTL_NONE, CTL_BREAK, CTL_CONTINUE, CTL_RETURN };
static int ctl, ctl_count;

static int run_node(Node *n);
static int run_child_node(Node *n);

static int decode_status(int ws) {
  if (WIFEXITED(ws)) return WEXITSTATUS(ws);
  if (WIFSIGNALED(ws)) return 128 + WTERMSIG(ws);
  return 1;
}

static int wait_pid(pid_t pid) {
  int ws;
  pid_t r;
  do r = waitpid(pid, &ws, 0);
  while (r < 0 && errno == EINTR);
  return r < 0 ? 127 : decode_status(ws);
}

static pid_t xfork(void) {
  pid_t p = fork();
  if (p < 0) err("fork: %s", strerror(errno));
  return p;
}

static int pipe_cloexec(int fd[2]) {
  if (pipe(fd) < 0) return -1;
  fcntl(fd[0], F_SETFD, FD_CLOEXEC);
  fcntl(fd[1], F_SETFD, FD_CLOEXEC);
  return 0;
}

/* Output of "cmd" with trailing newlines removed (XCU 2.6.3). */
static char *run_capture(const char *cmd) {
  int fd[2];
  if (pipe_cloexec(fd) < 0) {
    err("pipe: %s", strerror(errno));
    return xstrdup("");
  }
  pid_t pid = xfork();
  if (pid < 0) return xstrdup("");
  if (pid == 0) {
    if (fd[1] != 1) dup2(fd[1], 1);
    close(fd[0]);
    close(fd[1]);
    shell_exit(run_string(cmd, "command substitution"));
  }
  close(fd[1]);
  Buf b = {0};
  char tmp[4096];
  for (;;) { /* drain before waiting: a full pipe would block the child forever */
    ssize_t r = read(fd[0], tmp, sizeof tmp);
    if (r < 0 && errno == EINTR) continue;
    if (r <= 0) break;
    b_putn(&b, tmp, (size_t)r);
  }
  close(fd[0]);
  cmdsub_status = wait_pid(pid);
  while (b.n > 0 && b.p[b.n - 1] == '\n') b.p[--b.n] = '\0';
  return b.p ? b.p : xstrdup("");
}

static int looks_binary(const char *path) {
  int fd = open(path, O_RDONLY);
  if (fd < 0) return 0;
  char buf[256];
  ssize_t n = read(fd, buf, sizeof buf);
  close(fd);
  for (ssize_t i = 0; i < n; i++) {
    if (buf[i] == '\n') return 0;
    if (buf[i] == '\0') return 1; /* NUL before the first newline: not a script */
  }
  return 0;
}

static char *find_command(const char *name, int *e) {
  const char *path = var_get("PATH");
  if (!path) path = "/usr/bin:/bin";
  *e = ENOENT;
  for (const char *p = path;;) {
    const char *colon = strchr(p, ':');
    size_t len = colon ? (size_t)(colon - p) : strlen(p);
    Buf b = {0};
    if (len) {
      b_putn(&b, p, len);
      b_putc(&b, '/');
    }
    b_puts(&b, name);
    struct stat st;
    if (stat(b_str(&b), &st) == 0 && S_ISREG(st.st_mode)) {
      if (access(b_str(&b), X_OK) == 0) return b.p;
      *e = EACCES;
    }
    free(b.p);
    if (!colon) break;
    p = colon + 1;
  }
  return NULL;
}

/* Replace the process image (XCU 2.9.1.6). Returns only on failure, errno set. */
static void exec_path(const char *path, char **argv, char **envp) {
  execve(path, argv, envp);
  if (errno != ENOEXEC) return;
  if (looks_binary(path)) {
    errno = ENOEXEC;
    return;
  }
  /* ENOEXEC: run the file as a shell script with this shell */
  SL a = {0};
  sl_add(&a, xstrdup(self_path));
  sl_add(&a, xstrdup(path));
  for (int i = 1; argv[i]; i++) sl_add(&a, argv[i]);
  execve(self_path, a.v, envp);
}

static void child_exec(char **argv) {
  const char *name = argv[0];
  const char *path = name;
  char *found = NULL;
  if (!strchr(name, '/')) {
    int e;
    found = find_command(name, &e);
    if (!found) {
      if (e == EACCES) {
        err("%s: Permission denied", name);
        shell_exit(126);
      }
      err("%s: not found", name);
      shell_exit(127);
    }
    path = found;
  }
  exec_path(path, argv, build_env());
  int en = errno;
  err("%s: %s", name, strerror(en));
  /* the mapping dash uses (dash src/exec.c, shellexec) */
  shell_exit(en == ENOENT || en == ENOTDIR || en == ELOOP || en == ENAMETOOLONG ? 127 : 126);
}

/* -- built-ins ---------------------------------------------------- */

typedef int (*Builtin)(int argc, char **argv);


static int bi_colon(int argc, char **argv) { (void)argc, (void)argv; return 0; }
static int bi_true(int argc, char **argv) { (void)argc, (void)argv; return 0; }
static int bi_false(int argc, char **argv) { (void)argc, (void)argv; return 1; }

static int bi_echo(int argc, char **argv) {
  Buf b = {0};
  for (int i = 1; i < argc; i++) {
    if (i > 1) b_putc(&b, ' ');
    b_puts(&b, argv[i]);
  }
  b_putc(&b, '\n');
  int r = write_all(1, b.p, b.n);
  free(b.p);
  return r < 0 ? 1 : 0;
}

static int bi_pwd(int argc, char **argv) {
  char buf[PATH_MAX];
  (void)argc, (void)argv;
  if (!getcwd(buf, sizeof buf)) {
    err("pwd: %s", strerror(errno));
    return 1;
  }
  Buf b = {0};
  b_puts(&b, buf);
  b_putc(&b, '\n');
  int r = write_all(1, b.p, b.n);
  free(b.p);
  return r < 0 ? 1 : 0;
}

static int bi_cd(int argc, char **argv) {
  const char *dir = argc > 1 ? argv[1] : var_get("HOME");
  if (!dir) {
    err("cd: HOME not set");
    return 1;
  }
  if (chdir(dir) < 0) {
    err("cd: %s: %s", dir, strerror(errno));
    return 1;
  }
  char buf[PATH_MAX];
  const char *old = var_get("PWD");
  if (old) var_set("OLDPWD", old);
  if (getcwd(buf, sizeof buf)) var_set("PWD", buf);
  return 0;
}

static int bi_exit(int argc, char **argv) {
  int st = last_status;
  if (argc > 1) st = atoi(argv[1]);
  shell_exit(st);
  return st;
}

static int bi_return(int argc, char **argv) {
  ctl = CTL_RETURN;
  ctl_count = 1;
  return argc > 1 ? atoi(argv[1]) & 0xff : last_status;
}

static int bi_loopctl(int argc, char **argv) {
  int n = argc > 1 ? atoi(argv[1]) : 1;
  ctl = argv[0][0] == 'b' ? CTL_BREAK : CTL_CONTINUE;
  ctl_count = n < 1 ? 1 : n;
  return 0;
}

static int bi_shift(int argc, char **argv) {
  int n = argc > 1 ? atoi(argv[1]) : 1;
  if (n < 0 || n > npos) return 1;
  pos += n;
  npos -= n;
  return 0;
}

static int bi_export(int argc, char **argv) {
  int is_ro = !strcmp(argv[0], "readonly");
  if (argc == 1) {
    for (int i = 0; i < nvars; i++) {
      if (!vars[i].val || !(is_ro ? vars[i].readonly : vars[i].exported)) continue;
      Buf b = {0};
      b_puts(&b, argv[0]);
      b_putc(&b, ' ');
      b_puts(&b, vars[i].name);
      b_puts(&b, "='");
      for (const char *s = vars[i].val; *s; s++) {
        if (*s == '\'') b_puts(&b, "'\\''");
        else b_putc(&b, *s);
      }
      b_puts(&b, "'\n");
      if (write_all(1, b.p, b.n) < 0) { /* reader went away */ }
      free(b.p);
    }
    return 0;
  }
  int st = 0;
  for (int i = 1; i < argc; i++) {
    size_t nl;
    char *eq = strchr(argv[i], '=');
    char *name = eq ? xstrndup(argv[i], (size_t)(eq - argv[i])) : xstrdup(argv[i]);
    nl = strlen(name);
    if (!valid_name_n(name, nl)) {
      err("%s: bad variable name", name);
      st = 1;
      free(name);
      continue;
    }
    if (eq && var_set(name, eq + 1) < 0) st = 1;
    Var *v = var_lookup(name);
    if (!v) v = var_create(name);
    if (is_ro) v->readonly = 1;
    else v->exported = 1;
    free(name);
  }
  return st;
}

static int bi_unset(int argc, char **argv) {
  int st = 0, fn = 0, i = 1;
  if (i < argc && !strcmp(argv[i], "-f")) fn = 1, i++;
  else if (i < argc && !strcmp(argv[i], "-v")) i++;
  for (; i < argc; i++) {
    if (fn) func_remove(argv[i]);
    else if (var_unset(argv[i]) < 0) st = 1;
  }
  return st;
}

static int bi_set(int argc, char **argv) {
  int i = 1;
  if (argc == 1) return 0;
  for (; i < argc; i++) {
    const char *a = argv[i];
    if (!strcmp(a, "--")) {
      i++;
      goto positional;
    }
    if ((a[0] != '-' && a[0] != '+') || !a[1]) break;
    int on = a[0] == '-';
    if (!strcmp(a + 1, "o")) {
      if (i + 1 >= argc) return 2;
      const char *o = argv[++i];
      if (!strcmp(o, "pipefail")) opt_pipefail = on;
      else if (!strcmp(o, "errexit")) opt_errexit = on;
      else if (!strcmp(o, "nounset")) opt_nounset = on;
      else if (!strcmp(o, "noglob")) opt_noglob = on;
      else {
        err("set: unknown option: %s", o);
        return 2;
      }
      continue;
    }
    for (const char *f = a + 1; *f; f++) {
      if (*f == 'e') opt_errexit = on;
      else if (*f == 'u') opt_nounset = on;
      else if (*f == 'f') opt_noglob = on;
      else {
        err("set: unknown option: %c", *f);
        return 2;
      }
    }
  }
positional:
  if (i < argc) {
    SL l = {0};
    for (; i < argc; i++) sl_add(&l, xstrdup(argv[i]));
    set_positional(&l);
  } else if (!strcmp(argv[argc - 1], "--")) {
    SL l = {0};
    sl_init(&l);
    set_positional(&l);
  }
  return 0;
}

static int bi_eval(int argc, char **argv) {
  Buf b = {0};
  for (int i = 1; i < argc; i++) {
    if (i > 1) b_putc(&b, ' ');
    b_puts(&b, argv[i]);
  }
  int st = run_string(b_str(&b), "eval");
  free(b.p);
  return st;
}

static char *slurp(const char *path) {
  int fd = open(path, O_RDONLY);
  if (fd < 0) return NULL;
  Buf b = {0};
  char tmp[8192];
  ssize_t r;
  while ((r = read(fd, tmp, sizeof tmp)) > 0) b_putn(&b, tmp, (size_t)r);
  close(fd);
  return b.p ? b.p : xstrdup("");
}

static int bi_dot(int argc, char **argv) {
  if (argc < 2) {
    err(".: filename argument required");
    return 2;
  }
  char *path = argv[1], *found = NULL;
  if (!strchr(path, '/')) {
    int e;
    found = find_command(path, &e); /* also finds non-executable files via stat */
    if (!found) {
      struct stat st;
      if (stat(path, &st) == 0) path = argv[1];
      else {
        err(".: %s: not found", path);
        return 1;
      }
    } else {
      path = found;
    }
  }
  char *text = slurp(path);
  if (!text) {
    err(".: %s: %s", path, strerror(errno));
    return 1;
  }
  return run_string(text, path);
}

static int bi_wait(int argc, char **argv);

static int bi_read(int argc, char **argv) {
  int raw = 0, i = 1;
  if (i < argc && !strcmp(argv[i], "-r")) raw = 1, i++;
  Buf line = {0};
  int got = 0, eof = 0;
  for (;;) {
    char c;
    ssize_t r = read(0, &c, 1);
    if (r < 0 && errno == EINTR) continue;
    if (r <= 0) {
      eof = 1;
      break;
    }
    got = 1;
    if (c == '\\' && !raw) {
      char d;
      if (read(0, &d, 1) == 1) {
        if (d == '\n') continue;
        b_putc(&line, d);
      }
      continue;
    }
    if (c == '\n') break;
    b_putc(&line, c);
  }
  const char *ifs = ifs_value();
  const char *s = b_str(&line);
  int nvar = argc - i;
  if (nvar == 0) {
    var_set("REPLY", s);
  }
  for (int k = 0; k < nvar; k++) {
    while (*s && strchr(ifs, *s) && (*s == ' ' || *s == '\t' || *s == '\n')) s++;
    if (k == nvar - 1) {
      size_t n = strlen(s);
      while (n > 0 && strchr(ifs, s[n - 1]) && (s[n - 1] == ' ' || s[n - 1] == '\t' || s[n - 1] == '\n')) n--;
      char *v = xstrndup(s, n);
      var_set(argv[i + k], v);
      free(v);
      s += strlen(s);
    } else {
      size_t n = 0;
      while (s[n] && !strchr(ifs, s[n])) n++;
      char *v = xstrndup(s, n);
      var_set(argv[i + k], v);
      free(v);
      s += n;
      if (*s) s++;
    }
  }
  free(line.p);
  return eof && !got ? 1 : eof ? 1 : 0;
}

static int bi_test(int argc, char **argv) {
  int end = argc;
  if (!strcmp(argv[0], "[")) {
    if (strcmp(argv[argc - 1], "]")) {
      err("[: missing ]");
      return 2;
    }
    end--;
  }
  char **a = argv + 1;
  int n = end - 1, neg = 0;
  if (n > 0 && !strcmp(a[0], "!") && n != 1) {
    neg = 1;
    a++;
    n--;
  }
  int r;
  struct stat st;
  if (n == 0) r = 0;
  else if (n == 1) r = a[0][0] != '\0' ? 1 : 0, r = !r;
  else if (n == 2) {
    const char *o = a[0], *v = a[1];
    if (!strcmp(o, "-n")) r = *v ? 0 : 1;
    else if (!strcmp(o, "-z")) r = *v ? 1 : 0;
    else if (!strcmp(o, "-e")) r = stat(v, &st) == 0 ? 0 : 1;
    else if (!strcmp(o, "-f")) r = stat(v, &st) == 0 && S_ISREG(st.st_mode) ? 0 : 1;
    else if (!strcmp(o, "-d")) r = stat(v, &st) == 0 && S_ISDIR(st.st_mode) ? 0 : 1;
    else if (!strcmp(o, "-r")) r = access(v, R_OK) == 0 ? 0 : 1;
    else if (!strcmp(o, "-w")) r = access(v, W_OK) == 0 ? 0 : 1;
    else if (!strcmp(o, "-x")) r = access(v, X_OK) == 0 ? 0 : 1;
    else if (!strcmp(o, "-s")) r = stat(v, &st) == 0 && st.st_size > 0 ? 0 : 1;
    else {
      err("test: unknown operator %s", o);
      return 2;
    }
  } else if (n == 3) {
    const char *l = a[0], *o = a[1], *rr = a[2];
    if (!strcmp(o, "=") || !strcmp(o, "==")) r = strcmp(l, rr) == 0 ? 0 : 1;
    else if (!strcmp(o, "!=")) r = strcmp(l, rr) != 0 ? 0 : 1;
    else {
      long x = atol(l), y = atol(rr);
      if (!strcmp(o, "-eq")) r = x == y ? 0 : 1;
      else if (!strcmp(o, "-ne")) r = x != y ? 0 : 1;
      else if (!strcmp(o, "-lt")) r = x < y ? 0 : 1;
      else if (!strcmp(o, "-le")) r = x <= y ? 0 : 1;
      else if (!strcmp(o, "-gt")) r = x > y ? 0 : 1;
      else if (!strcmp(o, "-ge")) r = x >= y ? 0 : 1;
      else {
        err("test: unknown operator %s", o);
        return 2;
      }
    }
  } else {
    err("test: too many arguments");
    return 2;
  }
  return neg ? !r : r;
}

/* Asynchronous children, so that "wait" can report their status (XCU 2.9.3.1). */
static struct {
  pid_t pid;
  int status, reaped;
} jobs[1024];
static int njobs;

static int bi_wait(int argc, char **argv) {
  if (argc == 1) {
    for (int i = 0; i < njobs; i++)
      if (!jobs[i].reaped) {
        jobs[i].status = wait_pid(jobs[i].pid);
        jobs[i].reaped = 1;
      }
    return 0;
  }
  int st = 0;
  for (int k = 1; k < argc; k++) {
    pid_t pid = (pid_t)atol(argv[k]);
    int found = -1;
    for (int i = 0; i < njobs; i++)
      if (jobs[i].pid == pid) found = i;
    if (found < 0) {
      st = 127;
      continue;
    }
    if (!jobs[found].reaped) {
      jobs[found].status = wait_pid(pid);
      jobs[found].reaped = 1;
    }
    st = jobs[found].status;
  }
  return st;
}

static const struct {
  const char *name;
  Builtin fn;
  int special;
} builtins[] = {
    {":", bi_colon, 1},     {".", bi_dot, 1},       {"break", bi_loopctl, 1},
    {"continue", bi_loopctl, 1}, {"eval", bi_eval, 1}, {"exec", NULL, 1},
    {"exit", bi_exit, 1},   {"export", bi_export, 1}, {"readonly", bi_export, 1},
    {"return", bi_return, 1}, {"set", bi_set, 1},   {"shift", bi_shift, 1},
    {"unset", bi_unset, 1}, {"cd", bi_cd, 0},       {"echo", bi_echo, 0},
    {"false", bi_false, 0}, {"pwd", bi_pwd, 0},     {"read", bi_read, 0},
    {"test", bi_test, 0},   {"[", bi_test, 0},      {"true", bi_true, 0},
    {"wait", bi_wait, 0},
};

static int find_builtin(const char *name) {
  for (size_t i = 0; i < sizeof builtins / sizeof builtins[0]; i++)
    if (!strcmp(builtins[i].name, name)) return (int)i;
  return -1;
}

/* -- functions ----------------------------------------------------- */

static int call_function(Func *f, char **argv, int argc) {
  char **saved_pos = pos;
  int saved_n = npos;
  SL l = {0};
  for (int i = 1; i < argc; i++) sl_add(&l, xstrdup(argv[i]));
  if (!l.v) sl_init(&l);
  set_positional(&l);
  int st = run_node(f->body);
  if (ctl == CTL_RETURN) ctl = CTL_NONE;
  pos = saved_pos;
  npos = saved_n;
  return st;
}

/* -- simple commands ----------------------------------------------- */

typedef struct {
  char *name, *old;
  int had, oldexp;
} Saved;

static int is_declutil(const char *name) { return !strcmp(name, "export") || !strcmp(name, "readonly"); }

static int run_simple(Node *n, int in_child) {
  SL argv = {0};
  int named = 0, declutil = 0;
  cmdsub_status = -1;
  for (int i = 0; i < n->words.n; i++) {
    const char *w = n->words.v[i];
    /* declaration utilities expand NAME=value operands without field splitting
     * (POSIX.1-2024 XCU 2.9.1.1) */
    if (named && declutil && looks_assign_n(w, NULL)) sl_add(&argv, expand_str(w, 0, NULL));
    else expand_fields(w, &argv);
    if (!named && argv.n > 0) {
      named = 1;
      declutil = is_declutil(argv.v[0]);
    }
  }
  /* assignments are expanded after the words (XCU 2.9.1.1, step 4) */
  SL anames = {0}, avals = {0};
  for (int i = 0; i < n->assigns.n; i++) {
    const char *a = n->assigns.v[i];
    size_t nl;
    looks_assign_n(a, &nl);
    sl_add(&anames, xstrndup(a, nl));
    sl_add(&avals, expand_assign_value(a + nl + 1));
  }
  if (argv.n == 0) {
    for (int i = 0; i < anames.n; i++)
      if (var_set(anames.v[i], avals.v[i]) < 0) shell_exit(2); /* XCU 2.8.1: assignment error */
    RS rs = {{0}, {0}, 0};
    int st = 0;
    if (apply_redirs(n->redirs, &rs) < 0) st = 1;
    rs_restore(&rs);
    return st ? st : cmdsub_status >= 0 ? cmdsub_status : 0;
  }
  const char *cmd = argv.v[0];
  int bi = strchr(cmd, '/') ? -1 : find_builtin(cmd);
  int special = bi >= 0 && builtins[bi].special;
  Func *fn = !special && !strchr(cmd, '/') ? func_find(cmd) : NULL;
  int is_exec = bi >= 0 && !strcmp(cmd, "exec");
  Saved *sv = xmalloc((size_t)(anames.n + 1) * sizeof *sv);
  for (int i = 0; i < anames.n; i++) {
    Var *v = var_lookup(anames.v[i]);
    sv[i].name = anames.v[i];
    sv[i].had = v && v->val;
    sv[i].old = v && v->val ? xstrdup(v->val) : NULL;
    sv[i].oldexp = v ? v->exported : 0;
    if (var_set(anames.v[i], avals.v[i]) < 0) shell_exit(2);
    var_lookup(anames.v[i])->exported = 1;
  }
  int st;
  if (is_exec) {
    /* exec: redirections are permanent; with a command, replace the process */
    if (apply_redirs(n->redirs, NULL) < 0) shell_exit(1);
    if (argv.n == 1) {
      st = 0;
    } else {
      child_exec(argv.v + 1);
      st = 127;
    }
  } else if (bi >= 0 || fn) {
    RS rs = {{0}, {0}, 0};
    if (apply_redirs(n->redirs, &rs) < 0) {
      rs_restore(&rs);
      if (special) shell_exit(1); /* XCU 2.8.1: redirection error with a special built-in */
      st = 1;
    } else {
      st = bi >= 0 ? builtins[bi].fn(argv.n, argv.v) : call_function(fn, argv.v, argv.n);
      rs_restore(&rs);
    }
  } else if (in_child) {
    if (apply_redirs(n->redirs, NULL) < 0) shell_exit(1);
    child_exec(argv.v);
    st = 127;
  } else {
    pid_t pid = xfork();
    if (pid == 0) {
      if (apply_redirs(n->redirs, NULL) < 0) shell_exit(1);
      child_exec(argv.v);
    }
    st = pid < 0 ? 2 : wait_pid(pid);
  }
  if (!special) {
    for (int i = anames.n - 1; i >= 0; i--) { /* temporary assignments end here */
      Var *v = var_lookup(sv[i].name);
      if (!v) continue;
      free(v->val);
      v->val = sv[i].old;
      v->exported = sv[i].oldexp;
      if (!sv[i].had) v->exported = 0;
    }
  }
  free(sv);
  return st;
}

/* -- pipelines and lists ------------------------------------------- */

static int check_errexit(int st) {
  if (st != 0 && opt_errexit && !noerr && ctl == CTL_NONE) shell_exit(st);
  return st;
}

static int run_pipeline(Node *n) {
  int nc = n->ncmds;
  pid_t *pids = xmalloc((size_t)nc * sizeof *pids);
  int prev = -1, pfd[2] = {-1, -1};
  if (n->bang) noerr++;
  for (int i = 0; i < nc; i++) {
    pfd[0] = pfd[1] = -1;
    if (i < nc - 1 && pipe_cloexec(pfd) < 0) {
      err("pipe: %s", strerror(errno));
      pids[i] = -1;
      continue;
    }
    pid_t pid = xfork();
    if (pid == 0) {
      if (prev >= 0 && prev != 0) dup2(prev, 0);
      if (pfd[1] >= 0 && pfd[1] != 1) dup2(pfd[1], 1);
      if (prev > 2) close(prev);
      if (pfd[0] > 2) close(pfd[0]);
      if (pfd[1] > 2) close(pfd[1]);
      shell_exit(run_child_node(n->cmds[i]));
    }
    pids[i] = pid;
    if (prev >= 0) close(prev);
    if (pfd[1] >= 0) close(pfd[1]);
    prev = pfd[0];
  }
  int st = 0, failed = 0;
  for (int i = 0; i < nc; i++) {
    int s = pids[i] < 0 ? 2 : wait_pid(pids[i]);
    if (i == nc - 1) st = s;
    if (s != 0) failed = s; /* pipefail: the last non-zero status */
  }
  if (opt_pipefail && failed) st = failed;
  if (n->bang) {
    noerr--;
    st = st == 0 ? 1 : 0;
  }
  free(pids);
  return st;
}

static int run_async(Node *n) {
  pid_t pid = xfork();
  if (pid < 0) return 2;
  if (pid == 0) {
    /* XCU 2.9.3.1 and 2.12: without job control, stdin is /dev/null and
     * SIGINT and SIGQUIT are ignored; explicit redirections override stdin. */
    signal(SIGINT, SIG_IGN);
    signal(SIGQUIT, SIG_IGN);
    int fd = open("/dev/null", O_RDONLY);
    if (fd >= 0 && fd != 0) {
      dup2(fd, 0);
      close(fd);
    }
    shell_exit(run_child_node(n->a));
  }
  last_async = pid;
  if (njobs < (int)(sizeof jobs / sizeof jobs[0])) {
    jobs[njobs].pid = pid;
    jobs[njobs].reaped = 0;
    njobs++;
  }
  return 0;
}

static int loop_ctl(void) { /* returns 1 if the enclosing loop must stop */
  if (ctl == CTL_NONE) return 0;
  if (ctl == CTL_RETURN) return 1;
  if (--ctl_count > 0) return 1; /* propagate to an outer loop */
  int is_break = ctl == CTL_BREAK;
  ctl = CTL_NONE;
  return is_break;
}

static int run_node_redirs(Node *n, int (*body)(Node *)) {
  RS rs = {{0}, {0}, 0};
  if (apply_redirs(n->redirs, &rs) < 0) {
    rs_restore(&rs);
    return 1;
  }
  int st = body(n);
  rs_restore(&rs);
  return st;
}

static int body_brace(Node *n) { return run_node(n->a); }

static int body_if(Node *n) {
  noerr++;
  int c = run_node(n->a);
  noerr--;
  if (ctl) return c;
  if (c == 0) return run_node(n->b);
  return n->c ? run_node(n->c) : 0;
}

static int body_while(Node *n) {
  int st = 0;
  for (;;) {
    noerr++;
    int c = run_node(n->a);
    noerr--;
    if (ctl && loop_ctl()) break;
    if ((c == 0) == (n->type == N_UNTIL)) break;
    st = run_node(n->b);
    if (loop_ctl()) break;
  }
  return st;
}

static int body_for(Node *n) {
  SL items = {0};
  if (n->has_in) {
    for (int i = 0; i < n->words.n; i++) expand_fields(n->words.v[i], &items);
  } else {
    for (int i = 0; i < npos; i++) sl_add(&items, xstrdup(pos[i]));
  }
  int st = 0;
  for (int i = 0; i < items.n; i++) {
    if (var_set(n->name, items.v[i]) < 0) shell_exit(2);
    st = run_node(n->a);
    if (loop_ctl()) break;
  }
  return st;
}

static int body_case(Node *n) {
  char *w = expand_str(n->name, 0, NULL);
  int st = 0;
  for (int i = 0; i < n->nitems; i++) {
    for (int k = 0; k < n->items[i].pats.n; k++) {
      char *mask;
      char *p = expand_str(n->items[i].pats.v[k], 0, &mask);
      Buf pat = {0};
      for (size_t j = 0; p[j]; j++) {
        if (mask[j] && strchr("*?[]\\", p[j])) b_putc(&pat, '\\');
        b_putc(&pat, (unsigned char)p[j]);
      }
      int m = fnmatch(b_str(&pat), w, 0) == 0;
      free(p), free(mask), free(pat.p);
      if (m) {
        free(w);
        return n->items[i].body ? run_node(n->items[i].body) : 0;
      }
    }
  }
  free(w);
  return st;
}

static int run_subshell(Node *n) {
  pid_t pid = xfork();
  if (pid < 0) return 2;
  if (pid == 0) {
    if (apply_redirs(n->redirs, NULL) < 0) shell_exit(1);
    shell_exit(run_node(n->a));
  }
  return wait_pid(pid);
}

static int run_node(Node *n) {
  int st = 0;
  switch (n->type) {
  case N_SIMPLE:
    st = check_errexit(run_simple(n, 0));
    break;
  case N_PIPE:
    st = check_errexit(run_pipeline(n));
    break;
  case N_AND:
  case N_OR:
    noerr++;
    st = run_node(n->a);
    noerr--;
    if (!ctl && ((n->type == N_AND) == (st == 0))) st = run_node(n->b);
    else if (!ctl && n->type == N_AND && st != 0) check_errexit(0);
    break;
  case N_SEQ:
    st = run_node(n->a);
    if (!ctl) st = run_node(n->b);
    break;
  case N_ASYNC:
    st = run_async(n);
    break;
  case N_SUBSHELL:
    st = check_errexit(run_subshell(n));
    break;
  case N_BRACE:
    st = run_node_redirs(n, body_brace);
    break;
  case N_IF:
    st = run_node_redirs(n, body_if);
    break;
  case N_WHILE:
  case N_UNTIL:
    st = run_node_redirs(n, body_while);
    break;
  case N_FOR:
    st = run_node_redirs(n, body_for);
    break;
  case N_CASE:
    st = run_node_redirs(n, body_case);
    break;
  case N_FUNC:
    func_define(n->name, n->a);
    st = 0;
    break;
  }
  last_status = st;
  return st;
}

/* Run a command in a process that already exists (a pipeline stage, an
 * asynchronous list): a simple external command is exec'd without a second fork. */
static int run_child_node(Node *n) {
  if (n->type == N_SIMPLE) return run_simple(n, 1);
  return run_node(n);
}

/* ------------------------------------------------------------------ */
/* Driver                                                              */
/* ------------------------------------------------------------------ */

/* Parse and execute one complete_command at a time (XCU 2.3: a command is
 * executed before the next one is tokenized), so earlier commands run even if a
 * later line has a syntax error. */
static int run_parser(Parser *p) {
  int st = 0;
  for (;;) {
    Node *n = parse_line(p);
    if (!n) break;
    st = run_node(n);
    if (ctl == CTL_RETURN) break;
  }
  return st;
}

static int run_string(const char *text, const char *name) {
  Parser p;
  memset(&p, 0, sizeof p);
  p.buf = xstrdup(text);
  p.len = strlen(text);
  p.fd = -1;
  p.line = 1;
  p.name = name;
  return run_parser(&p);
}

static void init_env(void) {
  for (char **e = environ; e && *e; e++) {
    char *eq = strchr(*e, '=');
    if (!eq || !valid_name_n(*e, (size_t)(eq - *e))) continue;
    char *name = xstrndup(*e, (size_t)(eq - *e));
    var_set(name, eq + 1);
    var_lookup(name)->exported = 1;
    free(name);
  }
  var_set("IFS", " \t\n"); /* XCU 2.5.3: the shell sets IFS itself, ignoring the environment */
  if (!var_get("PATH")) var_set("PATH", "/usr/bin:/bin");
  char cwd[PATH_MAX];
  if (getcwd(cwd, sizeof cwd)) var_set("PWD", cwd);
}

static void find_self(const char *argv0) {
  char buf[PATH_MAX];
  if (strchr(argv0, '/')) {
    self_path = realpath(argv0, buf) ? xstrdup(buf) : xstrdup(argv0);
    return;
  }
  int e;
  char *p = find_command(argv0, &e);
  if (p && realpath(p, buf)) self_path = xstrdup(buf);
}

int main(int argc, char **argv) {
  int i = 1;
  const char *cmd = NULL;
  main_pid = getpid();
  find_self(argv[0]);
  init_env();
  for (; i < argc; i++) {
    const char *a = argv[i];
    if (!strcmp(a, "--")) {
      i++;
      break;
    }
    if (a[0] != '-' || !a[1]) break;
    if (!strcmp(a, "-c")) {
      if (i + 1 >= argc) {
        err("-c: option requires an argument");
        return 2;
      }
      cmd = argv[++i];
    } else if (!strcmp(a, "-o") && i + 1 < argc) {
      i++;
      if (!strcmp(argv[i], "pipefail")) opt_pipefail = 1;
      else {
        err("-o %s: unsupported", argv[i]);
        return 2;
      }
    } else {
      for (const char *f = a + 1; *f; f++) {
        if (*f == 'e') opt_errexit = 1;
        else if (*f == 'u') opt_nounset = 1;
        else if (*f == 'f') opt_noglob = 1;
        else {
          err("unknown option: -%c", *f);
          return 2;
        }
      }
    }
  }
  SL params = {0};
  Parser p;
  memset(&p, 0, sizeof p);
  p.fd = -1;
  p.line = 1;
  if (cmd) {
    if (i < argc) arg0 = argv[i++];
    p.buf = xstrdup(cmd);
    p.len = strlen(cmd);
    p.name = "-c";
  } else if (i < argc) {
    arg0 = argv[i++];
    p.buf = slurp(arg0);
    if (!p.buf) {
      err("%s: %s", arg0, strerror(errno));
      return errno == ENOENT ? 127 : 126;
    }
    p.len = strlen(p.buf);
    p.name = arg0;
  } else {
    p.fd = 0; /* standard input, read one line at a time */
    p.name = "stdin";
  }
  for (; i < argc; i++) sl_add(&params, xstrdup(argv[i]));
  if (!params.v) sl_init(&params);
  set_positional(&params);
  shell_exit(run_parser(&p));
  return 0;
}
