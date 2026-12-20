#include "pattern.h"

#include <stdlib.h>
#include <string.h>

typedef struct {
    size_t *items;
    size_t count;
    size_t capacity;
} PosList;

typedef struct MemoEntry {
    int node_id;
    size_t position;
    PosList list;
    struct MemoEntry *next;
} MemoEntry;

typedef struct {
    MemoEntry **buckets;
    size_t bucket_count;
} MemoTable;

static bool pl_add(PosList *list, size_t value) {
    if (list->count == list->capacity) {
        size_t capacity = list->capacity == 0 ? 8 : list->capacity * 2;
        size_t *items = realloc(list->items, capacity * sizeof(size_t));
        if (items == NULL) return false;
        list->items = items;
        list->capacity = capacity;
    }
    list->items[list->count++] = value;
    return true;
}

static int compare_positions(const void *left, const void *right) {
    size_t a = *(const size_t *)left;
    size_t b = *(const size_t *)right;
    return a < b ? -1 : a > b ? 1 : 0;
}

static void pl_normalize(PosList *list) {
    if (list->count <= 1) return;
    qsort(list->items, list->count, sizeof(size_t), compare_positions);
    size_t write = 1;
    for (size_t read = 1; read < list->count; read++) {
        if (list->items[read] != list->items[write - 1]) {
            list->items[write++] = list->items[read];
        }
    }
    list->count = write;
}

static void pl_merge(PosList *target, const PosList *source) {
    for (size_t i = 0; i < source->count; i++) {
        if (!pl_add(target, source->items[i])) return;
    }
}

static bool pl_equals(const PosList *left, const PosList *right) {
    if (left->count != right->count) return false;
    for (size_t i = 0; i < left->count; i++) {
        if (left->items[i] != right->items[i]) return false;
    }
    return true;
}

static void pl_free(PosList *list) {
    free(list->items);
    list->items = NULL;
    list->count = 0;
    list->capacity = 0;
}

static MemoEntry *memo_lookup(MemoTable *memo, int node_id, size_t position,
        bool *created) {
    size_t key = ((size_t)node_id * 2654435761u) ^ (position * 40503u);
    size_t bucket = key % memo->bucket_count;
    for (MemoEntry *entry = memo->buckets[bucket]; entry != NULL;
            entry = entry->next) {
        if (entry->node_id == node_id && entry->position == position) {
            *created = false;
            return entry;
        }
    }
    MemoEntry *entry = calloc(1, sizeof(*entry));
    if (entry == NULL) return NULL;
    entry->node_id = node_id;
    entry->position = position;
    entry->next = memo->buckets[bucket];
    memo->buckets[bucket] = entry;
    *created = true;
    return entry;
}

static void memo_free(MemoTable *memo) {
    for (size_t bucket = 0; bucket < memo->bucket_count; bucket++) {
        MemoEntry *entry = memo->buckets[bucket];
        while (entry != NULL) {
            MemoEntry *next = entry->next;
            pl_free(&entry->list);
            free(entry);
            entry = next;
        }
    }
    free(memo->buckets);
}

static bool matcher_matches(const PxPatternMatcher *matcher, uint32_t cp) {
    if (matcher->dot) return cp != '\n';
    bool inside = false;
    for (PxPatternRange *range = matcher->ranges; range != NULL;
            range = range->next) {
        if (cp >= range->low && cp <= range->high) {
            inside = true;
            break;
        }
    }
    return matcher->negated ? !inside : inside;
}

static bool is_ascii_word(uint32_t cp) {
    return (cp >= '0' && cp <= '9') || (cp >= 'A' && cp <= 'Z')
        || (cp >= 'a' && cp <= 'z') || cp == '_';
}

static bool compute_node(MemoTable *memo, const uint32_t *text,
        size_t text_length, const PxPatternNode *node, size_t position,
        PosList *out);

static const PosList *match_node(MemoTable *memo, const uint32_t *text,
        size_t text_length, const PxPatternNode *node, size_t position) {
    bool created = false;
    MemoEntry *entry = memo_lookup(memo, node->id, position, &created);
    if (entry == NULL) return NULL;
    if (created) {
        compute_node(memo, text, text_length, node, position, &entry->list);
    }
    return &entry->list;
}

static bool compute_repeat(MemoTable *memo, const uint32_t *text,
        size_t text_length, const PxPatternNode *node, size_t position,
        PosList *out) {
    PosList results;
    memset(&results, 0, sizeof(results));
    PosList current;
    memset(&current, 0, sizeof(current));
    if (!pl_add(&current, position)) return false;
    if (node->min_repeat == 0) {
        if (!pl_add(&results, position)) {
            pl_free(&current);
            return false;
        }
    }
    size_t count = 0;
    bool done = false;
    while (!done) {
        if (!node->unbounded && count >= node->max_repeat) break;
        PosList next;
        memset(&next, 0, sizeof(next));
        for (size_t i = 0; i < current.count; i++) {
            const PosList *child =
                match_node(memo, text, text_length, node->child, current.items[i]);
            if (child != NULL) pl_merge(&next, child);
        }
        pl_normalize(&next);
        if (next.count == 0) {
            pl_free(&next);
            break;
        }
        count++;
        if (count >= node->min_repeat) pl_merge(&results, &next);
        if (!node->unbounded && count >= node->max_repeat) {
            pl_free(&next);
            done = true;
            break;
        }
        if (pl_equals(&next, &current)) {
            if (count < node->min_repeat) pl_merge(&results, &next);
            pl_free(&next);
            break;
        }
        pl_free(&current);
        current = next;
    }
    pl_free(&current);
    pl_normalize(&results);
    *out = results;
    return true;
}

