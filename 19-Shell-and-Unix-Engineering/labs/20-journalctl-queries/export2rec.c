/*
 * export2rec: read the systemd Journal Export Format on stdin and write one escaped line per
 * field, "NAME=VALUE", with a blank line after each entry.
 * Text fields are "NAME=VALUE\n"; a field name with no '=' is followed by a 64-bit little-endian
 * length and that many data bytes (binary-safe form), then "\n".
 * Escapes in output: backslash -> \\, newline -> \n, other control bytes -> \xHH.
 * Exit status: 0 ok, 2 malformed or truncated input or a field over MAX_FIELD.
 */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define MAX_FIELD ((uint64_t)64 * 1024 * 1024)

static int fail(const char *why) {
  fprintf(stderr, "export2rec: %s\n", why);
  return 2;
}

static void put_escaped(const unsigned char *p, size_t n) {
  size_t i;
  for (i = 0; i < n; i++) {
    unsigned char c = p[i];
    if (c == '\\') {
      putchar('\\');
      putchar('\\');
    } else if (c == '\n') {
      putchar('\\');
      putchar('n');
    } else if ((c < 0x20 && c != '\t') || c == 0x7f) {
      printf("\\x%02x", c);
    } else {
      putchar(c);
    }
  }
}

/* Read one line without its newline. Returns 1 on a full line, 0 at clean EOF, -1 if EOF came
 * before the newline, -2 on out of memory. */
static int read_line(unsigned char **buf, size_t *cap, size_t *len) {
  int c;
  *len = 0;
  for (;;) {
    c = getc(stdin);
    if (c == EOF)
      return *len == 0 ? 0 : -1;
    if (c == '\n')
      return 1;
    if (*len + 1 > *cap) {
      size_t ncap = *cap ? *cap * 2 : 256;
      unsigned char *nb = realloc(*buf, ncap);
      if (nb == NULL)
        return -2;
      *buf = nb;
      *cap = ncap;
    }
    (*buf)[(*len)++] = (unsigned char)c;
  }
}

int main(void) {
  unsigned char *line = NULL;
  size_t cap = 0, len = 0;
  int in_entry = 0, rc = 0;

  for (;;) {
    int r = read_line(&line, &cap, &len);
    if (r == 0)
      break;
    if (r == -2) {
      rc = fail("out of memory");
      break;
    }
    if (r < 0) {
      rc = fail("truncated input: no newline at end of a field");
      break;
    }
    if (len == 0) {
      if (in_entry)
        putchar('\n');
      in_entry = 0;
      continue;
    }
    in_entry = 1;
    {
      unsigned char *eq = memchr(line, '=', len);
      if (eq != NULL) {
        size_t klen = (size_t)(eq - line);
        fwrite(line, 1, klen, stdout);
        putchar('=');
        put_escaped(eq + 1, len - klen - 1);
        putchar('\n');
      } else {
        uint64_t size = 0;
        int i;
        unsigned char *data;
        fwrite(line, 1, len, stdout);
        putchar('=');
        for (i = 0; i < 8; i++) {
          int c = getc(stdin);
          if (c == EOF) {
            rc = fail("truncated input: incomplete 8-byte length");
            goto done;
          }
          size |= (uint64_t)c << (8 * i);
        }
        if (size > MAX_FIELD) {
          rc = fail("binary field too large");
          goto done;
        }
        data = malloc(size ? (size_t)size : 1);
        if (data == NULL) {
          rc = fail("out of memory");
          goto done;
        }
        for (i = 0; (uint64_t)i < size; i++) {
          int c = getc(stdin);
          if (c == EOF) {
            free(data);
            rc = fail("truncated input: binary field shorter than its length");
            goto done;
          }
          data[i] = (unsigned char)c;
        }
        if (getc(stdin) != '\n') {
          free(data);
          rc = fail("binary field not followed by a newline");
          goto done;
        }
        put_escaped(data, (size_t)size);
        putchar('\n');
        free(data);
      }
    }
  }
  if (rc == 0 && in_entry)
    putchar('\n');
done:
  free(line);
  if (fflush(stdout) != 0 && rc == 0)
    rc = fail("write error");
  return rc;
}
