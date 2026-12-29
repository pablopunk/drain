// Stands in for the desktop programs drain runs: `curl`, `secret-tool` and `xdg-open` are links to
// this in the app's files. It hands its arguments and stdin to MainActivity's `Programs` over an
// abstract socket (which checks the caller's uid), and prints what comes back.
//   request: u32 count, then each argument and last stdin as u32 length + bytes (big endian)
//   reply:   u8 exit status, then stdout until the end
#include <android/log.h>
#include <arpa/inet.h>
#include <errno.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

static void put(int fd, const void *p, size_t n) {
    while (n) {
        ssize_t w = write(fd, p, n);
        if (w <= 0) _exit(125);
        p = (const char *)p + w;
        n -= (size_t)w;
    }
}

static void put_field(int fd, const void *p, size_t n) {
    uint32_t len = htonl((uint32_t)n);
    put(fd, &len, 4);
    put(fd, p, n);
}

int main(int argc, char **argv) {
    static const char name[] = "com.pablopunk.drain.programs";
    size_t cap = 4096, len = 0;
    char *in = malloc(cap);
    // xdg-open is started with no input to give.
    if (in && !strstr(argv[0], "xdg-open")) {
        ssize_t n;
        while ((n = read(0, in + len, cap - len)) > 0) {
            len += (size_t)n;
            if (len == cap && !(in = realloc(in, cap *= 2))) return 125;
        }
    }
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    struct sockaddr_un at = {.sun_family = AF_UNIX};
    memcpy(at.sun_path + 1, name, sizeof name - 1);
    if (fd < 0 || connect(fd, (struct sockaddr *)&at, offsetof(struct sockaddr_un, sun_path) + sizeof name)) {
        __android_log_print(ANDROID_LOG_ERROR, "drain", "shim: connect failed, errno %d", errno);
        return 125;
    }
    uint32_t count = htonl((uint32_t)argc);
    put(fd, &count, 4);
    for (int i = 0; i < argc; i++) put_field(fd, argv[i], strlen(argv[i]));
    put_field(fd, in, len);
    unsigned char status;
    if (read(fd, &status, 1) != 1) return 125;
    char chunk[16384];
    for (ssize_t n; (n = read(fd, chunk, sizeof chunk)) > 0;) put(1, chunk, (size_t)n);
    return status;
}
