#define _POSIX_C_SOURCE 200809L
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/types.h>
#include <sys/socket.h>
#include <netinet/in.h>
#include <arpa/inet.h>

static int write_all(int fd, const char *buf, size_t len) {
  size_t total = 0;
  while (total < len) {
    ssize_t n = write(fd, buf + total, len - total);
    if (n <= 0) {
      return -1;
    }
    total += (size_t)n;
  }
  return 0;
}

int main(int argc, char **argv) {
  if (argc < 4) {
    fprintf(stderr, "Usage: %s <mode> <port_file> <max_requests>\n", argv[0]);
    return 1;
  }

  const char *mode = argv[1];
  const char *port_file = argv[2];
  int max_requests = atoi(argv[3]);

  int server_fd = socket(AF_INET, SOCK_STREAM, 0);
  if (server_fd < 0) {
    perror("socket");
    return 1;
  }

  int opt = 1;
  if (setsockopt(server_fd, SOL_SOCKET, SO_REUSEADDR, &opt, sizeof(opt)) < 0) {
    perror("setsockopt");
    close(server_fd);
    return 1;
  }

  struct sockaddr_in addr;
  memset(&addr, 0, sizeof(addr));
  addr.sin_family = AF_INET;
  if (inet_pton(AF_INET, "127.0.0.1", &addr.sin_addr) <= 0) {
    perror("inet_pton");
    close(server_fd);
    return 1;
  }
  addr.sin_port = 0; /* ephemeral port */

  if (bind(server_fd, (struct sockaddr *)&addr, sizeof(addr)) < 0) {
    perror("bind");
    close(server_fd);
    return 1;
  }

  if (listen(server_fd, 16) < 0) {
    perror("listen");
    close(server_fd);
    return 1;
  }

  socklen_t addr_len = sizeof(addr);
  if (getsockname(server_fd, (struct sockaddr *)&addr, &addr_len) < 0) {
    perror("getsockname");
    close(server_fd);
    return 1;
  }

  int port = ntohs(addr.sin_port);

  FILE *pf = fopen(port_file, "w");
  if (!pf) {
    perror("fopen port_file");
    close(server_fd);
    return 1;
  }
  fprintf(pf, "%d\n", port);
  fclose(pf);

  int req_count = 0;
  while (req_count < max_requests) {
    int client_fd = accept(server_fd, NULL, NULL);
    if (client_fd < 0) {
      break;
    }
    req_count++;

    char req_buf[2048];
    ssize_t r = read(client_fd, req_buf, sizeof(req_buf) - 1);
    (void)r;

    if (strcmp(mode, "503_then_200") == 0) {
      if (req_count < 3) {
        const char *resp =
            "HTTP/1.1 503 Service Unavailable\r\n"
            "Content-Type: text/plain\r\n"
            "Content-Length: 15\r\n"
            "Retry-After: 0\r\n"
            "Connection: close\r\n"
            "\r\n"
            "503 Unavailable";
        if (write_all(client_fd, resp, strlen(resp)) < 0) { /* ignore */ }
      } else {
        const char *resp =
            "HTTP/1.1 200 OK\r\n"
            "Content-Type: text/plain\r\n"
            "Content-Length: 10\r\n"
            "Connection: close\r\n"
            "\r\n"
            "200 OK RES";
        if (write_all(client_fd, resp, strlen(resp)) < 0) { /* ignore */ }
      }
    } else if (strcmp(mode, "always_500") == 0) {
      const char *resp =
          "HTTP/1.1 500 Internal Server Error\r\n"
          "Content-Type: text/plain\r\n"
          "Content-Length: 14\r\n"
          "Connection: close\r\n"
          "\r\n"
          "500 Server Err";
      if (write_all(client_fd, resp, strlen(resp)) < 0) { /* ignore */ }
    } else if (strcmp(mode, "hang") == 0) {
      sleep(3);
      const char *resp =
          "HTTP/1.1 200 OK\r\n"
          "Content-Length: 6\r\n"
          "Connection: close\r\n"
          "\r\n"
          "SLOWOK";
      if (write_all(client_fd, resp, strlen(resp)) < 0) { /* ignore */ }
    } else if (strcmp(mode, "partial_pipe") == 0) {
      if (req_count % 2 == 1) {
        const char *resp =
            "HTTP/1.1 500 Internal Server Error\r\n"
            "Content-Length: 20\r\n"
            "Connection: close\r\n"
            "\r\n"
            "PARTIAL_HEADER_LEAK_";
        if (write_all(client_fd, resp, strlen(resp)) < 0) { /* ignore */ }
      } else {
        const char *resp =
            "HTTP/1.1 200 OK\r\n"
            "Content-Length: 11\r\n"
            "Connection: close\r\n"
            "\r\n"
            "FINAL_VALID";
        if (write_all(client_fd, resp, strlen(resp)) < 0) { /* ignore */ }
      }
    } else {
      const char *resp =
          "HTTP/1.1 200 OK\r\n"
          "Content-Length: 7\r\n"
          "Connection: close\r\n"
          "\r\n"
          "DEFAULT";
      if (write_all(client_fd, resp, strlen(resp)) < 0) { /* ignore */ }
    }

    close(client_fd);
  }

  close(server_fd);
  return 0;
}
