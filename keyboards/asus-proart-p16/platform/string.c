// The three libc routines QMK's matrix path needs, so nothing links newlib or
// libgloss. platform.mk builds with -fno-tree-loop-distribute-patterns so GCC
// cannot turn these loops back into calls to themselves.
#include <stddef.h>

void *memcpy(void *restrict dst, const void *restrict src, size_t n) {
    unsigned char       *d = dst;
    const unsigned char *s = src;
    while (n--) {
        *d++ = *s++;
    }
    return dst;
}

void *memset(void *dst, int c, size_t n) {
    unsigned char *d = dst;
    while (n--) {
        *d++ = (unsigned char)c;
    }
    return dst;
}

int memcmp(const void *a, const void *b, size_t n) {
    const unsigned char *x = a;
    const unsigned char *y = b;
    for (; n; n--, x++, y++) {
        if (*x != *y) {
            return *x - *y;
        }
    }
    return 0;
}
