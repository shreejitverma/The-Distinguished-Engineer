/* Print sizeof(sun_path) of this platform: the longest ControlPath is that minus one. */
#include <stdio.h>
#include <sys/socket.h>
#include <sys/un.h>

int main(void)
{
  struct sockaddr_un sa;
  printf("%zu\n", sizeof(sa.sun_path));
  return 0;
}
