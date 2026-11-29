/*
 * agentlab: a toy agent, client and relay for the "ssh-agent and Forwarding" lab.
 *
 * It speaks the framing and the message numbers of RFC 9987 (uint32 length, byte type, contents)
 * with a made-up key type, so the lab can exercise the mechanisms around an agent without
 * OpenSSH or any crypto: socket permissions, peer credentials, locking, the size limit,
 * and what a relay (which is what agent forwarding is) does to the agent's view of its client.
 * The limits and the lock rules mirror OpenSSH's ssh-agent.c; the keys and signatures do not.
 *
 *   agentlab agent [-s|-c] [-t SECS] [-p PIDFILE] -a SOCKET
 *   agentlab relay [-t SECS] [-p PIDFILE] LISTEN_SOCKET TARGET_SOCKET
 *   agentlab client SOCKET COMMAND [ARG...]
 *   agentlab sunpath
 *   agentlab mode PATH
 */
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/un.h>
#include <unistd.h>

#if defined(__APPLE__)
#include <sys/ucred.h>
#endif

/* RFC 9987 section 8.1 message numbers. */
#define AGENT_FAILURE 5
#define AGENT_SUCCESS 6
#define AGENTC_REQUEST_IDENTITIES 11
#define AGENT_IDENTITIES_ANSWER 12
#define AGENTC_ADD_IDENTITY 17
#define AGENTC_REMOVE_IDENTITY 18
#define AGENTC_REMOVE_ALL_IDENTITIES 19
#define AGENTC_LOCK 22
#define AGENTC_UNLOCK 23
#define AGENTC_EXTENSION 27
#define AGENT_EXTENSION_RESPONSE 29

/* ssh-agent.c: AGENT_MAX_LEN, AGENT_MAX_IDENTITIES. */
#define MAX_MSG (256 * 1024)
#define MAX_KEYS 2048
#define MAX_CLIENTS 16
#define KEY_TYPE "toy@example.invalid"
#define EXT_PEER "peer@agentlab.invalid"

static volatile sig_atomic_t got_term;
static volatile sig_atomic_t got_keydrop;

static void on_term(int sig) {
  (void)sig;
  got_term = 1;
}

static void on_keydrop(int sig) {
  (void)sig;
  got_keydrop = 1;
}

static void die(const char *what) {
  fprintf(stderr, "agentlab: %s: %s\n", what, strerror(errno));
  exit(2);
}

/* ---- little-endian-free wire helpers (SSH wire encoding is big endian) ---- */

struct buf {
  unsigned char *p;
  size_t len;
  size_t cap;
};

static void buf_put(struct buf *b, const void *data, size_t n) {
  if (b->len + n > b->cap) {
    b->cap = (b->len + n) * 2 + 64;
    b->p = realloc(b->p, b->cap);
    if (b->p == NULL) {
      die("realloc");
    }
  }
  if (n > 0) {
    memcpy(b->p + b->len, data, n);
  }
  b->len += n;
}

static void buf_u8(struct buf *b, unsigned v) {
  unsigned char c = (unsigned char)v;
  buf_put(b, &c, 1);
}

static void buf_u32(struct buf *b, uint32_t v) {
  unsigned char c[4];
  c[0] = (unsigned char)(v >> 24);
  c[1] = (unsigned char)(v >> 16);
  c[2] = (unsigned char)(v >> 8);
  c[3] = (unsigned char)v;
  buf_put(b, c, 4);
}

static void buf_string(struct buf *b, const void *s, size_t n) {
  buf_u32(b, (uint32_t)n);
  buf_put(b, s, n);
}

struct cursor {
  const unsigned char *p;
  size_t left;
};

static int cur_u8(struct cursor *c, unsigned *v) {
  if (c->left < 1) {
    return -1;
  }
  *v = c->p[0];
  c->p++;
  c->left--;
  return 0;
}

static int cur_string(struct cursor *c, const unsigned char **s, size_t *n) {
  uint32_t len;
  if (c->left < 4) {
    return -1;
  }
  len = ((uint32_t)c->p[0] << 24) | ((uint32_t)c->p[1] << 16) | ((uint32_t)c->p[2] << 8) | c->p[3];
  c->p += 4;
  c->left -= 4;
  if (len > c->left) {
    return -1;
  }
  *s = c->p;
  *n = len;
  c->p += len;
  c->left -= len;
  return 0;
}

/* ---- peer credentials ---- */

