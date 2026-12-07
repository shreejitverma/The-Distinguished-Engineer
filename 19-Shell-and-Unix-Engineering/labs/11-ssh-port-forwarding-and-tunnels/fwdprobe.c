/*
 * fwdprobe: a tiny TCP and SOCKS probe for the SSH forwarding lab.
 * Every mode is bounded by alarm(), so a stuck peer can never hang a test.
 *
 *   fwdprobe serve [COUNT]                  listen on 127.0.0.1:0, print the port, answer COUNT lines
 *   fwdprobe free                           print a 127.0.0.1 port that nothing listens on
 *   fwdprobe ask HOST PORT MSG              send MSG and a newline, print the reply line or EOF
 *   (HOST is a numeric IPv4 or IPv6 address in every client mode)
 *   fwdprobe socks5 HOST PORT DEST DPORT MSG    SOCKS5 CONNECT with a domain name, then MSG
 *   fwdprobe socks4a HOST PORT DEST DPORT MSG   SOCKS4A CONNECT, then MSG
 *   fwdprobe askunix PATH MSG               like ask, over a Unix domain socket
 *   fwdprobe socks5cmd HOST PORT CMD        SOCKS5 request with command byte CMD (2 BIND, 3 UDP)
 *
 * Exit status: 0 reply received, 2 connect failed, 3 EOF before a reply, 4 no reply within
 * BOUND_SECONDS, 1 usage or I/O error. A failed connect and an expired bound are also explained on stderr.
 */
#include <arpa/inet.h>
#include <errno.h>
#include <netdb.h>
#include <netinet/in.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

#define BOUND_SECONDS 20
#define TEXT(x) #x
#define SECONDS_TEXT(x) TEXT(x)

static int
listen_loopback(unsigned *port)
{
	struct sockaddr_in sa;
	socklen_t len = sizeof(sa);
	int fd = socket(AF_INET, SOCK_STREAM, 0);

	if (fd < 0)
		return -1;
	memset(&sa, 0, sizeof(sa));
	sa.sin_family = AF_INET;
	sa.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
	if (bind(fd, (struct sockaddr *)&sa, sizeof(sa)) < 0 || listen(fd, 8) < 0 ||
	    getsockname(fd, (struct sockaddr *)&sa, &len) < 0) {
		close(fd);
		return -1;
	}
	*port = ntohs(sa.sin_port);
	return fd;
}

/* HOST is a numeric IPv4 or IPv6 address, so the probe connects to exactly the family it is given. */
static int
connect_to(const char *host, const char *port)
{
	struct addrinfo hints, *ai;
	int fd, err;

	memset(&hints, 0, sizeof(hints));
	hints.ai_family = AF_UNSPEC;
	hints.ai_socktype = SOCK_STREAM;
	hints.ai_flags = AI_NUMERICHOST | AI_NUMERICSERV;
	err = getaddrinfo(host, port, &hints, &ai);
	if (err != 0) {
		fprintf(stderr, "fwdprobe: address %s port %s: %s\n", host, port, gai_strerror(err));
		return -1;
	}
	fd = socket(ai->ai_family, ai->ai_socktype, ai->ai_protocol);
	if (fd < 0 || connect(fd, ai->ai_addr, ai->ai_addrlen) < 0) {
		fprintf(stderr, "fwdprobe: connect %s port %s: %s\n", host, port, strerror(errno));
		if (fd >= 0)
			close(fd);
		fd = -1;
	}
	freeaddrinfo(ai);
	return fd;
}

static int
connect_unix(const char *path)
{
	struct sockaddr_un sa;
	int fd = socket(AF_UNIX, SOCK_STREAM, 0);

	if (fd < 0)
		return -1;
	memset(&sa, 0, sizeof(sa));
	sa.sun_family = AF_UNIX;
	if (strlen(path) >= sizeof(sa.sun_path)) {
		close(fd);
		return -1;
	}
	strcpy(sa.sun_path, path);
	if (connect(fd, (struct sockaddr *)&sa, sizeof(sa)) < 0) {
		close(fd);
		return -1;
	}
	return fd;
}

