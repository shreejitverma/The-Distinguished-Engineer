/*
 * journal_probe: byte-exact models of three journald behaviors, runnable on any POSIX host.
 *
 *   encode FIELD=VALUE...      native-protocol datagram on stdout (--entry starts a new entry,
 *                              --gen=N expands to F1=x ... FN=x)
 *   parse                      datagram on stdin -> export-format entries on stdout
 *                              (model of manager_process_entry in journald-native.c)
 *   roundtrip DIR FIELD=...    encode, send over a real AF_UNIX SOCK_DGRAM socket in DIR,
 *                              receive, parse, print export format
 *   send-big DIR               send a 16 MiB datagram; print the errno name
 *   ratelimit US BURST AVAIL   stdin "TS PRIO" lines -> "TS PRIO RESULT"
 *                              (model of journal_ratelimit_test in journald-rate-limit.c)
 *   export-dump                export-format stream on stdin -> field table
 *   stream-id                  print "st_dev:st_ino" of descriptor 2 (the JOURNAL_STREAM value)
 *
 * This is a model, not journald: it adds only _TRANSPORT=journal, never the kernel-attested
 * credential fields (_PID, _UID, ...), and treats every byte >= 0x80 as printable text.
 */
#define _POSIX_C_SOURCE 200809L
#include <errno.h>
#include <poll.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <unistd.h>

/* Limits copied from systemd main 263~rc1 src/libsystemd/sd-journal/journal-def.h. */
#define ENTRY_FIELD_COUNT_MAX 1024u
#define DATA_SIZE_MAX (1024u * 1024u * 768u)
#define ENTRY_SIZE_MAX (1024u * 1024u * 770u)

typedef struct {
  unsigned char *p;
  size_t len;
  size_t cap;
} Buf;

static void die(const char *msg) {
  fprintf(stderr, "journal_probe: %s\n", msg);
  exit(2);
}

static void buf_put(Buf *b, const void *d, size_t n) {
  if (b->len + n > b->cap) {
    size_t cap = b->cap ? b->cap : 256;
    while (cap < b->len + n) {
      cap *= 2;
    }
    b->p = realloc(b->p, cap);
    if (!b->p) {
      die("out of memory");
    }
    b->cap = cap;
  }
  if (n > 0) {
    memcpy(b->p + b->len, d, n);
  }
  b->len += n;
}

static void buf_put_str(Buf *b, const char *s) { buf_put(b, s, strlen(s)); }

static void buf_put_le64(Buf *b, uint64_t v) {
  unsigned char le[8];
  for (int i = 0; i < 8; i++) {
    le[i] = (unsigned char)((v >> (8 * i)) & 0xff);
  }
  buf_put(b, le, sizeof le);
}

static void read_all(int fd, Buf *b) {
  unsigned char tmp[65536];
  for (;;) {
    ssize_t n = read(fd, tmp, sizeof tmp);
    if (n < 0) {
      die("read failed");
    }
    if (n == 0) {
      return;
    }
    buf_put(b, tmp, (size_t)n);
  }
}

static void write_all(int fd, const void *d, size_t n) {
  const unsigned char *p = d;
  while (n > 0) {
    ssize_t w = write(fd, p, n);
    if (w < 0) {
      die("write failed");
    }
    p += w;
    n -= (size_t)w;
  }
}

/* Native protocol, client side: the two serializations of the protocol document. */
static void encode_field(Buf *b, const char *kv) {
  const char *eq = strchr(kv, '=');
  if (!eq || eq == kv || memchr(kv, '\n', (size_t)(eq - kv))) {
    die("field must be NAME=VALUE with a name free of newlines");
  }
  size_t klen = (size_t)(eq - kv);
  size_t vlen = strlen(eq + 1);
  if (memchr(eq + 1, '\n', vlen)) {
    buf_put(b, kv, klen);
    buf_put_str(b, "\n");
    buf_put_le64(b, (uint64_t)vlen);
    buf_put(b, eq + 1, vlen);
  } else {
    buf_put(b, kv, klen + 1 + vlen);
  }
  buf_put_str(b, "\n");
}

static void encode_args(Buf *b, int argc, char **argv) {
  for (int i = 0; i < argc; i++) {
    if (strcmp(argv[i], "--entry") == 0) {
      buf_put_str(b, "\n");
    } else if (strncmp(argv[i], "--gen=", 6) == 0) {
      long n = strtol(argv[i] + 6, NULL, 10);
      for (long k = 1; k <= n; k++) {
        char kv[64];
        snprintf(kv, sizeof kv, "F%ld=x", k);
        encode_field(b, kv);
      }
    } else {
      encode_field(b, argv[i]);
    }
  }
}