static void peer_cred(int fd, uid_t *uid, unsigned *pid) {
  *uid = (uid_t)-1;
  *pid = 0;
#if defined(__linux__)
  {
    struct ucred uc;
    socklen_t len = sizeof(uc);
    if (getsockopt(fd, SOL_SOCKET, SO_PEERCRED, &uc, &len) == 0) {
      *uid = uc.uid;
      *pid = (unsigned)uc.pid;
    }
  }
#elif defined(__APPLE__)
  {
    gid_t gid;
    pid_t p = 0;
    socklen_t len = sizeof(p);
    if (getpeereid(fd, uid, &gid) != 0) {
      *uid = (uid_t)-1;
    }
    if (getsockopt(fd, 0 /* SOL_LOCAL */, 0x002 /* LOCAL_PEERPID */, &p, &len) == 0) {
      *pid = (unsigned)p;
    }
  }
#else
#error "agentlab supports Linux and macOS only"
#endif
}

/* ---- socket helpers ---- */

static int unix_addr(struct sockaddr_un *sa, const char *path) {
  memset(sa, 0, sizeof(*sa));
  sa->sun_family = AF_UNIX;
  if (strlen(path) >= sizeof(sa->sun_path)) {
    return -1;
  }
  strcpy(sa->sun_path, path);
  return 0;
}

static int listen_on(const char *path) {
  struct sockaddr_un sa;
  mode_t old;
  int fd;
  if (unix_addr(&sa, path) != 0) {
    fprintf(stderr, "agentlab: path \"%s\" too long for Unix domain socket (max %zu bytes)\n", path,
            sizeof(sa.sun_path) - 1);
    exit(2);
  }
  fd = socket(AF_UNIX, SOCK_STREAM, 0);
  if (fd < 0) {
    die("socket");
  }
  old = umask(0177);
  if (bind(fd, (struct sockaddr *)&sa, sizeof(sa)) != 0) {
    die("bind");
  }
  umask(old);
  if (listen(fd, 16) != 0) {
    die("listen");
  }
  return fd;
}

/* ---- the toy agent ---- */

struct key {
  struct buf blob;
  char *comment;
};

static struct key keys[MAX_KEYS];
static size_t nkeys;
static int locked;
static char lock_pw[256];

static void drop_all_keys(void) {
  size_t i;
  for (i = 0; i < nkeys; i++) {
    free(keys[i].blob.p);
    free(keys[i].comment);
  }
  nkeys = 0;
}

struct client {
  int fd;
  struct buf in;
  uid_t uid;
  unsigned pid;
};

static void reply(int fd, const struct buf *msg) {
  unsigned char hdr[4];
  size_t off = 0;
  ssize_t n;
  hdr[0] = (unsigned char)(msg->len >> 24);
  hdr[1] = (unsigned char)(msg->len >> 16);
  hdr[2] = (unsigned char)(msg->len >> 8);
  hdr[3] = (unsigned char)msg->len;
  if (write(fd, hdr, 4) != 4) {
    return;
  }
  while (off < msg->len) {
    n = write(fd, msg->p + off, msg->len - off);
    if (n <= 0) {
      return;
    }
    off += (size_t)n;
  }
}

static void reply_type(int fd, unsigned type) {
  struct buf m = {0, 0, 0};
  buf_u8(&m, type);
  reply(fd, &m);
  free(m.p);
}

static int find_key(const unsigned char *blob, size_t n) {
  size_t i;
  for (i = 0; i < nkeys; i++) {
    if (keys[i].blob.len == n && memcmp(keys[i].blob.p, blob, n) == 0) {
      return (int)i;
    }
  }
  return -1;
}