static bool compute_node(MemoTable *memo, const uint32_t *text,
        size_t text_length, const PxPatternNode *node, size_t position,
        PosList *out) {
    memset(out, 0, sizeof(*out));
    switch (node->kind) {
        case PX_PATTERN_EMPTY:
            return pl_add(out, position);
        case PX_PATTERN_CHAR:
            if (position < text_length
                    && matcher_matches(&node->matcher, text[position])) {
                return pl_add(out, position + 1);
            }
            return true;
        case PX_PATTERN_START:
            return position == 0 ? pl_add(out, position) : true;
        case PX_PATTERN_END:
            return position == text_length ? pl_add(out, position) : true;
        case PX_PATTERN_BOUNDARY: {
            bool before = position > 0 && is_ascii_word(text[position - 1]);
            bool after = position < text_length && is_ascii_word(text[position]);
            bool boundary = before != after;
            return boundary != node->negate_boundary
                ? pl_add(out, position) : true;
        }
        case PX_PATTERN_CONCAT: {
            PosList current;
            memset(&current, 0, sizeof(current));
            if (!pl_add(&current, position)) return false;
            for (PxPatternChild *child = node->children; child != NULL;
                    child = child->next) {
                if (current.count == 0) break;
                PosList next;
                memset(&next, 0, sizeof(next));
                for (size_t i = 0; i < current.count; i++) {
                    const PosList *result = match_node(memo, text, text_length,
                        child->node, current.items[i]);
                    if (result != NULL) pl_merge(&next, result);
                }
                pl_normalize(&next);
                pl_free(&current);
                current = next;
            }
            *out = current;
            return true;
        }
        case PX_PATTERN_ALTERNATION:
            for (PxPatternChild *child = node->children; child != NULL;
                    child = child->next) {
                const PosList *result = match_node(memo, text, text_length,
                    child->node, position);
                if (result != NULL) pl_merge(out, result);
            }
            pl_normalize(out);
            return true;
        case PX_PATTERN_REPEAT:
            return compute_repeat(memo, text, text_length, node, position, out);
    }
    return true;
}

static bool decode_text(const char *text, uint32_t **out, size_t *out_len) {
    size_t raw_length = strlen(text);
    uint32_t *chars = malloc((raw_length + 1) * sizeof(uint32_t));
    if (chars == NULL) return false;
    size_t count = 0;
    size_t index = 0;
    while (index < raw_length) {
        unsigned char lead = (unsigned char)text[index];
        if (lead < 0x80) {
            chars[count++] = lead;
            index++;
            continue;
        }
        uint32_t cp = 0;
        size_t extra = 0;
        if (lead >= 0xC2 && lead <= 0xDF) {
            cp = lead & 0x1F;
            extra = 1;
        } else if (lead >= 0xE0 && lead <= 0xEF) {
            cp = lead & 0x0F;
            extra = 2;
        } else if (lead >= 0xF0 && lead <= 0xF4) {
            cp = lead & 0x07;
            extra = 3;
        } else {
            chars[count++] = 0xFFFD;
            index++;
            continue;
        }
        if (index + extra >= raw_length) {
            chars[count++] = 0xFFFD;
            index++;
            continue;
        }
        bool valid = true;
        for (size_t step = 1; step <= extra; step++) {
            unsigned char byte = (unsigned char)text[index + step];
            if ((byte & 0xC0) != 0x80) {
                valid = false;
                break;
            }
            cp = (cp << 6) | (byte & 0x3F);
        }
        if (!valid) {
            chars[count++] = 0xFFFD;
            index++;
            continue;
        }
        chars[count++] = cp;
        index += extra + 1;
    }
    *out = chars;
    *out_len = count;
    return true;
}

bool px_pattern_search(const PxPattern *pattern, const char *text) {
    if (pattern == NULL || pattern->root == NULL) return false;
    uint32_t *codepoints = NULL;
    size_t length = 0;
    if (!decode_text(text, &codepoints, &length)) return false;
    MemoTable memo;
    memo.bucket_count = 1024;
    memo.buckets = calloc(memo.bucket_count, sizeof(MemoEntry *));
    if (memo.buckets == NULL) {
        free(codepoints);
        return false;
    }
    bool matched = false;
    for (size_t start = 0; start <= length && !matched; start++) {
        const PosList *result =
            match_node(&memo, codepoints, length, pattern->root, start);
        if (result != NULL && result->count > 0) matched = true;
    }
    memo_free(&memo);
    free(codepoints);
    return matched;
}

bool px_pattern_match(const char *pattern, const char *text) {
    PxPattern *compiled = px_pattern_compile(pattern);
    if (compiled == NULL) return false;
    bool matched = px_pattern_search(compiled, text);
    px_pattern_free(compiled);
    return matched;
}
