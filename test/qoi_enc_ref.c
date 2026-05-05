/*
 * Minimal CLI wrapper around the phoboslab reference qoi.h encoder.
 * Usage: qoi_enc_ref <width> <height> <channels> <colorspace>
 * Reads raw RGBA pixels from stdin, writes QOI bytes to stdout.
 */

#define QOI_IMPLEMENTATION
#include "qoi.h"

#include <stdio.h>
#include <stdlib.h>

int main(int argc, char *argv[]) {
    if (argc != 5) {
        fprintf(stderr, "usage: qoi_enc_ref <width> <height> <channels> <colorspace>\n");
        return 1;
    }

    int width      = atoi(argv[1]);
    int height     = atoi(argv[2]);
    int channels   = atoi(argv[3]);
    int colorspace = atoi(argv[4]);

    size_t n = (size_t)width * height * channels;
    unsigned char *pixels = malloc(n);
    if (!pixels) { perror("malloc"); return 1; }

    if (fread(pixels, 1, n, stdin) != n) {
        fprintf(stderr, "short read: expected %zu bytes\n", n);
        free(pixels);
        return 1;
    }

    qoi_desc desc = { .width = width, .height = height,
                      .channels = channels, .colorspace = colorspace };
    int out_len;
    void *encoded = qoi_encode(pixels, &desc, &out_len);
    free(pixels);
    if (!encoded) { fprintf(stderr, "qoi_encode failed\n"); return 1; }

    fwrite(encoded, 1, out_len, stdout);
    free(encoded);
    return 0;
}
