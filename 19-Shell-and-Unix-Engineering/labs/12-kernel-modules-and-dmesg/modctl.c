/* modctl: call the module system calls and print the errno name, to show what an unprivileged
 * caller gets. Usage: modctl delete NAME | modctl finit
 * glibc has no wrappers for these calls, so this uses syscall(2) (see init_module(2)). */
#include <stdio.h>
#include <string.h>

#ifdef __linux__
#include <errno.h>
#include <sys/syscall.h>
#include <unistd.h>

static const char *errname(int e)
{
	switch (e) {
	case 0: return "OK";
	case EPERM: return "EPERM";
	case ENOENT: return "ENOENT";
	case EBADF: return "EBADF";
	case ENOEXEC: return "ENOEXEC";
	case EINVAL: return "EINVAL";
	default: return "OTHER";
	}
}

int main(int argc, char **argv)
{
	long r;

	if (argc == 3 && strcmp(argv[1], "delete") == 0) {
		errno = 0;
		r = syscall(SYS_delete_module, argv[2], 0);
	} else if (argc == 2 && strcmp(argv[1], "finit") == 0) {
		errno = 0;
		r = syscall(SYS_finit_module, -1, "", 0);
	} else {
		fputs("usage: modctl delete NAME | finit\n", stderr);
		return 2;
	}
	printf("ret=%ld errno=%s\n", r, errname(r < 0 ? errno : 0));
	return 0;
}
#else
int main(void)
{
	puts("platform=not-linux");
	return 0;
}
#endif
