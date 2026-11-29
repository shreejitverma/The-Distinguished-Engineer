/*
 * dnsd: a toy authoritative DNS server for the dig and getent lab.
 *
 * Usage: dnsd DIR LIFETIME_SECONDS
 *
 * Binds UDP and TCP on 127.0.0.1 with one kernel-chosen port, writes DIR/port and DIR/pid,
 * detaches, and exits by itself after LIFETIME_SECONDS (SIGALRM), so it cannot be orphaned.
 * Every query is appended to DIR/queries.log as one line of key=value pairs.
 *
 * Zone: lab.test. (RFC 6761 reserves .test) plus two reverse names. Names outside it get REFUSED.
 * Policy knobs a lab can trigger by query name:
 *   drop.lab.test.      never answered (UDP: silence; TCP: connection closed)
 *   servfail.lab.test.  SERVFAIL
 *   big.lab.test. TXT   1206 bytes of rdata: truncated over UDP unless the client's EDNS size fits
 *   ANY queries         answered with one synthesized HINFO (RFC 8482)
 *   multi.lab.test. A   three records, rotated by one position per query
 */
#include <arpa/inet.h>
#include <ctype.h>
#include <errno.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <poll.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/types.h>
#include <unistd.h>

enum { T_A = 1, T_NS = 2, T_CNAME = 5, T_SOA = 6, T_PTR = 12, T_HINFO = 13, T_MX = 15, T_TXT = 16, T_AAAA = 28, T_OPT = 41, T_ANY = 255 };
enum { MAXMSG = 4608, SERVER_UDP_SIZE = 4096 };

struct rr {
  const char *owner;
  int type;
  unsigned ttl;
  const char *data;
};

static const struct rr zone[] = {
  {"lab.test.", T_SOA, 300, "ns1.lab.test. hostmaster.lab.test. 2026112801 3600 600 86400 60"},
  {"lab.test.", T_NS, 300, "ns1.lab.test."},
  {"ns1.lab.test.", T_A, 300, "192.0.2.53"},
  {"www.lab.test.", T_A, 300, "192.0.2.10"},
  {"www.lab.test.", T_AAAA, 300, "2001:db8::10"},
  {"alias.lab.test.", T_CNAME, 120, "www.lab.test."},
  {"multi.lab.test.", T_A, 30, "192.0.2.1"},
  {"multi.lab.test.", T_A, 30, "192.0.2.2"},
  {"multi.lab.test.", T_A, 30, "192.0.2.3"},
  {"v4only.lab.test.", T_A, 300, "192.0.2.20"},
  {"mail.lab.test.", T_MX, 300, "10 mx1.lab.test."},
  {"mx1.lab.test.", T_A, 300, "192.0.2.25"},
  {"txt.lab.test.", T_TXT, 60, "v=lab1 hello"},
  {"big.lab.test.", T_TXT, 60, "@big"},
  {"10.2.0.192.in-addr.arpa.", T_PTR, 300, "www.lab.test."},
  {"0.1.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.8.b.d.0.1.0.0.2.ip6.arpa.", T_PTR, 300, "www.lab.test."},
};
#define NZONE ((int)(sizeof zone / sizeof zone[0]))

static const char *logdir;
static unsigned rotation;

static void logline(const char *line) {
  char path[512];
  int fd;
  ssize_t n;
  if (snprintf(path, sizeof path, "%s/queries.log", logdir) >= (int)sizeof path) return;
  fd = open(path, O_WRONLY | O_CREAT | O_APPEND, 0644);
  if (fd < 0) return;
  n = write(fd, line, strlen(line));
  if (n < 0) { /* the log is best effort: tests will fail on a missing line */ }
  if (close(fd) < 0) { /* nothing to do */ }
}

static int put_name(uint8_t *buf, int off, const char *name) {
  const char *p = name;
  if (strcmp(name, ".") == 0) { buf[off++] = 0; return off; }
  while (*p) {
    const char *dot = strchr(p, '.');
    size_t len = dot ? (size_t)(dot - p) : strlen(p);
    if (len == 0 || len > 63) return -1;
    buf[off++] = (uint8_t)len;
    memcpy(buf + off, p, len);
    off += (int)len;
    if (!dot) break;
    p = dot + 1;
  }
  buf[off++] = 0;
  return off;
}