/* Returns 0 to keep the connection, -1 to close it. */
static int handle_message(struct client *c, const unsigned char *msg, size_t len) {
  struct cursor cur;
  unsigned type;
  struct buf out = {0, 0, 0};
  size_t i;

  cur.p = msg;
  cur.left = len;
  if (cur_u8(&cur, &type) != 0) {
    return -1;
  }
  if (got_keydrop) {
    drop_all_keys();
    got_keydrop = 0;
  }
  /* ssh-agent.c: while locked, list nothing, allow only unlock and extensions. */
  if (locked && type != AGENTC_UNLOCK) {
    if (type == AGENTC_REQUEST_IDENTITIES) {
      buf_u8(&out, AGENT_IDENTITIES_ANSWER);
      buf_u32(&out, 0);
      reply(c->fd, &out);
    } else {
      reply_type(c->fd, AGENT_FAILURE);
    }
    free(out.p);
    return 0;
  }
  switch (type) {
  case AGENTC_REQUEST_IDENTITIES:
    buf_u8(&out, AGENT_IDENTITIES_ANSWER);
    buf_u32(&out, (uint32_t)nkeys);
    for (i = 0; i < nkeys; i++) {
      buf_string(&out, keys[i].blob.p, keys[i].blob.len);
      buf_string(&out, keys[i].comment, strlen(keys[i].comment));
    }
    reply(c->fd, &out);
    break;
  case AGENTC_ADD_IDENTITY: {
    const unsigned char *kt, *kd, *cm;
    size_t ktn, kdn, cmn;
    struct buf blob = {0, 0, 0};
    int at;
    if (cur_string(&cur, &kt, &ktn) != 0 || cur_string(&cur, &kd, &kdn) != 0 ||
        cur_string(&cur, &cm, &cmn) != 0 || ktn != strlen(KEY_TYPE) || memcmp(kt, KEY_TYPE, ktn) != 0) {
      reply_type(c->fd, AGENT_FAILURE);
      break;
    }
    buf_string(&blob, kt, ktn);
    buf_string(&blob, kd, kdn);
    at = find_key(blob.p, blob.len);
    if (at < 0) {
      if (nkeys >= MAX_KEYS) {
        free(blob.p);
        reply_type(c->fd, AGENT_FAILURE);
        break;
      }
      at = (int)nkeys++;
    } else {
      free(keys[at].blob.p);
      free(keys[at].comment);
    }
    keys[at].blob = blob;
    keys[at].comment = malloc(cmn + 1);
    if (keys[at].comment == NULL) {
      die("malloc");
    }
    memcpy(keys[at].comment, cm, cmn);
    keys[at].comment[cmn] = '\0';
    reply_type(c->fd, AGENT_SUCCESS);
    break;
  }
  case AGENTC_REMOVE_IDENTITY: {
    const unsigned char *kb;
    size_t kbn;
    int at;
    if (cur_string(&cur, &kb, &kbn) != 0 || (at = find_key(kb, kbn)) < 0) {
      reply_type(c->fd, AGENT_FAILURE);
      break;
    }
    free(keys[at].blob.p);
    free(keys[at].comment);
    keys[at] = keys[nkeys - 1];
    nkeys--;
    reply_type(c->fd, AGENT_SUCCESS);
    break;
  }
  case AGENTC_REMOVE_ALL_IDENTITIES:
    drop_all_keys();
    reply_type(c->fd, AGENT_SUCCESS);
    break;
  case AGENTC_LOCK:
  case AGENTC_UNLOCK: {
    const unsigned char *pw;
    size_t pwn;
    int ok = 0;
    if (cur_string(&cur, &pw, &pwn) != 0) {
      return -1;
    }
    if (pwn == 0 || pwn >= sizeof(lock_pw)) {
      /* ssh-agent.c: an empty passphrase is refused. */
    } else if (type == AGENTC_LOCK && !locked) {
      memcpy(lock_pw, pw, pwn);
      lock_pw[pwn] = '\0';
      locked = 1;
      ok = 1;
    } else if (type == AGENTC_UNLOCK && locked && strlen(lock_pw) == pwn && memcmp(lock_pw, pw, pwn) == 0) {
      locked = 0;
      memset(lock_pw, 0, sizeof(lock_pw));
      ok = 1;
    }
    reply_type(c->fd, ok ? AGENT_SUCCESS : AGENT_FAILURE);
    break;
  }
  case AGENTC_EXTENSION: {
    const unsigned char *name;
    size_t namen;
    if (cur_string(&cur, &name, &namen) != 0) {
      reply_type(c->fd, AGENT_FAILURE);
    } else if (namen == 5 && memcmp(name, "query", 5) == 0) {
      buf_u8(&out, AGENT_EXTENSION_RESPONSE);
      buf_string(&out, "query", 5);
      buf_string(&out, EXT_PEER, strlen(EXT_PEER));
      reply(c->fd, &out);
    } else if (namen == strlen(EXT_PEER) && memcmp(name, EXT_PEER, namen) == 0) {
      buf_u8(&out, AGENT_EXTENSION_RESPONSE);
      buf_string(&out, name, namen);
      buf_u32(&out, (uint32_t)c->uid);
      buf_u32(&out, (uint32_t)c->pid);
      reply(c->fd, &out);
    } else {
      /* RFC 9987 section 5.8: an unsupported extension gets a plain failure. */
      reply_type(c->fd, AGENT_FAILURE);
    }
    break;
  }
  default:
    reply_type(c->fd, AGENT_FAILURE);
    break;
  }
  free(out.p);
  return 0;
}

