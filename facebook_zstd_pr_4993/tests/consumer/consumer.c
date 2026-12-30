#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <zstd.h>
#include <zdict.h>
#include <zstd_errors.h>

int main(void)
{
    char src[4096];
    size_t i, bound, c, d;
    char* comp; char* back;
    for (i = 0; i < sizeof(src); i++) src[i] = (char)("zstd package consumer"[i % 21]);
    bound = ZSTD_compressBound(sizeof(src));
    comp = (char*)malloc(bound); back = (char*)malloc(sizeof(src));
    if (!comp || !back) return 2;
    c = ZSTD_compress(comp, bound, src, sizeof(src), 3);
    if (ZSTD_isError(c)) return 3;
    d = ZSTD_decompress(back, sizeof(src), comp, c);
    if (ZSTD_isError(d) || d != sizeof(src) || memcmp(src, back, d)) return 4;
    printf("zstd %u roundtrip ok, dict-api id %u, error-api %d\n",
           ZSTD_versionNumber(), ZDICT_getDictID(NULL, 0), (int)ZSTD_getErrorCode(ZSTD_decompress(back, 1, "", 0)) != 0);
    free(comp); free(back);
    return 0;
}
