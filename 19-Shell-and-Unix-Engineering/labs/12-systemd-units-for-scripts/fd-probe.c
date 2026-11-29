/*
 * fd-probe.c: report facts about the process's own descriptors and signals.
 *
 * usage: fd-probe type FD       print socket, pipe, chr, reg, dir, other, or closed
 *        fd-probe open PATH     open PATH write-only and print ok, or the errno name
 *        fd-probe sigpipe       print ignored or default for the SIGPIPE disposition
 */
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

int main(int argc, char **argv) {
  if (argc == 3 && strcmp(argv[1], "type") == 0) {
    struct stat st;
    if (fstat(atoi(argv[2]), &st) < 0) {
      puts("closed");
    } else if (S_ISSOCK(st.st_mode)) {
      puts("socket");
    } else if (S_ISFIFO(st.st_mode)) {
      puts("pipe");
    } else if (S_ISCHR(st.st_mode)) {
      puts("chr");
    } else if (S_ISREG(st.st_mode)) {
      puts("reg");
    } else if (S_ISDIR(st.st_mode)) {
      puts("dir");
    } else {
      puts("other");
    }
    return 0;
  }
  if (argc == 3 && strcmp(argv[1], "open") == 0) {
    int fd = open(argv[2], O_WRONLY);
    if (fd >= 0) {
      puts("ok");
    } else if (errno == ENXIO) {
      puts("ENXIO");
    } else if (errno == ENOENT) {
      puts("ENOENT");
    } else if (errno == EACCES) {
      puts("EACCES");
    } else {
      printf("errno-%d\n", errno);
    }
    return 0;
  }
  if (argc == 2 && strcmp(argv[1], "sigpipe") == 0) {
    struct sigaction sa;
    if (sigaction(SIGPIPE, NULL, &sa) < 0) {
      perror("sigaction");
      return 2;
    }
    puts(sa.sa_handler == SIG_IGN ? "ignored" : "default");
    return 0;
  }
  fprintf(stderr, "usage: fd-probe type FD | open PATH | sigpipe\n");
  return 2;
}