/* Parse as many complete messages as the buffer holds. Returns -1 to close the connection. */
static int drain(struct client *c) {
  for (;;) {
    uint32_t len;
    if (c->in.len < 4) {
      return 0;
    }
    len = ((uint32_t)c->in.p[0] << 24) | ((uint32_t)c->in.p[1] << 16) | ((uint32_t)c->in.p[2] << 8) | c->in.p[3];
    if (len > MAX_MSG) { /* ssh-agent.c: msg_len > AGENT_MAX_LEN closes the socket */
      return -1;
    }
    if (c->in.len < (size_t)len + 4) {
      return 0;
    }
    if (handle_message(c, c->in.p + 4, len) != 0) {
      return -1;
    }
    memmove(c->in.p, c->in.p + 4 + len, c->in.len - 4 - len);
    c->in.len -= 4 + len;
  }
}

static void quote_env(const char *s, char *out, size_t outn) {
  /* Leave a plain path bare, as ssh-agent does; single-quote anything else. */
  const char *p;
  size_t n = 0;
  int plain = 1;
  for (p = s; *p != '\0'; p++) {
    if (!((*p >= 'a' && *p <= 'z') || (*p >= 'A' && *p <= 'Z') || (*p >= '0' && *p <= '9') ||
          strchr("_./-:+@%=,", *p) != NULL)) {
      plain = 0;
    }
  }
  if (plain) {
    snprintf(out, outn, "%s", s);
    return;
  }
  out[n++] = '\'';
  for (p = s; *p != '\0' && n + 5 < outn; p++) {
    if (*p == '\'') {
      memcpy(out + n, "'\\''", 4);
      n += 4;
    } else {
      out[n++] = *p;
    }
  }
  out[n++] = '\'';
  out[n] = '\0';
}

static void write_pidfile(const char *path, long pid) {
  FILE *f;
  if (path == NULL) {
    return;
  }
  f = fopen(path, "w");
  if (f == NULL) {
    die("pidfile");
  }
  fprintf(f, "%ld\n", pid);
  if (fclose(f) != 0) {
    die("pidfile close");
  }
}

static void install_handlers(void) {
  struct sigaction sa;
  memset(&sa, 0, sizeof(sa));
  sigemptyset(&sa.sa_mask);
  sa.sa_handler = on_term;
  sigaction(SIGTERM, &sa, NULL);
  sigaction(SIGINT, &sa, NULL);
  sigaction(SIGHUP, &sa, NULL);
  sigaction(SIGALRM, &sa, NULL);
  sa.sa_handler = on_keydrop;
  sigaction(SIGUSR1, &sa, NULL);
  sa.sa_handler = SIG_IGN;
  sigaction(SIGPIPE, &sa, NULL);
}

/* Fork; the parent returns the child's pid (and prints nothing), the child returns 0 detached. */
static long detach_child(int keep) {
  pid_t pid = fork();
  int fd;
  if (pid < 0) {
    die("fork");
  }
  if (pid > 0) {
    return (long)pid;
  }
  if (setsid() < 0) {
    die("setsid");
  }
  fd = open("/dev/null", O_RDWR);
  if (fd >= 0) {
    if (dup2(fd, 0) < 0 || dup2(fd, 1) < 0 || dup2(fd, 2) < 0) {
      _exit(2);
    }
    if (fd > 2) {
      close(fd);
    }
  }
  /* Close every inherited descriptor but the listener, so a test harness holding a pipe open does not wait for us. */
  for (fd = 3; fd < 256; fd++) {
    if (fd != keep) {
      close(fd);
    }
  }
  return 0;
}

