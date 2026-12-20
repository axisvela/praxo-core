#ifndef PX_PATTERN_H
#define PX_PATTERN_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct PxPatternRange {
    uint32_t low;
    uint32_t high;
    struct PxPatternRange *next;
} PxPatternRange;

typedef struct {
    bool negated;
    bool dot;
    PxPatternRange *ranges;
} PxPatternMatcher;

typedef enum {
    PX_PATTERN_EMPTY,
    PX_PATTERN_CHAR,
    PX_PATTERN_START,
    PX_PATTERN_END,
    PX_PATTERN_BOUNDARY,
    PX_PATTERN_CONCAT,
    PX_PATTERN_ALTERNATION,
    PX_PATTERN_REPEAT
} PxPatternKind;

typedef struct PxPatternNode PxPatternNode;
typedef struct PxPatternChild {
    PxPatternNode *node;
    struct PxPatternChild *next;
} PxPatternChild;

struct PxPatternNode {
    PxPatternKind kind;
    int id;
    PxPatternMatcher matcher;
    bool negate_boundary;
    PxPatternChild *children;
    size_t child_count;
    PxPatternNode *child;
    size_t min_repeat;
    bool unbounded;
    size_t max_repeat;
};

typedef struct PxPatternBlock {
    struct PxPatternBlock *next;
    size_t used;
    unsigned char data[4096];
} PxPatternBlock;

typedef struct {
    PxPatternBlock *blocks;
} PxPatternArena;

typedef struct PxPattern {
    PxPatternArena arena;
    PxPatternNode *root;
} PxPattern;

void *px_pattern_arena_alloc(PxPatternArena *arena, size_t size);
PxPattern *px_pattern_compile(const char *pattern);
void px_pattern_free(PxPattern *pattern);
bool px_pattern_search(const PxPattern *pattern, const char *text);
bool px_pattern_match(const char *pattern, const char *text);

#endif
