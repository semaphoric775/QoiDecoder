/*
 * Minimal CLI wrapper around the phoboslab reference qoi.h decoder.
 * Usage: qoi_dec_ref <channels>
 * Reads QOI bytes from stdin, writes raw RGBA/RGB pixels to stdout.
 */

#define QOI_IMPLEMENTATION
#include "qoi.h"

#include <stdio.h>
#include <stdlib.h>

int main(int argc, char *argv[]) {
    if (argc != 2) {
        fprintf(stderr, "usage: qoi_dec_ref <channels>\n");
        return 1;
    }

    int channels = atoi(argv[1]);

    /* Read all of stdin into a buffer */
    size_t cap = 65536, len = 0;
    unsigned char *buf = malloc(cap);
    if (!buf) { perror("malloc"); return 1; }

    size_t n;
    while ((n = fread(buf + len, 1, cap - len, stdin)) > 0) {
        len += n;
        if (len == cap) {
            cap *= 2;
            unsigned char *tmp = realloc(buf, cap);
            if (!tmp) { perror("realloc"); free(buf); return 1; }
            buf = tmp;
        }
    }

    qoi_desc desc;
    void *pixels = qoi_decode(buf, (int)len, &desc, channels);
    free(buf);
    if (!pixels) { fprintf(stderr, "qoi_decode failed\n"); return 1; }

    size_t out_n = (size_t)desc.width * desc.height * channels;
    fwrite(pixels, 1, out_n, stdout);
    free(pixels);
    return 0;
}