static int run_agent(int argc, char **argv) {
  const char *sock_path = NULL, *pidfile = NULL;
  int csh = 0, secs = 120, i, lfd;
  long child;
  struct client clients[MAX_CLIENTS];
  char quoted[4096];

  for (i = 0; i < argc; i++) {
    if (strcmp(argv[i], "-s") == 0) {
      csh = 0;
    } else if (strcmp(argv[i], "-c") == 0) {
      csh = 1;
    } else if (strcmp(argv[i], "-t") == 0 && i + 1 < argc) {
      secs = atoi(argv[++i]);
    } else if (strcmp(argv[i], "-p") == 0 && i + 1 < argc) {
      pidfile = argv[++i];
    } else if (strcmp(argv[i], "-a") == 0 && i + 1 < argc) {
      sock_path = argv[++i];
    } else {
      fprintf(stderr, "usage: agentlab agent [-s|-c] [-t SECS] [-p PIDFILE] -a SOCKET\n");
      return 2;
    }
  }
  if (sock_path == NULL) {
    fprintf(stderr, "agentlab: -a SOCKET is required\n");
    return 2;
  }
  install_handlers();
  lfd = listen_on(sock_path);
  child = detach_child(lfd);
  if (child != 0) {
    close(lfd);
    write_pidfile(pidfile, child);
    quote_env(sock_path, quoted, sizeof(quoted));
    if (csh) {
      printf("setenv SSH_AUTH_SOCK %s;\n", quoted);
      printf("setenv SSH_AGENT_PID %ld;\n", child);
    } else {
      printf("SSH_AUTH_SOCK=%s; export SSH_AUTH_SOCK;\n", quoted);
      printf("SSH_AGENT_PID=%ld; export SSH_AGENT_PID;\n", child);
    }
    printf("echo Agent pid %ld;\n", child);
    return 0;
  }
  /* child: the agent proper */
  alarm((unsigned)secs);
  memset(clients, 0, sizeof(clients));
  for (i = 0; i < MAX_CLIENTS; i++) {
    clients[i].fd = -1;
  }
  while (!got_term) {
    struct pollfd pfd[MAX_CLIENTS + 1];
    int map[MAX_CLIENTS + 1];
    int n = 0, r;
    pfd[n].fd = lfd;
    pfd[n].events = POLLIN;
    map[n++] = -1;
    for (i = 0; i < MAX_CLIENTS; i++) {
      if (clients[i].fd >= 0) {
        pfd[n].fd = clients[i].fd;
        pfd[n].events = POLLIN;
        map[n++] = i;
      }
    }
    r = poll(pfd, (nfds_t)n, 100);
    if (r < 0) {
      continue;
    }
    for (i = 0; i < n && !got_term; i++) {
      if (!(pfd[i].revents & (POLLIN | POLLHUP | POLLERR))) {
        continue;
      }
      if (map[i] < 0) {
        int fd = accept(lfd, NULL, NULL);
        uid_t uid;
        unsigned pid;
        int slot = -1, j;
        if (fd < 0) {
          continue;
        }
        peer_cred(fd, &uid, &pid);
        /* ssh-agent.c handle_socket_read: only root and the agent's own uid may connect. */
        if ((uid != 0 && uid != getuid()) || uid == (uid_t)-1) {
          close(fd);
          continue;
        }
        for (j = 0; j < MAX_CLIENTS; j++) {
          if (clients[j].fd < 0) {
            slot = j;
            break;
          }
        }
        if (slot < 0) {
          close(fd);
          continue;
        }
        clients[slot].fd = fd;
        clients[slot].uid = uid;
        clients[slot].pid = pid;
        clients[slot].in.len = 0;
      } else {
        struct client *c = &clients[map[i]];
        unsigned char tmp[4096];
        ssize_t got = read(c->fd, tmp, sizeof(tmp));
        if (got <= 0) {
          close(c->fd);
          c->fd = -1;
          continue;
        }
        buf_put(&c->in, tmp, (size_t)got);
        if (drain(c) != 0) {
          close(c->fd);
          c->fd = -1;
        }
      }
    }
  }
  unlink(sock_path);
  return 0;
}

/* ---- the relay: what ssh + sshd do for a forwarded agent, minus the encryption ---- */

struct pair {
  int a; /* accepted from the listener */
  int b; /* connected to the target */
};

static void pump(int from, int to, int *pfrom, int *pto) {
  unsigned char tmp[4096];
  ssize_t got = read(from, tmp, sizeof(tmp));
  size_t off = 0;
  if (got <= 0) {
    close(*pfrom);
    close(*pto);
    *pfrom = *pto = -1;
    return;
  }
  while (off < (size_t)got) {
    ssize_t w = write(to, tmp + off, (size_t)got - off);
    if (w <= 0) {
      close(*pfrom);
      close(*pto);
      *pfrom = *pto = -1;
      return;
    }
    off += (size_t)w;
  }
}