/* journal_field_valid(p, l, allow_protected=false) from sd-journal/journal-file.c. */
static int field_name_valid(const unsigned char *p, size_t l) {
  if (l == 0 || l > 64 || p[0] == '_' || (p[0] >= '0' && p[0] <= '9')) {
    return 0;
  }
  for (size_t i = 0; i < l; i++) {
    if (!((p[i] >= 'A' && p[i] <= 'Z') || (p[i] >= '0' && p[i] <= '9') || p[i] == '_')) {
      return 0;
    }
  }
  return 1;
}

/* Export format: a field is text unless it holds a control byte other than TAB, or DEL. */
static int value_is_text(const unsigned char *v, size_t n) {
  for (size_t i = 0; i < n; i++) {
    if ((v[i] < 32 && v[i] != 9) || v[i] == 127) {
      return 0;
    }
  }
  return 1;
}

static void export_field(Buf *out, const unsigned char *name, size_t nl, const unsigned char *v,
                         size_t vl) {
  buf_put(out, name, nl);
  if (value_is_text(v, vl)) {
    buf_put_str(out, "=");
    buf_put(out, v, vl);
  } else {
    buf_put_str(out, "\n");
    buf_put_le64(out, (uint64_t)vl);
    buf_put(out, v, vl);
  }
  buf_put_str(out, "\n");
}

static uint64_t read_le64(const unsigned char *p) {
  uint64_t v = 0;
  for (int i = 7; i >= 0; i--) {
    v = (v << 8) | p[i];
  }
  return v;
}

/*
 * Model of manager_process_entry(): fills `entry` with accepted fields and returns the number of
 * accepted fields; *consumed counts bytes used. Returns -1 when the entry is dropped.
 */
static int process_entry(const unsigned char *buf, size_t size, size_t *pos, Buf *entry) {
  size_t n = 0;
  size_t entry_size = 0;
  const unsigned char *p = buf + *pos;
  size_t remaining = size - *pos;

  while (remaining > 0) {
    const unsigned char *e = memchr(p, '\n', remaining);
    if (!e) {
      break; /* trailing noise */
    }
    if (e == p) { /* entry separator */
      remaining -= 1;
      p += 1;
      break;
    }
    if (*p == '.' || *p == '#') { /* control commands and comments are skipped */
      remaining -= (size_t)(e - p) + 1;
      p = e + 1;
      continue;
    }
    if (n >= ENTRY_FIELD_COUNT_MAX) {
      return -1;
    }
    const unsigned char *q = memchr(p, '=', (size_t)(e - p));
    if (q) {
      size_t l = (size_t)(e - p);
      if (field_name_valid(p, (size_t)(q - p))) {
        if (l > DATA_SIZE_MAX || entry_size + l + n + 1 > ENTRY_SIZE_MAX) {
          return -1;
        }
        export_field(entry, p, (size_t)(q - p), q + 1, l - (size_t)(q - p) - 1);
        entry_size += l;
        n++;
      }
      remaining -= l + 1;
      p = e + 1;
    } else {
      if (remaining < (size_t)(e - p) + 1 + 8 + 1) {
        break;
      }
      uint64_t l = read_le64(e + 1);
      if (l > DATA_SIZE_MAX) {
        return -1;
      }
      uint64_t total = (uint64_t)(e - p) + 1 + l;
      if (entry_size + total + n + 1 > ENTRY_SIZE_MAX) {
        return -1;
      }
      if ((uint64_t)remaining < (uint64_t)(e - p) + 1 + 8 + l + 1 || e[1 + 8 + l] != '\n') {
        break;
      }
      if (field_name_valid(p, (size_t)(e - p))) {
        export_field(entry, p, (size_t)(e - p), e + 1 + 8, (size_t)l);
        entry_size += (size_t)total;
        n++;
      }
      size_t used = (size_t)(e - p) + 1 + 8 + (size_t)l + 1;
      remaining -= used;
      p += used;
    }
  }
  *pos = size - remaining;
  if (n > 0) {
    export_field(entry, (const unsigned char *)"_TRANSPORT", 10, (const unsigned char *)"journal",
                 7);
  }
  return (int)n;
}

/* Loop of manager_process_native_message(): entries until one yields no accepted field. */
static void parse_datagram(const unsigned char *buf, size_t size, Buf *out) {
  size_t pos = 0;
  while (pos < size) {
    Buf entry = {0};
    int n = process_entry(buf, size, &pos, &entry);
    if (n > 0) {
      buf_put(out, entry.p, entry.len);
      buf_put_str(out, "\n");
    }
    free(entry.p);
    if (n <= 0) {
      return;
    }
  }
}