static int put16(uint8_t *b, int off, unsigned v) { b[off] = (uint8_t)(v >> 8); b[off + 1] = (uint8_t)v; return off + 2; }
static int put32(uint8_t *b, int off, unsigned v) { off = put16(b, off, v >> 16); return put16(b, off, v & 0xffff); }

/* Encode the rdata of one record into out; returns its length or -1. */
static int encode_rdata(int type, const char *data, uint8_t *out) {
  int off = 0;
  char tmp[512];
  switch (type) {
  case T_A:
    return inet_pton(AF_INET, data, out) == 1 ? 4 : -1;
  case T_AAAA:
    return inet_pton(AF_INET6, data, out) == 1 ? 16 : -1;
  case T_CNAME:
  case T_NS:
  case T_PTR:
    return put_name(out, 0, data);
  case T_MX: {
    unsigned pref;
    char host[256];
    if (sscanf(data, "%u %255s", &pref, host) != 2) return -1;
    off = put16(out, 0, pref);
    return put_name(out, off, host);
  }
  case T_SOA: {
    char mname[256], rname[256];
    unsigned serial, refresh, retry, expire, minimum;
    if (sscanf(data, "%255s %255s %u %u %u %u %u", mname, rname, &serial, &refresh, &retry, &expire, &minimum) != 7) return -1;
    off = put_name(out, 0, mname);
    off = put_name(out, off, rname);
    off = put32(out, off, serial);
    off = put32(out, off, refresh);
    off = put32(out, off, retry);
    off = put32(out, off, expire);
    return put32(out, off, minimum);
  }
  case T_TXT:
    if (strcmp(data, "@big") == 0) {
      int i;
      for (i = 0; i < 6; i++) {
        out[off++] = 200;
        memset(out + off, 'a' + i, 200);
        off += 200;
      }
      return off;
    }
    if (snprintf(tmp, sizeof tmp, "%s", data) >= (int)sizeof tmp) return -1;
    out[off++] = (uint8_t)strlen(tmp);
    memcpy(out + off, tmp, strlen(tmp));
    return off + (int)strlen(tmp);
  case T_HINFO:
    out[0] = 7; memcpy(out + 1, "RFC8482", 7); out[8] = 0;
    return 9;
  default:
    return -1;
  }
}

/* Append one record to msg; the owner is encoded in full (no compression). */
static int put_rr(uint8_t *msg, int off, const char *owner, int type, unsigned ttl, const char *data) {
  uint8_t rd[1300];
  int rdlen = encode_rdata(type, data, rd);
  if (rdlen < 0) return -1;
  off = put_name(msg, off, owner);
  if (off < 0) return -1;
  off = put16(msg, off, (unsigned)type);
  off = put16(msg, off, 1);
  off = put32(msg, off, ttl);
  off = put16(msg, off, (unsigned)rdlen);
  memcpy(msg + off, rd, (size_t)rdlen);
  return off + rdlen;
}

struct query {
  uint8_t id[2];
  unsigned flags;
  char qname[256];
  int qtype, qclass;
  int qend; /* offset just past the question */
  int has_opt, bufsize, do_bit, want_nsid, want_cookie;
};

static int parse_query(const uint8_t *m, int len, struct query *q) {
  int off = 12, n = 0;
  memset(q, 0, sizeof *q);
  if (len < 12) return -1;
  q->id[0] = m[0]; q->id[1] = m[1];
  q->flags = (unsigned)(m[2] << 8 | m[3]);
  if ((m[4] << 8 | m[5]) != 1) return -1;
  for (;;) {
    int l;
    if (off >= len) return -1;
    l = m[off++];
    if (l == 0) break;
    if (l > 63 || off + l > len || n + l + 2 > (int)sizeof q->qname) return -1;
    for (int i = 0; i < l; i++) q->qname[n++] = (char)tolower(m[off + i]);
    q->qname[n++] = '.';
    off += l;
  }
  if (n == 0) { q->qname[0] = '.'; q->qname[1] = 0; } else q->qname[n] = 0;
  if (off + 4 > len) return -1;
  q->qtype = m[off] << 8 | m[off + 1];
  q->qclass = m[off + 2] << 8 | m[off + 3];
  off += 4;
  q->qend = off;
  /* Additional section: look for one OPT record (RFC 6891). */
  for (int k = 0, ar = m[10] << 8 | m[11]; k < ar && off < len; k++) {
    int type, rdlen, end;
    if (m[off] != 0) break; /* only a root-owned OPT is of interest */
    off++;
    if (off + 10 > len) break;
    type = m[off] << 8 | m[off + 1];
    if (type == T_OPT) {
      q->has_opt = 1;
      q->bufsize = m[off + 2] << 8 | m[off + 3];
      q->do_bit = (m[off + 6] & 0x80) != 0;
    }
    rdlen = m[off + 8] << 8 | m[off + 9];
    off += 10;
    end = off + rdlen;
    if (type == T_OPT) {
      while (off + 4 <= end && end <= len) {
        int code = m[off] << 8 | m[off + 1], olen = m[off + 2] << 8 | m[off + 3];
        if (code == 3) q->want_nsid = 1;
        if (code == 10) q->want_cookie = 1;
        off += 4 + olen;
      }
    }
    off = end;
  }
  return 0;
}