static int run_relay(int argc, char **argv) {
  const char *pidfile = NULL, *listen_path = NULL, *target = NULL;
  int secs = 120, i, lfd;
  long child;
  struct pair pairs[MAX_CLIENTS];

  for (i = 0; i < argc; i++) {
    if (strcmp(argv[i], "-t") == 0 && i + 1 < argc) {
      secs = atoi(argv[++i]);
    } else if (strcmp(argv[i], "-p") == 0 && i + 1 < argc) {
      pidfile = argv[++i];
    } else if (listen_path == NULL) {
      listen_path = argv[i];
    } else if (target == NULL) {
      target = argv[i];
    } else {
      listen_path = NULL;
      break;
    }
  }
  if (listen_path == NULL || target == NULL) {
    fprintf(stderr, "usage: agentlab relay [-t SECS] [-p PIDFILE] LISTEN_SOCKET TARGET_SOCKET\n");
    return 2;
  }
  install_handlers();
  lfd = listen_on(listen_path);
  child = detach_child(lfd);
  if (child != 0) {
    close(lfd);
    write_pidfile(pidfile, child);
    return 0;
  }
  alarm((unsigned)secs);
  for (i = 0; i < MAX_CLIENTS; i++) {
    pairs[i].a = pairs[i].b = -1;
  }
  while (!got_term) {
    struct pollfd pfd[2 * MAX_CLIENTS + 1];
    int n = 0;
    pfd[n].fd = lfd;
    pfd[n++].events = POLLIN;
    for (i = 0; i < MAX_CLIENTS; i++) {
      if (pairs[i].a >= 0) {
        pfd[n].fd = pairs[i].a;
        pfd[n++].events = POLLIN;
        pfd[n].fd = pairs[i].b;
        pfd[n++].events = POLLIN;
      }
    }
    if (poll(pfd, (nfds_t)n, 100) < 0) {
      continue;
    }
    if (pfd[0].revents & POLLIN) {
      int fd = accept(lfd, NULL, NULL);
      if (fd >= 0) {
        int slot = -1, j;
        struct sockaddr_un sa;
        for (j = 0; j < MAX_CLIENTS; j++) {
          if (pairs[j].a < 0) {
            slot = j;
            break;
          }
        }
        if (slot >= 0 && unix_addr(&sa, target) == 0) {
          int up = socket(AF_UNIX, SOCK_STREAM, 0);
          if (up >= 0 && connect(up, (struct sockaddr *)&sa, sizeof(sa)) == 0) {
            pairs[slot].a = fd;
            pairs[slot].b = up;
            fd = -1;
          } else if (up >= 0) {
            close(up);
          }
        }
        if (fd >= 0) {
          close(fd);
        }
      }
    }
    for (i = 0; i < MAX_CLIENTS; i++) {
      int j;
      if (pairs[i].a < 0) {
        continue;
      }
      for (j = 1; j < n; j++) {
        if (pfd[j].fd == pairs[i].a && (pfd[j].revents & (POLLIN | POLLHUP))) {
          pump(pairs[i].a, pairs[i].b, &pairs[i].a, &pairs[i].b);
          break;
        }
        if (pfd[j].fd == pairs[i].b && (pfd[j].revents & (POLLIN | POLLHUP))) {
          pump(pairs[i].b, pairs[i].a, &pairs[i].b, &pairs[i].a);
          break;
        }
      }
    }
  }
  unlink(listen_path);
  return 0;
}

/* ---- the client ---- */

static int read_full(int fd, unsigned char *p, size_t n, int timeout_ms) {
  size_t off = 0;
  while (off < n) {
    struct pollfd pf;
    ssize_t got;
    pf.fd = fd;
    pf.events = POLLIN;
    if (poll(&pf, 1, timeout_ms) <= 0) {
      return -2; /* timeout */
    }
    got = read(fd, p + off, n - off);
    if (got == 0) {
      return -1; /* closed */
    }
    if (got < 0) {
      return -2;
    }
    off += (size_t)got;
  }
  return 0;
}

/* Send one message; return the reply (type byte first) in *out, or -1 closed, -2 timeout. */
static int roundtrip(int fd, const struct buf *msg, struct buf *out) {
  unsigned char hdr[4];
  size_t len, off = 0;
  int r;
  hdr[0] = (unsigned char)(msg->len >> 24);
  hdr[1] = (unsigned char)(msg->len >> 16);
  hdr[2] = (unsigned char)(msg->len >> 8);
  hdr[3] = (unsigned char)msg->len;
  if (write(fd, hdr, 4) != 4) {
    return -1;
  }
  while (off < msg->len) {
    ssize_t w = write(fd, msg->p + off, msg->len - off);
    if (w <= 0) {
      return -1;
    }
    off += (size_t)w;
  }
  r = read_full(fd, hdr, 4, 3000);
  if (r != 0) {
    return r;
  }
  len = ((size_t)hdr[0] << 24) | ((size_t)hdr[1] << 16) | ((size_t)hdr[2] << 8) | hdr[3];
  if (len == 0 || len > MAX_MSG) {
    return -1;
  }
  out->p = malloc(len);
  if (out->p == NULL) {
    die("malloc");
  }
  out->len = len;
  out->cap = len;
  return read_full(fd, out->p, len, 3000);
}