static int
send_all(int fd, const void *buf, size_t n)
{
	const char *p = buf;

	while (n > 0) {
		ssize_t w = write(fd, p, n);

		if (w <= 0)
			return -1;
		p += w;
		n -= (size_t)w;
	}
	return 0;
}

/* Read up to n bytes; stop early at EOF. Returns the byte count. */
static size_t
read_upto(int fd, unsigned char *buf, size_t n)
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

/* Read one line (without the newline) into buf; returns its length, or -1 on EOF before any byte. */
static int
read_line(int fd, char *buf, size_t cap)
{
	size_t n = 0;
	int seen = 0;
	char c;

	while (n + 1 < cap) {
		ssize_t r = read(fd, &c, 1);

		if (r <= 0)
			break;
		seen = 1;
		if (c == '\n')
			break;
		buf[n++] = c;
	}
	buf[n] = '\0';
	return seen ? (int)n : -1;
}

static int
print_reply(int fd)
{
	char line[256];
	int n = read_line(fd, line, sizeof(line));

	if (n < 0) {
		puts("EOF");
		return 3;
	}
	puts(line);
	return 0;
}

static int
do_serve(int count)
{
	unsigned port;
	int lfd = listen_loopback(&port);

	if (lfd < 0)
		return 1;
	printf("%u\n", port);
	fflush(stdout);
	while (count-- > 0) {
		char line[256], reply[300];
		int cfd = accept(lfd, NULL, NULL), n;

		if (cfd < 0)
			return 1;
		n = read_line(cfd, line, sizeof(line));
		if (n >= 0) {
			snprintf(reply, sizeof(reply), "echo:%s\n", line);
			if (send_all(cfd, reply, strlen(reply)) < 0) {
				/* the peer went away; keep serving */
			}
		}
		close(cfd);
	}
	return 0;
}

static void
print_hex(const unsigned char *b, size_t n)
{
	size_t i;

	for (i = 0; i < n; i++)
		printf("%02x", b[i]);
	putchar('\n');
}

static int
do_socks5(const char *host, const char *port, const char *dest, const char *dport,
    const char *msg)
{
	unsigned char hello[3] = {5, 1, 0}, auth[2], req[300], rep[10];
	size_t n = 0;
	int fd = connect_to(host, port);
	unsigned dp = (unsigned)atoi(dport);

	if (fd < 0)
		return 2;
	if (send_all(fd, hello, 3) < 0 || read_upto(fd, auth, 2) != 2) {
		puts("EOF");
		return 3;
	}
	printf("method=%02x%02x\n", auth[0], auth[1]);
	req[n++] = 5;
	req[n++] = 1;
	req[n++] = 0;
	req[n++] = 3;
	req[n++] = (unsigned char)strlen(dest);
	memcpy(req + n, dest, strlen(dest));
	n += strlen(dest);
	req[n++] = (unsigned char)(dp >> 8);
	req[n++] = (unsigned char)(dp & 0xff);
	if (send_all(fd, req, n) < 0 || read_upto(fd, rep, 10) != 10) {
		puts("EOF");
		return 3;
	}
	fputs("reply=", stdout);
	print_hex(rep, 10);
	if (send_all(fd, msg, strlen(msg)) < 0 || send_all(fd, "\n", 1) < 0)
		return 1;
	return print_reply(fd);
}