static int in_zone(const char *name) {
  size_t l = strlen(name), z = strlen("lab.test.");
  if (l >= z && strcmp(name + l - z, "lab.test.") == 0) return 1;
  for (int i = 0; i < NZONE; i++)
    if (strcmp(zone[i].owner, name) == 0) return 1;
  return 0;
}

static int name_exists(const char *name) {
  for (int i = 0; i < NZONE; i++)
    if (strcmp(zone[i].owner, name) == 0) return 1;
  return 0;
}

static const char *rcode_name(int rc) {
  switch (rc) {
  case 0: return "NOERROR";
  case 2: return "SERVFAIL";
  case 3: return "NXDOMAIN";
  case 5: return "REFUSED";
  default: return "OTHER";
  }
}

/* Build the full response into out; sets *rcode and *ancount; returns length or -1. */
static int build_response(const uint8_t *qmsg, const struct query *q, uint8_t *out, int *rcode, int *ancount_out) {
  int off, an = 0, ns = 0, rc = 0;
  const char *name = q->qname;
  const struct rr *soa = &zone[0];
  memset(out, 0, 12);
  out[0] = q->id[0]; out[1] = q->id[1];
  memcpy(out + 12, qmsg + 12, (size_t)(q->qend - 12)); /* echo the question byte for byte */
  off = q->qend;

  if (!in_zone(name)) rc = 5;
  else if (strcmp(name, "servfail.lab.test.") == 0) rc = 2;
  else if (q->qtype == T_ANY) {
    off = put_rr(out, off, name, T_HINFO, 3600, "");
    an = 1;
  } else {
    char cur[256];
    int hops;
    int found_name = 0;
    snprintf(cur, sizeof cur, "%s", name);
    for (hops = 0; hops < 4; hops++) {
      int matched = 0, cname = -1, count = 0, idx[8];
      for (int i = 0; i < NZONE; i++) {
        if (strcmp(zone[i].owner, cur) != 0) continue;
        found_name = 1;
        if (zone[i].type == q->qtype && count < 8) idx[count++] = i;
        if (zone[i].type == T_CNAME) cname = i;
      }
      if (count > 0) {
        int start = strcmp(cur, "multi.lab.test.") == 0 ? (int)(rotation++ % 3) : 0;
        for (int k = 0; k < count; k++) {
          const struct rr *r = &zone[idx[(start + k) % count]];
          off = put_rr(out, off, r->owner, r->type, r->ttl, r->data);
          if (off < 0) return -1;
          an++;
        }
        matched = 1;
      } else if (cname >= 0 && q->qtype != T_CNAME) {
        off = put_rr(out, off, zone[cname].owner, T_CNAME, zone[cname].ttl, zone[cname].data);
        if (off < 0) return -1;
        an++;
        snprintf(cur, sizeof cur, "%s", zone[cname].data);
        continue;
      }
      (void)matched;
      break;
    }
    if (!found_name && !name_exists(name)) rc = 3;
    if (an == 0 || rc == 3) {
      /* NXDOMAIN or NODATA: the SOA goes in the authority section with the negative-cache TTL (RFC 2308 section 5) */
      unsigned minimum = 60, ttl = soa->ttl < minimum ? soa->ttl : minimum;
      off = put_rr(out, off, soa->owner, T_SOA, ttl, soa->data);
      if (off < 0) return -1;
      ns = 1;
    }
  }
  if (!name_exists(name) && in_zone(name) && rc == 0 && an == 0 && ns == 0) rc = 3;
  /* header */
  out[2] = (uint8_t)(0x80 | 0x04 | (qmsg[2] & 0x01)); /* QR, AA, copy RD */
  out[3] = (uint8_t)rc;
  put16(out, 4, 1);
  put16(out, 6, (unsigned)an);
  put16(out, 8, (unsigned)ns);
  put16(out, 10, 0);
  if (q->has_opt) {
    int optlen = q->want_nsid ? 4 + 8 : 0;
    out[off++] = 0;
    off = put16(out, off, T_OPT);
    off = put16(out, off, SERVER_UDP_SIZE);
    off = put32(out, off, q->do_bit ? 0x8000u : 0u);
    off = put16(out, off, (unsigned)optlen);
    if (q->want_nsid) {
      off = put16(out, off, 3);
      off = put16(out, off, 8);
      memcpy(out + off, "dnsd-lab", 8);
      off += 8;
    }
    put16(out, 10, 1);
  }
  *rcode = rc;
  *ancount_out = an;
  return off;
}