static int connect_agent(const char *path) {
  struct sockaddr_un sa;
  size_t n;
  int fd;
  if (path == NULL || *path == '\0') {
    fprintf(stderr, "Could not open a connection to your authentication agent.\n");
    return -1;
  }
  /* authfd.c: strlcpy(sunaddr.sun_path, authsocket, sizeof(sunaddr.sun_path)) truncates silently. */
  memset(&sa, 0, sizeof(sa));
  sa.sun_family = AF_UNIX;
  n = strlen(path);
  if (n > sizeof(sa.sun_path) - 1) {
    n = sizeof(sa.sun_path) - 1;
  }
  memcpy(sa.sun_path, path, n);
  fd = socket(AF_UNIX, SOCK_STREAM, 0);
  if (fd < 0) {
    die("socket");
  }
  if (connect(fd, (struct sockaddr *)&sa, sizeof(sa)) != 0) {
    fprintf(stderr, "Error connecting to agent: %s\n", strerror(errno));
    close(fd);
    return -1;
  }
  return fd;
}

static int hexval(int c) {
  if (c >= '0' && c <= '9') {
    return c - '0';
  }
  if (c >= 'a' && c <= 'f') {
    return c - 'a' + 10;
  }
  return -1;
}

static int status_reply(int fd, struct buf *msg) {
  struct buf out = {0, 0, 0};
  int r = roundtrip(fd, msg, &out);
  if (r != 0) {
    printf(r == -1 ? "closed\n" : "timeout\n");
    free(out.p);
    return 3;
  }
  if (out.p[0] == AGENT_SUCCESS) {
    printf("success\n");
    free(out.p);
    return 0;
  }
  printf("failure type=%u\n", out.p[0]);
  free(out.p);
  return 1;
}

