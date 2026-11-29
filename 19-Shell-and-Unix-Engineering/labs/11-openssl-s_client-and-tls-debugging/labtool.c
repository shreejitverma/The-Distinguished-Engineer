/*
 * labtool.c - two small helpers for the openssl s_client lab.
 *
 *   labtool bounded SECS CMD [ARG...]
 *       Arm SIGALRM for SECS seconds, then exec CMD.  A pending alarm survives execve(2)
 *       (POSIX.1-2024 exec: the new image inherits the time left to an alarm), so CMD dies with SIGALRM if it is still running after SECS.
 *       This bounds a command without relying on the timeout utility being installed.
 *
 *   labtool banner MODE PORTFILE LOGFILE
 *       Listen on 127.0.0.1 on an ephemeral port, write the port number and a newline to
 *       PORTFILE, accept one connection, append every byte received to LOGFILE, then exit.
 *       MODE smtp  : a plain-text SMTP server that offers STARTTLS and, after "220 Ready",
 *                    logs the next bytes the client sends (the TLS ClientHello) and closes.
 *       MODE plain : wait for the first bytes, answer with a plain-text HTTP 400, and close.
 *       Nothing here speaks TLS; the point is to see what s_client puts on the wire.
 */
#include <arpa/inet.h>
#include <errno.h>
#include <netinet/in.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

#define IDLE_MS 3000

static int write_all(int fd, const char *s)
{
  size_t n = strlen(s);
  while (n > 0) {
    ssize_t w = write(fd, s, n);
    if (w < 0) {
      if (errno == EINTR) {
        continue;
      }
      return -1;
    }
    s += w;
    n -= (size_t)w;
  }
  return 0;
}

/* Append len bytes to the log file; a logging failure aborts the helper loudly. */
static void log_bytes(FILE *log, const char *buf, size_t len)
{
  if (fwrite(buf, 1, len, log) != len || fflush(log) != 0) {
    perror("labtool: log write");
    exit(2);
  }
}

/* Wait up to IDLE_MS for readable data; return read(2)'s result, or 0 on timeout or EOF. */
static ssize_t read_idle(int fd, char *buf, size_t cap)
{
  struct pollfd p;
  p.fd = fd;
  p.events = POLLIN;
  p.revents = 0;
  int r = poll(&p, 1, IDLE_MS);
  if (r <= 0) {
    return 0;
  }
  ssize_t n = read(fd, buf, cap);
  return n < 0 ? 0 : n;
}

static int listen_local(FILE *portfile)
{
  int ls = socket(AF_INET, SOCK_STREAM, 0);
  if (ls < 0) {
    perror("labtool: socket");
    exit(2);
  }
  struct sockaddr_in a;
  memset(&a, 0, sizeof a);
  a.sin_family = AF_INET;
  a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
  a.sin_port = 0;
  socklen_t alen = sizeof a;
  if (bind(ls, (struct sockaddr *)&a, sizeof a) < 0 || listen(ls, 1) < 0
      || getsockname(ls, (struct sockaddr *)&a, &alen) < 0) {
    perror("labtool: bind/listen");
    exit(2);
  }
  if (fprintf(portfile, "%d\n", (int)ntohs(a.sin_port)) < 0 || fflush(portfile) != 0) {
    perror("labtool: portfile");
    exit(2);
  }
  return ls;
}

static int banner(const char *mode, const char *portpath, const char *logpath)
{
  FILE *pf = fopen(portpath, "w");
  FILE *log = fopen(logpath, "w");
  if (pf == NULL || log == NULL) {
    perror("labtool: open");
    return 2;
  }
  int ls = listen_local(pf);
  if (fclose(pf) != 0) {
    perror("labtool: portfile close");
    return 2;
  }
  int c = accept(ls, NULL, NULL);
  if (c < 0) {
    perror("labtool: accept");
    return 2;
  }
  char buf[4096];
  if (strcmp(mode, "plain") == 0) {
    ssize_t n = read_idle(c, buf, sizeof buf);
    if (n > 0) {
      log_bytes(log, buf, (size_t)n);
    }
    if (write_all(c, "HTTP/1.1 400 Bad Request\r\nContent-Length: 0\r\n\r\n") < 0) {
      perror("labtool: write");
    }
    close(c);
    return 0;
  }
  if (strcmp(mode, "smtp") != 0) {
    fprintf(stderr, "labtool: unknown banner mode %s\n", mode);
    return 2;
  }
  if (write_all(c, "220 mail.lab.test ESMTP\r\n") < 0) {
    return 2;
  }
  int tls = 0;
  for (;;) {
    ssize_t n = read_idle(c, buf, sizeof buf - 1);
    if (n <= 0) {
      break;
    }
    log_bytes(log, buf, (size_t)n);
    buf[n] = '\0';
    if (tls) {
      break; /* the bytes after "220 Ready" are the TLS ClientHello; logged above */
    }
    if (strstr(buf, "EHLO") != NULL
        && write_all(c, "250-mail.lab.test\r\n250 STARTTLS\r\n") < 0) {
      break;
    }
    if (strstr(buf, "STARTTLS") != NULL) {
      if (write_all(c, "220 Ready\r\n") < 0) {
        break;
      }
      tls = 1;
    }
  }
  close(c);
  return 0;
}

int main(int argc, char **argv)
{
  if (argc >= 4 && strcmp(argv[1], "bounded") == 0) {
    char *end = NULL;
    long secs = strtol(argv[2], &end, 10);
    if (end == argv[2] || *end != '\0' || secs <= 0) {
      fprintf(stderr, "labtool: bad seconds %s\n", argv[2]);
      return 2;
    }
    alarm((unsigned)secs);
    execvp(argv[3], argv + 3);
    perror("labtool: exec");
    return 127;
  }
  if (argc == 5 && strcmp(argv[1], "banner") == 0) {
    return banner(argv[2], argv[3], argv[4]);
  }
  fprintf(stderr, "usage: labtool bounded SECS CMD [ARG...] | labtool banner smtp|plain PORTFILE LOGFILE\n");
  return 2;
}
