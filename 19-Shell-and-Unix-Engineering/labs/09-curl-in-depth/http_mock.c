#include <arpa/inet.h>
#include <errno.h>
#include <netinet/in.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/select.h>
#include <sys/socket.h>
#include <sys/types.h>
#include <unistd.h>

static volatile sig_atomic_t g_running = 1;

static void handle_sig(int sig) {
  (void)sig;
  g_running = 0;
}

static int write_all(int fd, const void *buf, size_t len) {
  const char *p = (const char *)buf;
  size_t left = len;
  while (left > 0) {
    ssize_t n = write(fd, p, left);
    if (n < 0) {
      if (errno == EINTR)
        continue;
      return -1;
    }
    p += n;
    left -= (size_t)n;
  }
  return 0;
}

int main(int argc, char **argv) {
  if (argc < 2) {
    fprintf(stderr, "Usage: %s <port_file>\n", argv[0]);
    return 1;
  }

  signal(SIGTERM, handle_sig);
  signal(SIGINT, handle_sig);
  signal(SIGPIPE, SIG_IGN);

  int srv_fd = socket(AF_INET, SOCK_STREAM, 0);
  if (srv_fd < 0) {
    perror("socket");
    return 1;
  }

  int opt = 1;
  setsockopt(srv_fd, SOL_SOCKET, SO_REUSEADDR, &opt, sizeof(opt));

  struct sockaddr_in addr;
  memset(&addr, 0, sizeof(addr));
  addr.sin_family = AF_INET;
  addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
  addr.sin_port = 0;

  if (bind(srv_fd, (struct sockaddr *)&addr, sizeof(addr)) < 0) {
    perror("bind");
    close(srv_fd);
    return 1;
  }

  if (listen(srv_fd, 16) < 0) {
    perror("listen");
    close(srv_fd);
    return 1;
  }

  socklen_t addrlen = sizeof(addr);
  if (getsockname(srv_fd, (struct sockaddr *)&addr, &addrlen) < 0) {
    perror("getsockname");
    close(srv_fd);
    return 1;
  }

  int port = ntohs(addr.sin_port);
  FILE *pf = fopen(argv[1], "w");
  if (!pf) {
    perror("fopen port_file");
    close(srv_fd);
    return 1;
  }
  fprintf(pf, "%d\n", port);
  fclose(pf);

  while (g_running) {
    fd_set rfds;
    FD_ZERO(&rfds);
    FD_SET(srv_fd, &rfds);
    struct timeval tv;
    tv.tv_sec = 30;
    tv.tv_usec = 0;

    int sel = select(srv_fd + 1, &rfds, NULL, NULL, &tv);
    if (sel < 0) {
      if (errno == EINTR)
        continue;
      break;
    }
    if (sel == 0) {
      /* Inactivity timeout */
      break;
    }

    struct sockaddr_in cli_addr;
    socklen_t cli_len = sizeof(cli_addr);
    int cli_fd = accept(srv_fd, (struct sockaddr *)&cli_addr, &cli_len);
    if (cli_fd < 0) {
      if (errno == EINTR)
        continue;
      break;
    }

    char req[8192];
    ssize_t nread = read(cli_fd, req, sizeof(req) - 1);
    if (nread <= 0) {
      close(cli_fd);
      continue;
    }
    req[nread] = '\0';

    char method[16] = {0};
    char path[256] = {0};
    if (sscanf(req, "%15s %255s", method, path) != 2) {
      close(cli_fd);
      continue;
    }

    if (strcmp(path, "/shutdown") == 0) {
      const char *resp = "HTTP/1.1 200 OK\r\nContent-Length: 4\r\nConnection: close\r\n\r\nbye\n";
      if (write_all(cli_fd, resp, strlen(resp)) < 0) { /* ignore */ }
      close(cli_fd);
      break;
    }

    if (strcmp(path, "/status/200") == 0) {
      const char *resp = "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: 2\r\nConnection: close\r\n\r\nOK";
      if (write_all(cli_fd, resp, strlen(resp)) < 0) { /* ignore */ }
    } else if (strcmp(path, "/status/404") == 0) {
      const char *resp = "HTTP/1.1 404 Not Found\r\nContent-Type: text/plain\r\nContent-Length: 9\r\nConnection: close\r\n\r\nNot Found";
      if (write_all(cli_fd, resp, strlen(resp)) < 0) { /* ignore */ }
    } else if (strcmp(path, "/status/500") == 0) {
      const char *resp = "HTTP/1.1 500 Internal Server Error\r\nContent-Type: application/json\r\nContent-Length: 26\r\nConnection: close\r\n\r\n{\"error\":\"server_failure\"}\n";
      if (write_all(cli_fd, resp, strlen(resp)) < 0) { /* ignore */ }
    } else if (strcmp(path, "/redirect") == 0) {
      const char *resp = "HTTP/1.1 303 See Other\r\nLocation: /status/200\r\nContent-Length: 0\r\nConnection: close\r\n\r\n";
      if (write_all(cli_fd, resp, strlen(resp)) < 0) { /* ignore */ }
    } else if (strncmp(path, "/redir/", 7) == 0) {
      int code = atoi(path + 7);
      char redir[256];
      int rlen = snprintf(redir, sizeof(redir),
                          "HTTP/1.1 %d Redirect\r\nLocation: /echo_request\r\nContent-Length: 0\r\nConnection: close\r\n\r\n",
                          code);
      if (rlen > 0) {
        if (write_all(cli_fd, redir, (size_t)rlen) < 0) { /* ignore */ }
      }
    } else if (strcmp(path, "/echo_request") == 0) {
      const char *cl = strstr(req, "\r\nContent-Length:") ? "present" : "absent";
      char msg[128];
      int mlen = snprintf(msg, sizeof(msg), "method=%s content_length=%s", method, cl);
      char rhdr[256];
      int rhlen = snprintf(rhdr, sizeof(rhdr),
                           "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: %d\r\nConnection: close\r\n\r\n",
                           mlen);
      if (rhlen > 0 && mlen > 0) {
        if (write_all(cli_fd, rhdr, (size_t)rhlen) < 0) { /* ignore */ }
        if (write_all(cli_fd, msg, (size_t)mlen) < 0) { /* ignore */ }
      }
    } else if (strcmp(path, "/check_headers") == 0) {
      char *hdr_end = strstr(req, "\r\n\r\n");
      size_t hdr_len = hdr_end ? (size_t)(hdr_end - req) : (size_t)nread;
      char header_resp[8192];
      int hlen = snprintf(header_resp, sizeof(header_resp),
                          "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: %zu\r\nConnection: close\r\n\r\n",
                          hdr_len);
      if (hlen > 0) {
        if (write_all(cli_fd, header_resp, (size_t)hlen) < 0) { /* ignore */ }
        if (write_all(cli_fd, req, hdr_len) < 0) { /* ignore */ }
      }
    } else if (strcmp(path, "/echo_body") == 0) {
      char *body_start = strstr(req, "\r\n\r\n");
      size_t body_len = 0;
      const char *body_ptr = "";
      if (body_start) {
        body_start += 4;
        body_len = (size_t)(nread - (body_start - req));
        body_ptr = body_start;
      }
      char echo_hdr[256];
      int ehlen = snprintf(echo_hdr, sizeof(echo_hdr),
                           "HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\nContent-Length: %zu\r\nConnection: close\r\n\r\n",
                           body_len);
      if (ehlen > 0) {
        if (write_all(cli_fd, echo_hdr, (size_t)ehlen) < 0) { /* ignore */ }
        if (body_len > 0) {
          if (write_all(cli_fd, body_ptr, body_len) < 0) { /* ignore */ }
        }
      }
    } else {
      const char *resp = "HTTP/1.1 200 OK\r\nContent-Length: 5\r\nConnection: close\r\n\r\nhello\n";
      if (write_all(cli_fd, resp, strlen(resp)) < 0) { /* ignore */ }
    }

    close(cli_fd);
  }

  close(srv_fd);
  return 0;
}