static int run_client(int argc, char **argv) {
  signal(SIGPIPE, SIG_IGN);
  const char *path, *cmd;
  struct buf msg = {0, 0, 0};
  struct buf out = {0, 0, 0};
  int fd, r;

  if (argc < 2) {
    fprintf(stderr, "usage: agentlab client SOCKET COMMAND [ARG...]\n");
    return 3;
  }
  path = argv[0];
  cmd = argv[1];
  argc -= 2;
  argv += 2;
  if (strcmp(cmd, "pid") == 0) {
    printf("%ld\n", (long)getpid());
    return 0;
  }
  fd = connect_agent(path);
  if (fd < 0) {
    return 2;
  }
  if (strcmp(cmd, "list") == 0) {
    struct cursor cur;
    uint32_t n, i;
    buf_u8(&msg, AGENTC_REQUEST_IDENTITIES);
    r = roundtrip(fd, &msg, &out);
    if (r != 0 || out.p[0] != AGENT_IDENTITIES_ANSWER) {
      fprintf(stderr, "agentlab: bad reply\n");
      return 3;
    }
    cur.p = out.p + 1;
    cur.left = out.len - 1;
    if (cur.left < 4) {
      return 3;
    }
    n = ((uint32_t)cur.p[0] << 24) | ((uint32_t)cur.p[1] << 16) | ((uint32_t)cur.p[2] << 8) | cur.p[3];
    cur.p += 4;
    cur.left -= 4;
    if (n == 0) {
      printf("The agent has no identities.\n");
      return 1;
    }
    for (i = 0; i < n; i++) {
      const unsigned char *blob, *comment;
      size_t bn, cn;
      if (cur_string(&cur, &blob, &bn) != 0 || cur_string(&cur, &comment, &cn) != 0) {
        return 3;
      }
      printf("%.*s\n", (int)cn, (const char *)comment);
    }
    return 0;
  }
  if (strcmp(cmd, "add") == 0 && argc == 1) {
    char data[512];
    snprintf(data, sizeof(data), "secret-of-%s", argv[0]);
    buf_u8(&msg, AGENTC_ADD_IDENTITY);
    buf_string(&msg, KEY_TYPE, strlen(KEY_TYPE));
    buf_string(&msg, data, strlen(data));
    buf_string(&msg, argv[0], strlen(argv[0]));
    return status_reply(fd, &msg);
  }
  if (strcmp(cmd, "clear") == 0) {
    buf_u8(&msg, AGENTC_REMOVE_ALL_IDENTITIES);
    return status_reply(fd, &msg);
  }
  if ((strcmp(cmd, "lock") == 0 || strcmp(cmd, "unlock") == 0) && argc == 1) {
    buf_u8(&msg, cmd[0] == 'l' ? AGENTC_LOCK : AGENTC_UNLOCK);
    buf_string(&msg, argv[0], strlen(argv[0]));
    return status_reply(fd, &msg);
  }
  if (strcmp(cmd, "ext") == 0 && argc == 1) {
    buf_u8(&msg, AGENTC_EXTENSION);
    buf_string(&msg, argv[0], strlen(argv[0]));
    r = roundtrip(fd, &msg, &out);
    if (r != 0) {
      printf(r == -1 ? "closed\n" : "timeout\n");
      return 3;
    }
    if (out.p[0] != AGENT_EXTENSION_RESPONSE) {
      printf("failure type=%u\n", out.p[0]);
      return 1;
    }
    printf("extension-response\n");
    return 0;
  }
  if (strcmp(cmd, "peer") == 0) {
    struct cursor cur;
    const unsigned char *name;
    size_t nn;
    uint32_t uid, pid;
    buf_u8(&msg, AGENTC_EXTENSION);
    buf_string(&msg, EXT_PEER, strlen(EXT_PEER));
    r = roundtrip(fd, &msg, &out);
    if (r != 0 || out.p[0] != AGENT_EXTENSION_RESPONSE) {
      return 3;
    }
    cur.p = out.p + 1;
    cur.left = out.len - 1;
    if (cur_string(&cur, &name, &nn) != 0 || cur.left != 8) {
      return 3;
    }
    uid = ((uint32_t)cur.p[0] << 24) | ((uint32_t)cur.p[1] << 16) | ((uint32_t)cur.p[2] << 8) | cur.p[3];
    pid = ((uint32_t)cur.p[4] << 24) | ((uint32_t)cur.p[5] << 16) | ((uint32_t)cur.p[6] << 8) | cur.p[7];
    printf("uid=%u pid=%u self=%ld\n", uid, pid, (long)getpid());
    return 0;
  }
  if (strcmp(cmd, "raw") == 0 && argc == 1) {
    /* Send the hex bytes verbatim (header included) and report what comes back. */
    const char *h = argv[0];
    unsigned char hdr[4];
    size_t k = 0;
    while (h[0] != '\0' && h[1] != '\0') {
      int hi = hexval(h[0]), lo = hexval(h[1]);
      unsigned char c;
      if (hi < 0 || lo < 0) {
        return 3;
      }
      c = (unsigned char)(hi * 16 + lo);
      buf_put(&msg, &c, 1);
      h += 2;
    }
    if (write(fd, msg.p, msg.len) != (ssize_t)msg.len) {
      printf("closed\n");
      return 3;
    }
    /* Print one line per reply: the first may take 3 s, later ones 0.5 s of idle end the list. */
    for (;;) {
      uint32_t rl;
      r = read_full(fd, hdr, 4, k == 0 ? 3000 : 500);
      if (r == -2 && k > 0) {
        return 0;
      }
      if (r != 0) {
        printf(r == -1 ? "closed\n" : "timeout\n");
        return 3;
      }
      rl = ((uint32_t)hdr[0] << 24) | ((uint32_t)hdr[1] << 16) | ((uint32_t)hdr[2] << 8) | hdr[3];
      if (rl == 0 || rl > MAX_MSG) {
        return 3;
      }
      {
        unsigned char *body = malloc(rl);
        if (body == NULL) {
          die("malloc");
        }
        r = read_full(fd, body, rl, 3000);
        if (r != 0) {
          free(body);
          return 3;
        }
        printf("reply type=%u\n", body[0]);
        free(body);
      }
      k++;
    }
  }
  if (strcmp(cmd, "big") == 0 && argc == 1) {
    /* A well-formed message of exactly N bytes (type 254, then N-1 zero bytes). */
    long n = atol(argv[0]);
    long i;
    buf_u8(&msg, 254);
    for (i = 1; i < n; i++) {
      buf_u8(&msg, 0);
    }
    r = roundtrip(fd, &msg, &out);
    if (r != 0) {
      printf(r == -1 ? "closed\n" : "timeout\n");
      return 3;
    }
    printf("reply type=%u\n", out.p[0]);
    return 0;
  }
  fprintf(stderr, "agentlab: unknown client command %s\n", cmd);
  return 3;
}

int main(int argc, char **argv) {
  struct stat st;
  if (argc >= 2 && strcmp(argv[1], "agent") == 0) {
    return run_agent(argc - 2, argv + 2);
  }
  if (argc >= 2 && strcmp(argv[1], "relay") == 0) {
    return run_relay(argc - 2, argv + 2);
  }
  if (argc >= 2 && strcmp(argv[1], "client") == 0) {
    return run_client(argc - 2, argv + 2);
  }
  if (argc == 2 && strcmp(argv[1], "sunpath") == 0) {
    struct sockaddr_un sa;
    printf("%zu\n", sizeof(sa.sun_path));
    return 0;
  }
  if (argc == 3 && strcmp(argv[1], "mode") == 0) {
    if (stat(argv[2], &st) != 0) {
      die("stat");
    }
    printf("%s %03o\n", S_ISSOCK(st.st_mode) ? "socket" : "other", (unsigned)(st.st_mode & 07777));
    return 0;
  }
  fprintf(stderr, "usage: agentlab agent|relay|client|sunpath|mode ...\n");
  return 2;
}