static int cmd_encode(int argc, char **argv) {
  Buf b = {0};
  encode_args(&b, argc, argv);
  write_all(1, b.p, b.len);
  free(b.p);
  return 0;
}

static int cmd_parse(void) {
  Buf in = {0};
  Buf out = {0};
  read_all(0, &in);
  parse_datagram(in.p, in.len, &out);
  write_all(1, out.p, out.len);
  free(in.p);
  free(out.p);
  return 0;
}

/* sun_path is only 104 or 108 bytes, so work from inside DIR with a short relative name. */
static int make_addr(const char *dir, struct sockaddr_un *sa) {
  if (chdir(dir) < 0) {
    return -1;
  }
  memset(sa, 0, sizeof *sa);
  sa->sun_family = AF_UNIX;
  strcpy(sa->sun_path, "j.sock");
  return 0;
}

static int cmd_roundtrip(int argc, char **argv) {
  struct sockaddr_un sa;
  if (argc < 2 || make_addr(argv[0], &sa) < 0) {
    die("usage: roundtrip DIR FIELD=VALUE...");
  }
  int srv = socket(AF_UNIX, SOCK_DGRAM, 0);
  if (srv < 0 || bind(srv, (struct sockaddr *)&sa, sizeof sa) < 0) {
    die("bind failed");
  }
  Buf dg = {0};
  encode_args(&dg, argc - 1, argv + 1);
  pid_t pid = fork();
  if (pid < 0) {
    die("fork failed");
  }
  if (pid == 0) {
    int cli = socket(AF_UNIX, SOCK_DGRAM, 0);
    if (cli < 0 || sendto(cli, dg.p, dg.len, 0, (struct sockaddr *)&sa, sizeof sa) < 0) {
      _exit(1);
    }
    _exit(0);
  }
  struct pollfd pfd = {.fd = srv, .events = POLLIN};
  int pr = poll(&pfd, 1, 10000);
  int status = 0;
  if (waitpid(pid, &status, 0) < 0 || !WIFEXITED(status) || WEXITSTATUS(status) != 0) {
    die("sender failed");
  }
  if (pr <= 0) {
    die("no datagram received within 10 s");
  }
  Buf rx = {0};
  rx.cap = dg.len + 1;
  rx.p = malloc(rx.cap);
  if (!rx.p) {
    die("out of memory");
  }
  ssize_t got = recv(srv, rx.p, rx.cap, 0);
  if (got < 0 || (size_t)got != dg.len || memcmp(rx.p, dg.p, dg.len) != 0) {
    die("datagram changed on the wire");
  }
  rx.len = (size_t)got;
  Buf out = {0};
  parse_datagram(rx.p, rx.len, &out);
  write_all(1, out.p, out.len);
  unlink("j.sock");
  return 0;
}

static const char *errno_name(int e) {
  switch (e) {
  case EMSGSIZE:
    return "EMSGSIZE";
  case ENOBUFS:
    return "ENOBUFS";
  case EAGAIN:
    return "EAGAIN";
  case ENOENT:
    return "ENOENT";
  default:
    return "OTHER";
  }
}

static int cmd_send_big(int argc, char **argv) {
  struct sockaddr_un sa;
  if (argc != 1 || make_addr(argv[0], &sa) < 0) {
    die("usage: send-big DIR");
  }
  int srv = socket(AF_UNIX, SOCK_DGRAM, 0);
  int cli = socket(AF_UNIX, SOCK_DGRAM, 0);
  if (srv < 0 || cli < 0 || bind(srv, (struct sockaddr *)&sa, sizeof sa) < 0) {
    die("socket setup failed");
  }
  size_t n = 16u * 1024u * 1024u;
  char *big = malloc(n);
  if (!big) {
    die("out of memory");
  }
  memset(big, 'x', n);
  memcpy(big, "MESSAGE=", 8);
  big[n - 1] = '\n';
  ssize_t w = sendto(cli, big, n, 0, (struct sockaddr *)&sa, sizeof sa);
  if (w < 0) {
    printf("send: %s\n", errno_name(errno));
  } else {
    printf("send: ok %zd\n", w);
  }
  unlink("j.sock");
  return 0;
}

/* Model of journal_ratelimit_test() for one group (one unit). */
typedef struct {
  uint64_t begin;
  unsigned num;
  unsigned suppressed;
} Pool;

static unsigned log2u64(uint64_t x) { return x > 1 ? (unsigned)__builtin_clzll(x) ^ 63U : 0; }

static unsigned burst_modulate(unsigned burst, uint64_t available) {
  unsigned k = log2u64(available);
  if (k <= 20) {
    return burst;
  }
  return (burst * (k - 16)) / 4;
}

