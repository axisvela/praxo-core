#include "praxo.h"
#include "praxo_core.h"

#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static void test_truncated_escape(void) {
    assert(px_parse(NULL, NULL) == NULL);

    PxArena arena;
    px_arena_init(&arena);
    assert(px_parse(&arena, "\"\\u") == NULL);
    assert(px_parse(&arena, "\"\\u1") == NULL);
    assert(px_parse(&arena, "\"\\u12") == NULL);
    assert(px_parse(&arena, "\"\\u123") == NULL);
    assert(px_parse(&arena, "\"\\u12") == NULL);
    assert(px_parse(&arena, "\"\\u12G4\"") == NULL);
    assert(px_parse(&arena, "\"\\") == NULL);
    assert(px_parse(&arena, "\"abc") == NULL);
    px_arena_free(&arena);
}

static void test_control_and_trailing(void) {
    PxArena arena;
    px_arena_init(&arena);
    assert(px_parse(&arena, "\"a\nb\"") == NULL);
    assert(px_parse(&arena, "{}x") == NULL);
    assert(px_parse(&arena, "[]x") == NULL);
    px_arena_free(&arena);
}

static void test_unicode(void) {
    PxArena arena;
    px_arena_init(&arena);
    PxValue *value = px_parse(&arena, "\"\\u4f60\\u597d\"");
    assert(value != NULL && value->type == PX_STR);
    assert(strcmp(value->as.string, "\xe4\xbd\xa0\xe5\xa5\xbd") == 0);

    PxValue *pair = px_parse(&arena, "\"\\ud83d\\ude00\"");
    assert(pair != NULL && pair->type == PX_STR);
    assert(strcmp(pair->as.string, "\xf0\x9f\x98\x80") == 0);

    PxValue *lone = px_parse(&arena, "\"\\ud83d\"");
    assert(lone != NULL && lone->type == PX_STR);
    assert(strcmp(lone->as.string, "\xef\xbf\xbd") == 0);

    PxValue *raw = px_parse(&arena, "\"你好\"");
    assert(raw != NULL && strcmp(raw->as.string, "\xe4\xbd\xa0\xe5\xa5\xbd") == 0);
    px_arena_free(&arena);
}

static void test_depth_limit(void) {
    PxArena arena;
    px_arena_init(&arena);
    char *deep = (char *)malloc(1024);
    assert(deep != NULL);
    size_t depth = 400;
    for (size_t index = 0; index < depth; index++) {
        deep[index] = '[';
    }
    for (size_t index = 0; index < depth; index++) {
        deep[depth + index] = ']';
    }
    deep[depth * 2] = '\0';
    assert(px_parse(&arena, deep) == NULL);
    free(deep);
    px_arena_free(&arena);
}

static void test_many_small_values(void) {
    PxArena arena;
    px_arena_init(&arena);
    const size_t count = 10000;
    char *text = (char *)malloc(count * 3 + 2);
    assert(text != NULL);
    size_t cursor = 0;
    text[cursor++] = '[';
    for (size_t index = 0; index < count; index++) {
        text[cursor++] = '"';
        text[cursor++] = '"';
        text[cursor++] = ',';
    }
    text[cursor - 1] = ']';
    text[cursor] = '\0';
    PxValue *value = px_parse(&arena, text);
    assert(value != NULL && value->type == PX_ARR);
    assert(value->as.array.len == count);
    for (size_t index = 0; index < count; index++) {
        assert(value->as.array.items[index]->type == PX_STR);
        assert(value->as.array.items[index]->as.string[0] == '\0');
    }
    free(text);
    px_arena_free(&arena);
}

static void test_growth_and_ordering(void) {
    PxArena arena;
    px_arena_init(&arena);
    PxValue *value = px_parse(
        &arena,
        "[0,1,2,3,4,5,6,7,8,9,{\"a\":1,\"b\":2,\"c\":3,\"d\":4,\"e\":5}]");
    assert(value != NULL && value->type == PX_ARR);
    assert(value->as.array.len == 11);
    for (size_t index = 0; index < 10; index++) {
        assert(value->as.array.items[index]->type == PX_NUM);
        assert(value->as.array.items[index]->as.number == (double)index);
    }
    PxValue *object = value->as.array.items[10];
    assert(object != NULL && object->type == PX_OBJ);
    assert(object->as.object.len == 5);
    assert(px_get_num(object, "a", -1) == 1);
    assert(px_get_num(object, "e", -1) == 5);
    px_arena_free(&arena);
}

static void test_external_storage(void) {
    PxArena arena;
    px_arena_init(&arena);

    // Caller-owned storage with canaries on both sides. The pre-fix header
    // scheme read the word before items/pairs as a capacity and could write
    // past the caller's one-slot buffer.
    typedef struct {
        size_t before;
        PxValue *slot;
        size_t after;
    } ArrayGuard;
    ArrayGuard *array_guard = (ArrayGuard *)calloc(1, sizeof(ArrayGuard));
    assert(array_guard != NULL);
    array_guard->before = 1000;
    array_guard->slot = px_num(&arena, 1);
    array_guard->after = (size_t)0xDEADBEEF;

    PxValue *array = px_arr(&arena);
    array->as.array.items = &array_guard->slot;
    array->as.array.len = 1;
    px_arr_push(&arena, array, px_num(&arena, 2));
    assert(array_guard->after == (size_t)0xDEADBEEF);
    assert(array->as.array.len == 2);
    assert(array->as.array.items[0]->as.number == 1);
    assert(array->as.array.items[1]->as.number == 2);
    free(array_guard);

    typedef struct {
        size_t before;
        PxPair pair;
        size_t after;
    } PairGuard;
    PairGuard *pair_guard = (PairGuard *)calloc(1, sizeof(PairGuard));
    assert(pair_guard != NULL);
    pair_guard->before = 1000;
    pair_guard->pair.key = "a";
    pair_guard->pair.value = px_num(&arena, 1);
    pair_guard->after = (size_t)0xDEADBEEF;

    PxValue *object = px_obj(&arena);
    object->as.object.pairs = &pair_guard->pair;
    object->as.object.len = 1;
    px_obj_set(&arena, object, "b", px_num(&arena, 2));
    assert(pair_guard->after == (size_t)0xDEADBEEF);
    assert(object->as.object.len == 2);
    assert(px_get_num(object, "a", -1) == 1);
    assert(px_get_num(object, "b", -1) == 2);
    free(pair_guard);

    // A parsed array uses the private growth path; a later public push must
    // still copy correctly without reading the private header.
    PxValue *parsed = px_parse(&arena, "[1,2]");
    assert(parsed != NULL && parsed->as.array.len == 2);
    px_arr_push(&arena, parsed, px_num(&arena, 3));
    assert(parsed->as.array.len == 3);
    assert(parsed->as.array.items[2]->as.number == 3);

    px_arena_free(&arena);
}