static int udp_limit(const struct query *q) {
  int lim = 512;
  if (q->has_opt) {
    lim = q->bufsize < 512 ? 512 : q->bufsize;
    if (lim > SERVER_UDP_SIZE) lim = SERVER_UDP_SIZE;
  }
  return lim;
}

/* Answer one message. Returns the response length, 0 for "send nothing", -1 on a malformed query. */
static int answer(const char *proto, const uint8_t *qmsg, int qlen, uint8_t *out) {
  struct query q;
  int rcode = 0, an = 0, len, tc = 0;
  char line[512];
  if (parse_query(qmsg, qlen, &q) < 0) return -1;
  if (strcmp(q.qname, "drop.lab.test.") == 0) {
    snprintf(line, sizeof line, "proto=%s qname=%s qtype=%d rd=%d edns=%d bufsize=%d do=%d nsid=%d cookie=%d resp=DROPPED tc=0 an=0 len=0\n",
             proto, q.qname, q.qtype, (q.flags >> 8) & 1, q.has_opt, q.bufsize, q.do_bit, q.want_nsid, q.want_cookie);
    logline(line);
    return 0;
  }
  len = build_response(qmsg, &q, out, &rcode, &an);
  if (len < 0) return -1;
  if (strcmp(proto, "udp") == 0 && len > udp_limit(&q)) {
    /* RFC 1035 section 4.2.1: too long for UDP, so truncate and set TC. We keep only the question. */
    int off = q.qend;
    out[2] |= 0x02;
    put16(out, 6, 0);
    put16(out, 8, 0);
    put16(out, 10, 0);
    if (q.has_opt) {
      out[off++] = 0;
      off = put16(out, off, T_OPT);
      off = put16(out, off, SERVER_UDP_SIZE);
      off = put32(out, off, 0);
      off = put16(out, off, 0);
      put16(out, 10, 1);
    }
    len = off;
    tc = 1;
    an = 0;
  }
  snprintf(line, sizeof line, "proto=%s qname=%s qtype=%d rd=%d edns=%d bufsize=%d do=%d nsid=%d cookie=%d resp=%s tc=%d an=%d len=%d\n",
           proto, q.qname, q.qtype, (q.flags >> 8) & 1, q.has_opt, q.bufsize, q.do_bit, q.want_nsid, q.want_cookie,
           rcode_name(rcode), tc, an, len);
  logline(line);
  return len;
}

static int read_full(int fd, uint8_t *buf, int n, int timeout_ms) {
  int got = 0;
  while (got < n) {
    struct pollfd p = {fd, POLLIN, 0};
    ssize_t r;
    if (poll(&p, 1, timeout_ms) <= 0) return -1;
    r = read(fd, buf + got, (size_t)(n - got));
    if (r <= 0) return -1;
    got += (int)r;
  }
  return got;
}

