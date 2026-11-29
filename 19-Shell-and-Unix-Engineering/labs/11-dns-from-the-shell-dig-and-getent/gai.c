/*
 * gai: print what getaddrinfo(3) returns for one name.
 *
 * Usage: gai NAME FAMILY FLAGS
 *   FAMILY: 0 (AF_UNSPEC), 4 (AF_INET), 6 (AF_INET6)
 *   FLAGS:  "-" for none, or letters: n AI_NUMERICHOST, c AI_CANONNAME, a AI_ADDRCONFIG
 * Output: one "inet ADDRESS" or "inet6 ADDRESS" line per result (stream sockets only),
 *         or "error EAI_xxx" computed from the returned code, with exit status 1.
 */
#include <arpa/inet.h>
#include <netdb.h>
#include <netinet/in.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/types.h>

static const char *eai_name(int rc) {
  switch (rc) {
#ifdef EAI_ADDRFAMILY
  case EAI_ADDRFAMILY: return "EAI_ADDRFAMILY";
#endif
  case EAI_AGAIN: return "EAI_AGAIN";
  case EAI_BADFLAGS: return "EAI_BADFLAGS";
  case EAI_FAIL: return "EAI_FAIL";
  case EAI_FAMILY: return "EAI_FAMILY";
  case EAI_MEMORY: return "EAI_MEMORY";
#ifdef EAI_NODATA
  case EAI_NODATA: return "EAI_NODATA";
#endif
  case EAI_NONAME: return "EAI_NONAME";
  case EAI_SERVICE: return "EAI_SERVICE";
  case EAI_SOCKTYPE: return "EAI_SOCKTYPE";
  case EAI_SYSTEM: return "EAI_SYSTEM";
  default: return "EAI_OTHER";
  }
}

int main(int argc, char **argv) {
  struct addrinfo hints, *res, *p;
  int rc;
  const char *f;
  char buf[INET6_ADDRSTRLEN];
  if (argc != 4) { fprintf(stderr, "usage: gai NAME FAMILY FLAGS\n"); return 2; }
  memset(&hints, 0, sizeof hints);
  hints.ai_socktype = SOCK_STREAM;
  switch (argv[2][0]) {
  case '4': hints.ai_family = AF_INET; break;
  case '6': hints.ai_family = AF_INET6; break;
  default: hints.ai_family = AF_UNSPEC; break;
  }
  for (f = argv[3]; *f; f++) {
    if (*f == 'n') hints.ai_flags |= AI_NUMERICHOST;
    if (*f == 'c') hints.ai_flags |= AI_CANONNAME;
    if (*f == 'a') hints.ai_flags |= AI_ADDRCONFIG;
  }
  rc = getaddrinfo(argv[1], NULL, &hints, &res);
  if (rc != 0) {
    printf("error %s\n", eai_name(rc));
    return 1;
  }
  for (p = res; p; p = p->ai_next) {
    const void *a = p->ai_family == AF_INET ? (const void *)&((struct sockaddr_in *)p->ai_addr)->sin_addr
                                            : (const void *)&((struct sockaddr_in6 *)p->ai_addr)->sin6_addr;
    if (!inet_ntop(p->ai_family, a, buf, sizeof buf)) continue;
    printf("%s %s\n", p->ai_family == AF_INET ? "inet" : "inet6", buf);
  }
  freeaddrinfo(res);
  return 0;
}
