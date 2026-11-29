/*
 * fakesrv: a one-shot TCP listener that plays the server's first bytes of an SSH connection and records
 * everything the client sends back, so a lab can read the client's real identification string and KEXINIT.
 *
 * Usage: fakesrv PORTFILE CAPFILE BANNERFILE|-
 *   Listens on 127.0.0.1 with an ephemeral port and writes the port number to PORTFILE (atomically).
 *   Accepts one connection, sends the raw bytes of BANNERFILE (nothing for "-"), then appends every byte
 *   received to CAPFILE until the peer closes or 1.5 s pass with no new data, and exits 0.
 *   Gives up (exit 3) if nobody connects within 10 s.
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

#define ACCEPT_TIMEOUT_MS 10000
#define IDLE_TIMEOUT_MS 1500

static int write_all(int fd, const char *buf, size_t len) {
  while (len > 0) {
    ssize_t w = write(fd, buf, len);
    if (w < 0) {
      if (errno == EINTR) continue;
      return -1;
    }
    buf += w;
    len -= (size_t)w;
  }
  return 0;
}

int main(int argc, char **argv) {
  if (argc != 4) {
    fprintf(stderr, "usage: fakesrv PORTFILE CAPFILE BANNERFILE|-\n");
    return 2;
  }
  int ls = socket(AF_INET, SOCK_STREAM, 0);
  if (ls < 0) { perror("socket"); return 1; }
  struct sockaddr_in sa;
  memset(&sa, 0, sizeof sa);
  sa.sin_family = AF_INET;
  sa.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
  sa.sin_port = 0;
  socklen_t sl = sizeof sa;
  if (bind(ls, (struct sockaddr *)&sa, sizeof sa) < 0 || listen(ls, 1) < 0 ||
      getsockname(ls, (struct sockaddr *)&sa, &sl) < 0) {
    perror("bind/listen");
    return 1;
  }
  size_t plen = strlen(argv[1]);
  char *tmp = malloc(plen + 5);
  if (tmp == NULL) return 1;
  memcpy(tmp, argv[1], plen);
  memcpy(tmp + plen, ".tmp", 5);
  FILE *pf = fopen(tmp, "w");
  if (pf == NULL) { perror("portfile"); return 1; }
  fprintf(pf, "%d\n", (int)ntohs(sa.sin_port));
  if (fclose(pf) != 0 || rename(tmp, argv[1]) != 0) { perror("portfile"); return 1; }

  struct pollfd p = { .fd = ls, .events = POLLIN };
  if (poll(&p, 1, ACCEPT_TIMEOUT_MS) <= 0) return 3;
  int c = accept(ls, NULL, NULL);
  if (c < 0) { perror("accept"); return 1; }

  if (strcmp(argv[3], "-") != 0) {
    FILE *bf = fopen(argv[3], "rb");
    if (bf == NULL) { perror("bannerfile"); return 1; }
    char buf[65536];
    size_t n = fread(buf, 1, sizeof buf, bf);
    fclose(bf);
    if (write_all(c, buf, n) < 0) { perror("send banner"); return 1; }
  }

  FILE *cap = fopen(argv[2], "wb");
  if (cap == NULL) { perror("capfile"); return 1; }
  for (;;) {
    struct pollfd q = { .fd = c, .events = POLLIN };
    int r = poll(&q, 1, IDLE_TIMEOUT_MS);
    if (r <= 0) break;
    char buf[65536];
    ssize_t n = read(c, buf, sizeof buf);
    if (n <= 0) break;
    if (fwrite(buf, 1, (size_t)n, cap) != (size_t)n) { perror("capture"); return 1; }
  }
  if (fclose(cap) != 0) { perror("capture"); return 1; }
  close(c);
  close(ls);
  return 0;
}