static void serve_tcp(int lfd) {
  uint8_t in[MAXMSG], out[MAXMSG + 2];
  int fd = accept(lfd, NULL, NULL);
  if (fd < 0) return;
  for (int served = 0; served < 8; served++) {
    uint8_t lenb[2];
    int qlen, rlen;
    ssize_t w;
    if (read_full(fd, lenb, 2, 2000) < 0) break;
    qlen = lenb[0] << 8 | lenb[1];
    if (qlen < 12 || qlen > MAXMSG || read_full(fd, in, qlen, 2000) < 0) break;
    rlen = answer("tcp", in, qlen, out + 2);
    if (rlen <= 0) break;
    out[0] = (uint8_t)(rlen >> 8);
    out[1] = (uint8_t)rlen;
    w = write(fd, out, (size_t)rlen + 2);
    if (w < 0) break;
  }
  if (close(fd) < 0) { /* nothing to do */ }
}

static void write_file(const char *dir, const char *name, long value) {
  char path[512];
  FILE *f;
  if (snprintf(path, sizeof path, "%s/%s", dir, name) >= (int)sizeof path) exit(2);
  f = fopen(path, "w");
  if (!f) { perror(path); exit(2); }
  fprintf(f, "%ld\n", value);
  if (fclose(f) != 0) { perror(path); exit(2); }
}

/* Bind UDP to a kernel-chosen port, then TCP to the same number; retry with a new port if TCP is taken. */
static int bind_pair(int *ufd, int *tfd) {
  for (int attempt = 0; attempt < 50; attempt++) {
    struct sockaddr_in sa;
    socklen_t sl = sizeof sa;
    int one = 1;
    memset(&sa, 0, sizeof sa);
    sa.sin_family = AF_INET;
    sa.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    *ufd = socket(AF_INET, SOCK_DGRAM, 0);
    *tfd = socket(AF_INET, SOCK_STREAM, 0);
    if (*ufd < 0 || *tfd < 0) return -1;
    if (setsockopt(*tfd, SOL_SOCKET, SO_REUSEADDR, &one, sizeof one) < 0) return -1;
    if (bind(*ufd, (struct sockaddr *)&sa, sizeof sa) < 0) return -1;
    if (getsockname(*ufd, (struct sockaddr *)&sa, &sl) < 0) return -1;
    if (bind(*tfd, (struct sockaddr *)&sa, sizeof sa) == 0 && listen(*tfd, 8) == 0) return ntohs(sa.sin_port);
    if (close(*ufd) < 0 || close(*tfd) < 0) return -1;
  }
  return -1;
}

int main(int argc, char **argv) {
  int ufd, tfd, port;
  pid_t pid;
  if (argc != 3) { fprintf(stderr, "usage: dnsd DIR LIFETIME_SECONDS\n"); return 2; }
  logdir = argv[1];
  port = bind_pair(&ufd, &tfd);
  if (port < 0) { fprintf(stderr, "dnsd: cannot bind a UDP and TCP pair on 127.0.0.1\n"); return 2; }
  pid = fork();
  if (pid < 0) { perror("fork"); return 2; }
  if (pid > 0) {
    write_file(argv[1], "pid", (long)pid);
    write_file(argv[1], "port", port);
    return 0;
  }
  if (setsid() < 0) _exit(2);
  {
    int dn = open("/dev/null", O_RDWR);
    if (dn < 0 || dup2(dn, 0) < 0 || dup2(dn, 1) < 0 || dup2(dn, 2) < 0) _exit(2);
  }
  /* close every inherited descriptor except the two sockets, so a test harness that waits for its pipes to close never waits for us */
  for (int fd = 3; fd < 256; fd++)
    if (fd != ufd && fd != tfd && close(fd) < 0) { /* not open: fine */ }
  alarm((unsigned)atoi(argv[2]));
  for (;;) {
    struct pollfd p[2] = {{ufd, POLLIN, 0}, {tfd, POLLIN, 0}};
    if (poll(p, 2, -1) < 0) { if (errno == EINTR) continue; _exit(2); }
    if (p[0].revents & POLLIN) {
      uint8_t in[MAXMSG], out[MAXMSG];
      struct sockaddr_in from;
      socklen_t fl = sizeof from;
      ssize_t n = recvfrom(ufd, in, sizeof in, 0, (struct sockaddr *)&from, &fl);
      if (n > 0) {
        int rl = answer("udp", in, (int)n, out);
        if (rl > 0 && sendto(ufd, out, (size_t)rl, 0, (struct sockaddr *)&from, fl) < 0) { /* client gone: ignore */ }
      }
    }
    if (p[1].revents & POLLIN) serve_tcp(tfd);
  }
}
