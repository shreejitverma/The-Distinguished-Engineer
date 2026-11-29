/*
 * A minimal client of the OpenSSH multiplexing protocol (PROTOCOL.mux, version 4).
 *   muxclient SOCKET hello    exchange hellos and print the master protocol version and its first extension
 *   muxclient SOCKET alive    send MUX_C_ALIVE_CHECK and print the master's pid
 *   muxclient SOCKET badver   send a hello with version 5 and report that the master hangs up
 * Both sides send a hello without waiting; the master sends its own as soon as it accepts the connection.
 * Every packet is: uint32 length, then the body, all big endian.
 * The whole program is bounded by alarm(10).
 */
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

#define MUX_MSG_HELLO 0x00000001u
#define MUX_C_ALIVE_CHECK 0x10000004u
#define MUX_S_ALIVE 0x80000005u
#define REQUEST_ID 77u

static void put32(unsigned char *p, uint32_t v)
{
  p[0] = (unsigned char)(v >> 24);
  p[1] = (unsigned char)(v >> 16);
  p[2] = (unsigned char)(v >> 8);
  p[3] = (unsigned char)v;
}

static uint32_t get32(const unsigned char *p)
{
  return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | p[3];
}

/* Read exactly n bytes; return the count read (less than n only on EOF or error). */
static size_t read_full(int fd, unsigned char *buf, size_t n)
{
  size_t got = 0;
  while (got < n) {
    ssize_t r = read(fd, buf + got, n - got);
    if (r <= 0)
      break;
    got += (size_t)r;
  }
  return got;
}

/* Send one packet whose body is len32 words. */
static int send_words(int fd, const uint32_t *words, size_t count)
{
  unsigned char buf[64];
  size_t i, total = 4 + 4 * count;
  put32(buf, (uint32_t)(4 * count));
  for (i = 0; i < count; i++)
    put32(buf + 4 + 4 * i, words[i]);
  return write(fd, buf, total) == (ssize_t)total ? 0 : -1;
}

/* Read one packet body into body (at most cap bytes); return its length or -1 on EOF or error. */
static int recv_body(int fd, unsigned char *body, size_t cap)
{
  unsigned char hdr[4];
  uint32_t len;
  if (read_full(fd, hdr, 4) != 4)
    return -1;
  len = get32(hdr);
  if (len > cap)
    return -1;
  if (read_full(fd, body, len) != len)
    return -1;
  return (int)len;
}

int main(int argc, char **argv)
{
  struct sockaddr_un sa;
  unsigned char body[64];
  uint32_t words[2];
  int fd, len;

  if (argc != 3) {
    fprintf(stderr, "usage: muxclient SOCKET hello|alive|badver\n");
    return 2;
  }
  alarm(10);
  memset(&sa, 0, sizeof(sa));
  sa.sun_family = AF_UNIX;
  if (strlen(argv[1]) >= sizeof(sa.sun_path)) {
    fprintf(stderr, "muxclient: socket path too long\n");
    return 2;
  }
  strcpy(sa.sun_path, argv[1]);
  fd = socket(AF_UNIX, SOCK_STREAM, 0);
  if (fd < 0 || connect(fd, (struct sockaddr *)&sa, sizeof(sa)) < 0) {
    perror("muxclient: connect");
    return 1;
  }

  words[0] = MUX_MSG_HELLO;
  words[1] = strcmp(argv[2], "badver") == 0 ? 5u : 4u;
  if (send_words(fd, words, 2) < 0)
    return 1;
  len = recv_body(fd, body, sizeof(body));
  if (len < 8 || get32(body) != MUX_MSG_HELLO) {
    fprintf(stderr, "muxclient: no hello from master\n");
    return 1;
  }
  if (strcmp(argv[2], "hello") == 0) {
    char ext[16] = "none";
    if (len >= 16 && get32(body + 8) < sizeof(ext) && 12 + get32(body + 8) <= (uint32_t)len) {
      memcpy(ext, body + 12, get32(body + 8));
      ext[get32(body + 8)] = 0;
    }
    printf("hello version=%u extension=%s\n", (unsigned)get32(body + 4), ext);
    return 0;
  }
  if (strcmp(argv[2], "badver") == 0) {
    /* The master logs the version mismatch and closes the connection: the next read is EOF. */
    len = recv_body(fd, body, sizeof(body));
    printf("badver eof=%d\n", len < 0);
    return 0;
  }

  words[0] = MUX_C_ALIVE_CHECK;
  words[1] = REQUEST_ID;
  if (send_words(fd, words, 2) < 0)
    return 1;
  len = recv_body(fd, body, sizeof(body));
  if (len != 12 || get32(body) != MUX_S_ALIVE || get32(body + 4) != REQUEST_ID) {
    fprintf(stderr, "muxclient: bad alive reply\n");
    return 1;
  }
  printf("alive reply=0x%08x rid=%u pid=%u\n", (unsigned)get32(body), (unsigned)get32(body + 4),
    (unsigned)get32(body + 8));
  return 0;
}