static int
do_socks4a(const char *host, const char *port, const char *dest, const char *dport,
    const char *msg)
{
	unsigned char req[300], rep[8];
	size_t n = 0;
	int fd = connect_to(host, port);
	unsigned dp = (unsigned)atoi(dport);

	if (fd < 0)
		return 2;
	req[n++] = 4;
	req[n++] = 1;
	req[n++] = (unsigned char)(dp >> 8);
	req[n++] = (unsigned char)(dp & 0xff);
	req[n++] = 0;
	req[n++] = 0;
	req[n++] = 0;
	req[n++] = 1; /* 0.0.0.x with x != 0 marks SOCKS4A */
	req[n++] = 0; /* empty user id */
	memcpy(req + n, dest, strlen(dest) + 1);
	n += strlen(dest) + 1;
	if (send_all(fd, req, n) < 0 || read_upto(fd, rep, 8) != 8) {
		puts("EOF");
		return 3;
	}
	fputs("reply=", stdout);
	print_hex(rep, 8);
	if (send_all(fd, msg, strlen(msg)) < 0 || send_all(fd, "\n", 1) < 0)
		return 1;
	return print_reply(fd);
}

static int
do_socks5cmd(const char *host, const char *port, const char *cmd)
{
	unsigned char hello[3] = {5, 1, 0}, auth[2], req[10] = {5, 0, 0, 1, 127, 0, 0, 1, 0, 80};
	unsigned char rep[16];
	size_t got;
	int fd = connect_to(host, port);

	if (fd < 0)
		return 2;
	req[1] = (unsigned char)atoi(cmd);
	if (send_all(fd, hello, 3) < 0 || read_upto(fd, auth, 2) != 2)
		return 1;
	if (send_all(fd, req, sizeof(req)) < 0)
		return 1;
	got = read_upto(fd, rep, sizeof(rep));
	if (got == 0) {
		puts("closed");
		return 3;
	}
	print_hex(rep, got);
	return 0;
}

/* A client mode that outlives its bound says so and exits 4, rather than dying silently. */
static void
on_alarm(int sig)
{
	static const char msg[] = "fwdprobe: no reply within " SECONDS_TEXT(BOUND_SECONDS) " seconds\n";
	ssize_t w;

	(void)sig;
	w = write(STDERR_FILENO, msg, sizeof(msg) - 1);
	(void)w;
	_exit(4);
}

int
main(int argc, char **argv)
{
	int fd;

	alarm(BOUND_SECONDS);
	signal(SIGPIPE, SIG_IGN);
	/* serve keeps the default action: a target that outlives its bound just ends */
	if (argc >= 2 && strcmp(argv[1], "serve") == 0)
		return do_serve(argc >= 3 ? atoi(argv[2]) : 1);
	signal(SIGALRM, on_alarm);
	if (argc == 2 && strcmp(argv[1], "free") == 0) {
		unsigned port;

		fd = listen_loopback(&port);
		if (fd < 0)
			return 1;
		close(fd);
		printf("%u\n", port);
		return 0;
	}
	if (argc == 5 && strcmp(argv[1], "ask") == 0) {
		fd = connect_to(argv[2], argv[3]);
		if (fd < 0)
			return 2;
		if (send_all(fd, argv[4], strlen(argv[4])) < 0 || send_all(fd, "\n", 1) < 0) {
			/* a forward that closes at once makes this write fail; the read reports it */
		}
		return print_reply(fd);
	}
	if (argc == 4 && strcmp(argv[1], "askunix") == 0) {
		fd = connect_unix(argv[2]);
		if (fd < 0)
			return 2;
		if (send_all(fd, argv[3], strlen(argv[3])) < 0 || send_all(fd, "\n", 1) < 0) {
			/* see the ask mode: the read reports a forward that closed at once */
		}
		return print_reply(fd);
	}
	if (argc == 7 && strcmp(argv[1], "socks5") == 0)
		return do_socks5(argv[2], argv[3], argv[4], argv[5], argv[6]);
	if (argc == 7 && strcmp(argv[1], "socks4a") == 0)
		return do_socks4a(argv[2], argv[3], argv[4], argv[5], argv[6]);
	if (argc == 5 && strcmp(argv[1], "socks5cmd") == 0)
		return do_socks5cmd(argv[2], argv[3], argv[4]);
	fputs("usage: fwdprobe serve|free|ask|askunix|socks5|socks4a|socks5cmd ...\n", stderr);
	return 1;
}