static unsigned ratelimit_test(Pool pools[5], uint64_t ts, uint64_t interval, unsigned burst,
                               int priority, uint64_t available) {
  static const int priority_map[] = {0, 0, 0, 1, 2, 3, 3, 4};
  if (interval == 0 || burst == 0) {
    return 1;
  }
  burst = burst_modulate(burst, available);
  Pool *p = &pools[priority_map[priority]];
  if (p->begin == 0) {
    p->suppressed = 0;
    p->num = 1;
    p->begin = ts;
    return 1;
  }
  if (p->begin + interval < ts) {
    unsigned s = p->suppressed;
    p->suppressed = 0;
    p->num = 1;
    p->begin = ts;
    return 1 + s;
  }
  if (p->num < burst) {
    p->num++;
    return 1;
  }
  p->suppressed++;
  return 0;
}

static int cmd_ratelimit(int argc, char **argv) {
  if (argc != 3) {
    die("usage: ratelimit INTERVAL_US BURST AVAILABLE_BYTES");
  }
  uint64_t interval = strtoull(argv[0], NULL, 10);
  unsigned burst = (unsigned)strtoul(argv[1], NULL, 10);
  uint64_t avail = strtoull(argv[2], NULL, 10);
  Pool pools[5];
  memset(pools, 0, sizeof pools);
  unsigned long long ts;
  int prio;
  while (scanf("%llu %d", &ts, &prio) == 2) {
    if (prio < 0 || prio > 7 || ts == 0) {
      die("need TS > 0 and PRIO in 0..7");
    }
    printf("%llu %d %u\n", ts, prio, ratelimit_test(pools, ts, interval, burst, prio, avail));
  }
  return 0;
}

/* Reader for the journal export format; prints "NAME KIND LEN" per field. */
static int cmd_export_dump(void) {
  Buf in = {0};
  read_all(0, &in);
  size_t pos = 0;
  unsigned long entries = 0;
  unsigned nfields = 0;
  while (pos < in.len) {
    if (in.p[pos] == '\n') {
      if (nfields > 0) {
        printf("--\n");
        entries++;
        nfields = 0;
      }
      pos++;
      continue;
    }
    unsigned char *nl = memchr(in.p + pos, '\n', in.len - pos);
    if (!nl) {
      die("field line without newline");
    }
    unsigned char *eq = memchr(in.p + pos, '=', (size_t)(nl - (in.p + pos)));
    if (eq) {
      printf("%.*s %s %zu\n", (int)(eq - (in.p + pos)),
             (const char *)(in.p + pos), strncmp((const char *)(in.p + pos), "__", 2) == 0 ? "meta" : "text",
             (size_t)(nl - eq - 1));
      pos = (size_t)(nl - in.p) + 1;
    } else {
      size_t nlen = (size_t)(nl - (in.p + pos));
      if ((size_t)(in.p + in.len - nl) < 1 + 8) {
        die("truncated binary field");
      }
      uint64_t l = read_le64(nl + 1);
      size_t after = (size_t)(nl - in.p) + 1 + 8;
      if (l > in.len - after || in.len - after - l < 1 || in.p[after + l] != '\n') {
        die("binary field not terminated by newline");
      }
      printf("%.*s binary %llu\n", (int)nlen, (const char *)(in.p + pos), (unsigned long long)l);
      pos = after + (size_t)l + 1;
    }
    nfields++;
  }
  if (nfields > 0) {
    printf("--\n");
    entries++;
  }
  printf("entries=%lu\n", entries);
  free(in.p);
  return 0;
}

static int cmd_stream_id(void) {
  struct stat st;
  if (fstat(2, &st) < 0) {
    die("fstat(2) failed");
  }
  printf("%llu:%llu\n", (unsigned long long)st.st_dev, (unsigned long long)st.st_ino);
  return 0;
}

int main(int argc, char **argv) {
  if (argc < 2) {
    die("usage: journal_probe MODE [ARG...]");
  }
  const char *mode = argv[1];
  if (strcmp(mode, "encode") == 0) {
    return cmd_encode(argc - 2, argv + 2);
  }
  if (strcmp(mode, "parse") == 0) {
    return cmd_parse();
  }
  if (strcmp(mode, "roundtrip") == 0) {
    return cmd_roundtrip(argc - 2, argv + 2);
  }
  if (strcmp(mode, "send-big") == 0) {
    return cmd_send_big(argc - 2, argv + 2);
  }
  if (strcmp(mode, "ratelimit") == 0) {
    return cmd_ratelimit(argc - 2, argv + 2);
  }
  if (strcmp(mode, "export-dump") == 0) {
    return cmd_export_dump();
  }
  if (strcmp(mode, "stream-id") == 0) {
    return cmd_stream_id();
  }
  die("unknown mode");
  return 2;
}
