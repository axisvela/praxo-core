#include "praxo_config04.h"

#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

int main(void) {
    PxArena arena;
    px_arena_init(&arena);
    const char *cases[] = {
        "{\"a\":1,\"a\":2}",
        "{\"a\":1} trailing",
        "{\"a\":NaN}",
        "{\"a\":1e999}",
        "{\"extensions\":[{\"id\":\"x\",\"config\":{\"v\":-1e999}}]}",
        "[]",
        "{\"a\":\"\\ud800\"}",
    };
    const char *expected[] = {
        "CONFIG_JSON_DUPLICATE_KEY", "CONFIG_JSON_TRAILING",
        "CONFIG_JSON_INVALID", "CONFIG_JSON_INVALID",
        "CONFIG_JSON_INVALID", "CONFIG_JSON_NOT_OBJECT", "CONFIG_JSON_INVALID",
    };
    for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
        PxValue *out = NULL;
        const char *code = NULL;
        bool ok = px_config04_load_document(&arena, cases[i],
            strlen(cases[i]), &out, &code);
        if (ok || code == NULL || strcmp(code, expected[i]) != 0) {
            fprintf(stderr, "parser case %zu: ok=%d code=%s want=%s\n",
                i, ok ? 1 : 0, code == NULL ? "(null)" : code, expected[i]);
        }
        assert(!ok && code != NULL && strcmp(code, expected[i]) == 0);
    }
    char *oversized = malloc(PRAXO_CONFIG04_MAX_INPUT_BYTES + 2);
    assert(oversized != NULL);
    oversized[0] = '{';
    memset(oversized + 1, ' ', PRAXO_CONFIG04_MAX_INPUT_BYTES);
    oversized[PRAXO_CONFIG04_MAX_INPUT_BYTES + 1] = '\0';
    PxValue *out = NULL;
    const char *code = NULL;
    assert(!px_config04_load_document(&arena, oversized,
        PRAXO_CONFIG04_MAX_INPUT_BYTES + 1, &out, &code));
    assert(strcmp(code, "CONFIG_JSON_TOO_LARGE") == 0);
    free(oversized);
    px_arena_free(&arena);
    puts("c config04 parser negative controls passed");
    return 0;
}


