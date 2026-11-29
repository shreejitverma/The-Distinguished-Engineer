/* probe: observe what a program sees about its standard streams.
 *
 *   probe isatty N         print "tty" or "not-tty" for file descriptor N, exit 0 either way
 *   probe seekable         print "seekable" or "not-seekable ESPIPE" for standard input
 *   probe pty CMD [ARG...] run CMD with standard output (and error) on a pseudo-terminal slave,
 *                          with output post-processing off, and copy what it wrote to our stdout
 *
 * Exit status of "pty" is the exit status of CMD, or 3 on a timeout (CMD is killed).
 * The timeout is 20000 ms unless PROBE_TIMEOUT_MS says otherwise.
 */
#define _XOPEN_SOURCE 600
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <termios.h>
#include <unistd.h>

#define PTY_TIMEOUT_MS 20000 /* override with PROBE_TIMEOUT_MS */

static int copy_out(const char *buf, ssize_t n)
{
	while (n > 0) {
		ssize_t w = write(STDOUT_FILENO, buf, (size_t)n);
		if (w < 0)
			return -1;
		buf += w;
		n -= w;
	}
	return 0;
}

static int run_on_pty(char **argv)
{
	int master = posix_openpt(O_RDWR | O_NOCTTY);
	if (master < 0 || grantpt(master) < 0 || unlockpt(master) < 0) {
		perror("pty");
		return 4;
	}
	const char *name = ptsname(master);
	if (name == NULL) {
		perror("ptsname");
		return 4;
	}
	/* The parent keeps its own slave descriptor open until the child is reaped, so the
	 * kernel never hangs up the line while output is still queued for us to read. */
	int slave = open(name, O_RDWR | O_NOCTTY);
	if (slave < 0) {
		perror("open slave");
		return 4;
	}
	struct termios t;
	if (tcgetattr(slave, &t) == 0) {
		t.c_oflag &= ~(tcflag_t)OPOST;
		if (tcsetattr(slave, TCSANOW, &t) < 0) {
			perror("tcsetattr");
			return 4;
		}
	}
	pid_t pid = fork();
	if (pid < 0) {
		perror("fork");
		return 4;
	}
	if (pid == 0) {
		close(master);
		if (dup2(slave, STDOUT_FILENO) < 0 || dup2(slave, STDERR_FILENO) < 0)
			_exit(126);
		if (slave > STDERR_FILENO)
			close(slave);
		execvp(argv[0], argv);
		_exit(127);
	}
	int waited = 0, status = 0, waited_ms = 0, limit_ms = PTY_TIMEOUT_MS;
	const char *env_ms = getenv("PROBE_TIMEOUT_MS");
	if (env_ms != NULL && atoi(env_ms) > 0)
		limit_ms = atoi(env_ms);
	char buf[4096];
	for (;;) {
		struct pollfd p = { master, POLLIN, 0 };
		int r = poll(&p, 1, 50);
		if (r > 0 && (p.revents & POLLIN)) {
			ssize_t n = read(master, buf, sizeof buf);
			if (n > 0) {
				if (copy_out(buf, n) < 0)
					return 4;
				continue;
			}
		}
		if (!waited && waitpid(pid, &status, WNOHANG) == pid)
			waited = 1;
		if (waited && r <= 0)
			break;
		waited_ms += 50;
		if (waited_ms >= limit_ms) {
			kill(pid, SIGKILL);
			if (waitpid(pid, &status, 0) < 0) {
				perror("waitpid");
			}
			return 3;
		}
	}
	return WIFEXITED(status) ? WEXITSTATUS(status) : 128 + WTERMSIG(status);
}

int main(int argc, char **argv)
{
	if (argc == 3 && strcmp(argv[1], "isatty") == 0) {
		int fd = atoi(argv[2]);
		puts(isatty(fd) ? "tty" : "not-tty");
		return 0;
	}
	if (argc == 2 && strcmp(argv[1], "seekable") == 0) {
		if (lseek(STDIN_FILENO, 0, SEEK_CUR) >= 0)
			puts("seekable");
		else if (errno == ESPIPE)
			puts("not-seekable ESPIPE");
		else
			printf("not-seekable errno=%d\n", errno);
		return 0;
	}
	if (argc >= 3 && strcmp(argv[1], "pty") == 0)
		return run_on_pty(argv + 2);
	fputs("usage: probe isatty N | seekable | pty CMD [ARG...]\n", stderr);
	return 2;
}