static void test_work_budget(void) {
    PxArena arena;
    px_arena_init(&arena);
    const size_t count = 5000;
    size_t cap = count * 16 + 3;
    char *text = (char *)malloc(cap);
    assert(text != NULL);
    size_t cursor = 0;
    text[cursor++] = '{';
    for (size_t index = 0; index < count; index++) {
        int written = snprintf(text + cursor, cap - cursor, "\"k%zu\":0%s",
                               index, index + 1 < count ? "," : "");
        assert(written > 0);
        cursor += (size_t)written;
    }
    text[cursor++] = '}';
    text[cursor] = '\0';
    assert(px_parse(&arena, text) == NULL);
    free(text);
    px_arena_free(&arena);
}

static void test_duplicate_key_and_stringify(void) {
    PxArena arena;
    px_arena_init(&arena);
    PxValue *value = px_parse(&arena, "{\"a\":1,\"a\":2}");
    assert(value != NULL && value->type == PX_OBJ);
    assert(value->as.object.len == 1);
    assert(px_get_num(value, "a", -1) == 2);
    char *text = px_stringify(&arena, value);
    assert(text != NULL && strcmp(text, "{\"a\":2}") == 0);
    px_arena_free(&arena);
}

static void test_strict_numbers_and_nul(void) {
    PxArena arena;
    px_arena_init(&arena);
    assert(px_parse(&arena, "NaN") == NULL);
    assert(px_parse(&arena, "Infinity") == NULL);
    assert(px_parse(&arena, "-Infinity") == NULL);
    assert(px_parse(&arena, "01") == NULL);
    assert(px_parse(&arena, "+1") == NULL);
    assert(px_parse(&arena, "1.") == NULL);
    assert(px_parse(&arena, ".5") == NULL);
    assert(px_parse(&arena, "1e") == NULL);
    assert(px_parse(&arena, "1e999") == NULL);
    PxValue *valid = px_parse(&arena, "1.5e3");
    assert(valid != NULL && valid->type == PX_NUM
        && valid->as.number == 1500.0);
    assert(px_parse(&arena, "\"a\\u0000b\"") == NULL);
    assert(px_parse(&arena, "{\"a\\u0000b\":1}") == NULL);
    px_arena_free(&arena);
}

static void test_object_key_escaping(void) {
    PxArena arena;
    px_arena_init(&arena);
    PxValue *value = px_parse(&arena, "{\"a\\\"b\":1}");
    assert(value != NULL && value->type == PX_OBJ
        && value->as.object.len == 1);
    char *text = px_stringify(&arena, value);
    assert(text != NULL && strcmp(text, "{\"a\\\"b\":1}") == 0);
    PxValue *roundtrip = px_parse(&arena, text);
    assert(roundtrip != NULL && roundtrip->type == PX_OBJ
        && roundtrip->as.object.len == 1);
    assert(px_get_num(roundtrip, "a\"b", -1) == 1);
    px_arena_free(&arena);
}

static void test_pii_redaction_growth(void) {
    PxArena arena;
    px_arena_init(&arena);
    const size_t count = 1000;
    const size_t size = count * 7;
    const char pattern[7] = {'a', '@', 'b', '.', 'c', 'c', ' '};
    char *input = (char *)malloc(size + 1);
    assert(input != NULL);
    for (size_t index = 0; index < count; index++) {
        memcpy(input + index * 7, pattern, 7);
    }
    input[size] = '\0';
    char *redacted = px_pii_redact(&arena, input);
    assert(redacted != NULL);
    assert(strlen(redacted) >= count * 16);
    assert(strstr(redacted, "[REDACTED:email]") != NULL);
    free(input);
    px_arena_free(&arena);
}

static void test_arena_overflow(void) {
    PxArena arena;
    px_arena_init(&arena);
    assert(px_arena_alloc(&arena, SIZE_MAX) == NULL);
    assert(px_arena_alloc(&arena, SIZE_MAX - 31) == NULL);
    assert(px_arena_alloc(NULL, 1) == NULL);
    px_arena_free(&arena);
}

int main(void) {
    test_truncated_escape();
    test_control_and_trailing();
    test_unicode();
    test_depth_limit();
    test_many_small_values();
    test_growth_and_ordering();
    test_external_storage();
    test_work_budget();
    test_duplicate_key_and_stringify();
    test_strict_numbers_and_nul();
    test_object_key_escaping();
    test_pii_redaction_growth();
    test_arena_overflow();
    printf("C JSON bounds tests passed\n");
    return 0;
}
