#include "pattern.h"

#include <stdlib.h>
#include <string.h>

void *px_pattern_arena_alloc(PxPatternArena *arena, size_t size) {
    size = (size + sizeof(void *) - 1) & ~(sizeof(void *) - 1);
    if (size == 0) size = sizeof(void *);
    PxPatternBlock *block = arena->blocks;
    if (block == NULL || block->used + size > sizeof(block->data)) {
        block = calloc(1, sizeof(PxPatternBlock));
        if (block == NULL) return NULL;
        block->next = arena->blocks;
        arena->blocks = block;
    }
    void *result = block->data + block->used;
    block->used += size;
    memset(result, 0, size);
    return result;
}

typedef struct {
    bool bits[256];
    bool non_ascii;
} CCharSet;

typedef struct {
    CCharSet charset;
    CCharSet first;
    bool nullable;
    bool has_variable;
    bool inner_overlap;
    bool ambiguous;
    bool has_active;
    CCharSet active;
    int overlap_count;
    bool group;
} CAtomInfo;

typedef struct {
    CCharSet first;
    CCharSet branch_first;
    CCharSet all_chars;
    bool nullable;
    bool any_nullable;
    bool has_alternation;
    bool ambiguous;
    bool has_variable;
    bool inner_overlap;
    CCharSet active;
    int overlap_count;
} CGroupState;

typedef struct {
    PxPatternChild *current_head;
    PxPatternChild *current_tail;
    size_t current_count;
    PxPatternChild *branches_head;
    PxPatternChild *branches_tail;
    size_t branch_count;
    CGroupState gs;
} CFrame;

typedef struct {
    PxPatternArena *arena;
    uint32_t *chars;
    size_t length;
    size_t index;
    CFrame stack[32];
    int depth;
    bool valid;
    bool has_last;
    PxPatternNode *last_node;
    CAtomInfo last_info;
    int next_id;
} CParser;

typedef struct {
    size_t next;
    CCharSet charset;
    PxPatternMatcher matcher;
    bool has_single;
    uint32_t single;
    bool boundary;
} CTranslation;

static CCharSet cs_empty(void) {
    CCharSet set;
    memset(&set, 0, sizeof(set));
    return set;
}

static CCharSet cs_single(uint32_t code) {
    CCharSet set = cs_empty();
    if (code < 256) set.bits[code] = true;
    else set.non_ascii = true;
    return set;
}

static CCharSet cs_predicate(const char *chars, bool negated) {
    CCharSet set = cs_empty();
    for (const char *cursor = chars; *cursor != '\0'; cursor++) {
        set.bits[(unsigned char)*cursor] = true;
    }
    if (negated) {
        for (int i = 0; i < 256; i++) set.bits[i] = !set.bits[i];
    }
    set.non_ascii = negated;
    return set;
}

static CCharSet cs_dot(void) {
    CCharSet set = cs_empty();
    for (int i = 0; i < 256; i++) set.bits[i] = i != 10;
    set.non_ascii = true;
    return set;
}

static CCharSet cs_union(CCharSet left, CCharSet right) {
    CCharSet out = cs_empty();
    for (int i = 0; i < 256; i++) out.bits[i] = left.bits[i] || right.bits[i];
    out.non_ascii = left.non_ascii || right.non_ascii;
    return out;
}

static bool cs_overlaps(CCharSet left, CCharSet right) {
    if (left.non_ascii && right.non_ascii) return true;
    for (int i = 0; i < 256; i++) {
        if (left.bits[i] && right.bits[i]) return true;
    }
    return false;
}

static CCharSet cs_add_range(CCharSet set, uint32_t low, uint32_t high,
        bool *ok) {
    if (high < low) {
        *ok = false;
        return set;
    }
    if (low < 256) {
        uint32_t finish = high < 255 ? high : 255;
        for (uint32_t code = low; code <= finish; code++) set.bits[code] = true;
    }
    if (high >= 256) set.non_ascii = true;
    return set;
}

static CCharSet cs_negate(CCharSet set) {
    CCharSet out = cs_empty();
    for (int i = 0; i < 256; i++) out.bits[i] = !set.bits[i];
    out.non_ascii = true;
    return out;
}

static void matcher_add_range(PxPatternArena *arena, PxPatternMatcher *matcher,
        uint32_t low, uint32_t high) {
    PxPatternRange *range = px_pattern_arena_alloc(arena, sizeof(*range));
    if (range == NULL) return;
    range->low = low;
    range->high = high;
    range->next = matcher->ranges;
    matcher->ranges = range;
}

static PxPatternMatcher matcher_single(PxPatternArena *arena, uint32_t cp) {
    PxPatternMatcher matcher;
    memset(&matcher, 0, sizeof(matcher));
    matcher_add_range(arena, &matcher, cp, cp);
    return matcher;
}

static CAtomInfo atom_new(CCharSet charset) {
    CAtomInfo atom;
    memset(&atom, 0, sizeof(atom));
    atom.charset = charset;
    atom.first = charset;
    return atom;
}

static void group_new(CGroupState *state) {
    memset(state, 0, sizeof(*state));
    state->first = cs_empty();
    state->branch_first = cs_empty();
    state->all_chars = cs_empty();
    state->nullable = true;
    state->active = cs_empty();
}

static void group_note_branch_first(CGroupState *state, CCharSet chars) {
    if (!state->nullable) return;
    if (state->has_alternation && cs_overlaps(state->first, chars)) {
        state->ambiguous = true;
    }
    state->branch_first = cs_union(state->branch_first, chars);
}

static void group_end_branch(CGroupState *state) {
    if (state->nullable) state->any_nullable = true;
    state->first = cs_union(state->first, state->branch_first);
}

static bool group_add_unquantified(CGroupState *state, CAtomInfo atom) {
    group_note_branch_first(state, atom.first);
    state->all_chars = cs_union(state->all_chars, atom.charset);
    state->has_variable = state->has_variable || atom.has_variable;
    if (atom.has_active) {
        if (!atom.nullable && !cs_overlaps(state->active, atom.first)) {
            state->active = atom.active;
            state->overlap_count = atom.overlap_count;
        } else if (cs_overlaps(state->active, atom.active)) {
            state->active = cs_union(state->active, atom.active);
            if (atom.overlap_count > state->overlap_count) {
                state->overlap_count = atom.overlap_count;
            }
        } else {
            state->active = atom.active;
            state->overlap_count = atom.overlap_count;
        }
        if (state->overlap_count > 3) return false;
    }
    state->nullable = atom.nullable;
    return true;
}

static bool group_add_variable(CGroupState *state, CAtomInfo atom) {
    if (atom.group) {
        if (atom.nullable) return false;
        if (atom.has_variable && atom.inner_overlap) return false;
        if (atom.ambiguous) return false;
    }
    CCharSet chars = atom.group && atom.has_variable ? atom.first : atom.charset;
    group_note_branch_first(state, chars);
    state->all_chars = cs_union(state->all_chars, atom.charset);
    state->has_variable = true;
    if (cs_overlaps(state->branch_first, chars)) state->inner_overlap = true;
    if (atom.group && atom.has_variable && !cs_overlaps(state->active, chars)) {
        state->active = cs_empty();
        state->overlap_count = 0;
    }
    if (cs_overlaps(state->active, chars)) {
        state->active = cs_union(state->active, chars);
        state->overlap_count++;
    } else {
        state->active = chars;
        state->overlap_count = 1;
    }
    if (state->overlap_count > 3) return false;
    state->nullable = false;
    return true;
}

static CAtomInfo group_finish(CGroupState *state) {
    group_end_branch(state);
    CAtomInfo atom = atom_new(state->all_chars);
    atom.first = state->first;
    atom.nullable = state->any_nullable;
    atom.has_variable = state->has_variable;
    atom.inner_overlap = state->inner_overlap;
    atom.ambiguous = state->ambiguous;
    atom.has_active = true;
    atom.active = state->active;
    atom.overlap_count = state->overlap_count;
    atom.group = true;
    return atom;
}

static PxPatternNode *make_node(CParser *parser, PxPatternKind kind) {
    PxPatternNode *node = px_pattern_arena_alloc(parser->arena, sizeof(*node));
    if (node == NULL) {
        parser->valid = false;
        return NULL;
    }
    parser->next_id++;
    node->id = parser->next_id;
    node->kind = kind;
    return node;
}

static void append_child(CParser *parser, PxPatternChild **head,
        PxPatternChild **tail, size_t *count, PxPatternNode *node) {
    PxPatternChild *child = px_pattern_arena_alloc(parser->arena, sizeof(*child));
    if (child == NULL) {
        parser->valid = false;
        return;
    }
    child->node = node;
    if (*tail != NULL) (*tail)->next = child;
    else *head = child;
    *tail = child;
    (*count)++;
}

static PxPatternNode *make_sequence(CParser *parser, PxPatternChild *head,
        size_t count) {
    if (count == 0) return make_node(parser, PX_PATTERN_EMPTY);
    if (count == 1) return head->node;
    PxPatternNode *node = make_node(parser, PX_PATTERN_CONCAT);
    if (node != NULL) {
        node->children = head;
        node->child_count = count;
    }
    return node;
}

static void flush_atom(CParser *parser) {
    if (!parser->has_last) return;
    CFrame *frame = &parser->stack[parser->depth - 1];
    if (!group_add_unquantified(&frame->gs, parser->last_info)) {
        parser->valid = false;
    }
    append_child(parser, &frame->current_head, &frame->current_tail,
        &frame->current_count, parser->last_node);
    parser->has_last = false;
    parser->last_node = NULL;
}

static bool is_ascii_digit(uint32_t cp) { return cp >= '0' && cp <= '9'; }

static bool is_escape_alnum(uint32_t cp) {
    if (cp < 128) {
        return is_ascii_digit(cp) || (cp >= 'A' && cp <= 'Z')
            || (cp >= 'a' && cp <= 'z');
    }
    return (cp >= 0x00C0 && cp <= 0x02FF) || (cp >= 0x0370 && cp <= 0x1FFF)
        || (cp >= 0x2C00 && cp <= 0x2FFF) || (cp >= 0x3040 && cp <= 0x30FF)
        || (cp >= 0x3400 && cp <= 0x9FFF) || (cp >= 0xAC00 && cp <= 0xD7AF)
        || (cp >= 0xF900 && cp <= 0xFAFF) || (cp >= 0x20000 && cp <= 0x2FA1F);
}

static int hex_value(uint32_t cp) {
    if (cp >= '0' && cp <= '9') return (int)(cp - '0');
    if (cp >= 'a' && cp <= 'f') return (int)(cp - 'a' + 10);
    if (cp >= 'A' && cp <= 'F') return (int)(cp - 'A' + 10);
    return -1;
}

static CTranslation translate_escape(CParser *parser, size_t start,
        bool in_class) {
    CTranslation out;
    memset(&out, 0, sizeof(out));
    if (start + 1 >= parser->length) {
        parser->valid = false;
        return out;
    }
    uint32_t next = parser->chars[start + 1];
    out.next = start + 2;
    if (next == 'd' || next == 'D') {
        if (next == 'D' && in_class) {
            parser->valid = false;
            return out;
        }
        bool negated = next == 'D';
        out.charset = cs_predicate("0123456789", negated);
        out.matcher.negated = negated;
        matcher_add_range(parser->arena, &out.matcher, '0', '9');
        return out;
    }
    if (next == 'w' || next == 'W') {
        if (next == 'W' && in_class) {
            parser->valid = false;
            return out;
        }
        const char *word =
            "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_";
        bool negated = next == 'W';
        out.charset = cs_predicate(word, negated);
        out.matcher.negated = negated;
        matcher_add_range(parser->arena, &out.matcher, '0', '9');
        matcher_add_range(parser->arena, &out.matcher, 'A', 'Z');
        matcher_add_range(parser->arena, &out.matcher, '_', '_');
        matcher_add_range(parser->arena, &out.matcher, 'a', 'z');
        return out;
    }
    if (next == 's' || next == 'S') {
        if (next == 'S' && in_class) {
            parser->valid = false;
            return out;
        }
        bool negated = next == 'S';
        out.charset = cs_predicate(" \t\n\f\r", negated);
        out.matcher.negated = negated;
        matcher_add_range(parser->arena, &out.matcher, ' ', ' ');
        matcher_add_range(parser->arena, &out.matcher, '\t', '\t');
        matcher_add_range(parser->arena, &out.matcher, '\n', '\n');
        matcher_add_range(parser->arena, &out.matcher, '\f', '\f');
        matcher_add_range(parser->arena, &out.matcher, '\r', '\r');
        return out;
    }
    if (next == 'b' || next == 'B') {
        if (in_class) {
            parser->valid = false;
            return out;
        }
        out.charset = cs_empty();
        out.boundary = true;
        return out;
    }
    if (next == 'n' || next == 'r' || next == 't' || next == 'f') {
        uint32_t value = next == 'n' ? '\n' : next == 'r' ? '\r'
            : next == 't' ? '\t' : '\f';
        out.charset = cs_single(value);
        out.matcher = matcher_single(parser->arena, value);
        out.has_single = true;
        out.single = value;
        return out;
    }
    if (next == 'x') {
        if (start + 4 > parser->length) {
            parser->valid = false;
            return out;
        }
        int high = hex_value(parser->chars[start + 2]);
        int low = hex_value(parser->chars[start + 3]);
        if (high < 0 || low < 0) {
            parser->valid = false;
            return out;
        }
        uint32_t value = (uint32_t)((high << 4) | low);
        out.next = start + 4;
        out.charset = cs_single(value);
        out.matcher = matcher_single(parser->arena, value);
        out.has_single = true;
        out.single = value;
        return out;
    }
    if (is_escape_alnum(next) || next == '_') {
        parser->valid = false;
        return out;
    }
    out.charset = cs_single(next);
    out.matcher = matcher_single(parser->arena, next);
    out.has_single = true;
    out.single = next;
    return out;
}

static CTranslation translate_class(CParser *parser, size_t start) {
    CTranslation out;
    memset(&out, 0, sizeof(out));
    size_t cursor = start + 1;
    bool negated = cursor < parser->length && parser->chars[cursor] == '^';
    if (negated) cursor++;
    bool content = false;
    CCharSet accumulated = cs_empty();
    PxPatternMatcher matcher;
    memset(&matcher, 0, sizeof(matcher));
    bool has_previous = false;
    CTranslation previous;
    memset(&previous, 0, sizeof(previous));
    while (cursor < parser->length && parser->valid) {
        uint32_t ch = parser->chars[cursor];
        if (ch == ']') {
            if (!content) {
                parser->valid = false;
                return out;
            }
            if (negated) {
                accumulated = cs_negate(accumulated);
                matcher.negated = true;
            }
            out.next = cursor + 1;
            out.charset = accumulated;
            out.matcher = matcher;
            return out;
        }
        if (ch == '-' && has_previous && cursor + 1 < parser->length
                && parser->chars[cursor + 1] != ']') {
            uint32_t high = 0;
            bool has_high = false;
            if (parser->chars[cursor + 1] == '\\') {
                CTranslation escaped =
                    translate_escape(parser, cursor + 1, true);
                if (!parser->valid) return out;
                if (!escaped.has_single) {
                    parser->valid = false;
                    return out;
                }
                high = escaped.single;
                has_high = true;
                cursor = escaped.next;
            } else {
                high = parser->chars[cursor + 1];
                has_high = true;
                cursor += 2;
            }
            if (!has_high || !previous.has_single) {
                parser->valid = false;
                return out;
            }
            uint32_t low = previous.single;
            if (high < low) {
                parser->valid = false;
                return out;
            }
            accumulated = cs_add_range(accumulated, low, high, &parser->valid);
            if (!parser->valid) return out;
            matcher_add_range(parser->arena, &matcher, low, high);
            has_previous = false;
            content = true;
            continue;
        }
        CTranslation atom;
        memset(&atom, 0, sizeof(atom));
        if (ch == '\\') {
            atom = translate_escape(parser, cursor, true);
            if (!parser->valid) return out;
            cursor = atom.next;
        } else if (ch == '[') {
            atom.charset = cs_single('[');
            atom.matcher = matcher_single(parser->arena, '[');
            atom.has_single = true;
            atom.single = '[';
            cursor++;
        } else {
            atom.charset = cs_single(ch);
            atom.matcher = matcher_single(parser->arena, ch);
            atom.has_single = true;
            atom.single = ch;
            cursor++;
        }
        accumulated = cs_union(accumulated, atom.charset);
        for (PxPatternRange *range = atom.matcher.ranges; range != NULL;
                range = range->next) {
            matcher_add_range(parser->arena, &matcher, range->low, range->high);
        }
        previous = atom;
        has_previous = true;
        content = true;
    }
    parser->valid = false;
    return out;
}

static size_t parse_repeat(CParser *parser, size_t start, size_t finish) {
    size_t value = 0;
    for (size_t cursor = start; cursor < finish; cursor++) {
        value = value * 10 + (parser->chars[cursor] - '0');
        if (value > 1000) value = 1001;
    }
    return value;
}

static bool parse_quantifier(CParser *parser, size_t start, size_t *next,
        size_t *minimum, bool *has_maximum, size_t *maximum) {
    size_t cursor = start + 1;
    size_t start_min = cursor;
    while (cursor < parser->length && is_ascii_digit(parser->chars[cursor])) {
        cursor++;
    }
    if (cursor == start_min) return false;
    *minimum = parse_repeat(parser, start_min, cursor);
    *has_maximum = true;
    *maximum = *minimum;
    if (cursor < parser->length && parser->chars[cursor] == ',') {
        cursor++;
        size_t start_max = cursor;
        while (cursor < parser->length && is_ascii_digit(parser->chars[cursor])) {
            cursor++;
        }
        if (cursor > start_max) {
            *maximum = parse_repeat(parser, start_max, cursor);
        } else {
            *has_maximum = false;
            *maximum = 0;
        }
    }
    if (cursor >= parser->length || parser->chars[cursor] != '}') return false;
    if (*minimum > 1000 || (*has_maximum && *maximum > 1000)) return false;
    if (*has_maximum && *maximum < *minimum) return false;
    *next = cursor + 1;
    return true;
}

static bool consume_lazy(CParser *parser, size_t *index) {
    if (*index < parser->length && parser->chars[*index] == '?') {
        (*index)++;
        return true;
    }
    if (*index < parser->length && parser->chars[*index] == '+') return false;
    return true;
}

static bool decode_pattern(const char *text, uint32_t **out, size_t *out_len) {
    size_t raw_length = strlen(text);
    uint32_t *chars = malloc((raw_length + 1) * sizeof(uint32_t));
    if (chars == NULL) return false;
    size_t count = 0;
    size_t index = 0;
    while (index < raw_length) {
        unsigned char lead = (unsigned char)text[index];
        uint32_t cp = 0;
        size_t extra = 0;
        if (lead < 0x80) {
            cp = lead;
        } else if (lead >= 0xC2 && lead <= 0xDF) {
            cp = lead & 0x1F;
            extra = 1;
        } else if (lead >= 0xE0 && lead <= 0xEF) {
            cp = lead & 0x0F;
            extra = 2;
        } else if (lead >= 0xF0 && lead <= 0xF4) {
            cp = lead & 0x07;
            extra = 3;
        } else {
            free(chars);
            return false;
        }
        if (index + extra >= raw_length && extra > 0) {
            free(chars);
            return false;
        }
        for (size_t step = 1; step <= extra; step++) {
            unsigned char byte = (unsigned char)text[index + step];
            if ((byte & 0xC0) != 0x80) {
                free(chars);
                return false;
            }
            cp = (cp << 6) | (byte & 0x3F);
        }
        if ((extra == 2 && cp < 0x800) || (extra == 3 && cp < 0x10000)
                || cp > 0x10FFFF || (cp >= 0xD800 && cp <= 0xDFFF)) {
            free(chars);
            return false;
        }
        chars[count++] = cp;
        index += extra + 1;
    }
    *out = chars;
    *out_len = count;
    return true;
}

PxPattern *px_pattern_compile(const char *pattern) {
    PxPattern *compiled = calloc(1, sizeof(*compiled));
    if (compiled == NULL) return NULL;
    uint32_t *chars = NULL;
    size_t length = 0;
    if (!decode_pattern(pattern, &chars, &length)) {
        free(compiled);
        return NULL;
    }
    CParser parser;
    memset(&parser, 0, sizeof(parser));
    parser.arena = &compiled->arena;
    parser.chars = chars;
    parser.length = length;
    parser.depth = 1;
    parser.valid = true;
    group_new(&parser.stack[0].gs);
    while (parser.index < parser.length && parser.valid) {
        uint32_t cp = parser.chars[parser.index];
        if (cp == '\\') {
            flush_atom(&parser);
            CTranslation escaped =
                translate_escape(&parser, parser.index, false);
            if (!parser.valid) break;
            parser.index = escaped.next;
            PxPatternNode *node = make_node(&parser,
                escaped.boundary ? PX_PATTERN_BOUNDARY : PX_PATTERN_CHAR);
            if (node == NULL) break;
            if (!escaped.boundary) node->matcher = escaped.matcher;
            parser.last_node = node;
            parser.last_info = atom_new(escaped.charset);
            parser.last_info.nullable = escaped.boundary;
            parser.has_last = true;
        } else if (cp == '[') {
            flush_atom(&parser);
            CTranslation translated =
                translate_class(&parser, parser.index);
            if (!parser.valid) break;
            parser.index = translated.next;
            PxPatternNode *node = make_node(&parser, PX_PATTERN_CHAR);
            if (node == NULL) break;
            node->matcher = translated.matcher;
            parser.last_node = node;
            parser.last_info = atom_new(translated.charset);
            parser.has_last = true;
        } else if (cp == '(') {
            flush_atom(&parser);
            if (parser.depth >= 32) {
                parser.valid = false;
                break;
            }
            if (parser.index + 2 < parser.length
                    && parser.chars[parser.index + 1] == '?'
                    && parser.chars[parser.index + 2] == ':') {
                parser.index += 3;
            } else if (parser.index + 1 < parser.length
                    && parser.chars[parser.index + 1] == '?') {
                parser.valid = false;
                break;
            } else {
                parser.index++;
            }
            CFrame *frame = &parser.stack[parser.depth++];
            memset(frame, 0, sizeof(*frame));
            group_new(&frame->gs);
        } else if (cp == ')') {
            if (parser.depth == 1) {
                parser.valid = false;
                break;
            }
            flush_atom(&parser);
            if (!parser.valid) break;
            CFrame *frame = &parser.stack[parser.depth - 1];
            PxPatternNode *current = make_sequence(&parser,
                frame->current_head, frame->current_count);
            append_child(&parser, &frame->branches_head,
                &frame->branches_tail, &frame->branch_count, current);
            if (!parser.valid) break;
            PxPatternNode *node;
            if (frame->branch_count == 1) {
                node = frame->branches_head->node;
            } else {
                node = make_node(&parser, PX_PATTERN_ALTERNATION);
                if (node == NULL) break;
                node->children = frame->branches_head;
                node->child_count = frame->branch_count;
            }
            CAtomInfo info = group_finish(&frame->gs);
            parser.depth--;
            parser.index++;
            parser.last_node = node;
            parser.last_info = info;
            parser.has_last = true;
        } else if (cp == '|') {
            flush_atom(&parser);
            if (!parser.valid) break;
            CFrame *frame = &parser.stack[parser.depth - 1];
            group_end_branch(&frame->gs);
            frame->gs.has_alternation = true;
            if (frame->gs.nullable) frame->gs.ambiguous = true;
            frame->gs.branch_first = cs_empty();
            frame->gs.nullable = true;
            frame->gs.active = cs_empty();
            frame->gs.overlap_count = 0;
            PxPatternNode *branch =
                make_sequence(&parser, frame->current_head, frame->current_count);
            append_child(&parser, &frame->branches_head,
                &frame->branches_tail, &frame->branch_count, branch);
            frame->current_head = NULL;
            frame->current_tail = NULL;
            frame->current_count = 0;
            parser.index++;
        } else if (cp == '*' || cp == '+' || cp == '?') {
            if (!parser.has_last) {
                parser.valid = false;
                break;
            }
            CFrame *frame = &parser.stack[parser.depth - 1];
            size_t minimum = cp == '+' ? 1 : 0;
            bool unbounded = cp != '?';
            size_t maximum = cp == '?' ? 1 : 0;
            parser.index++;
            if (!consume_lazy(&parser, &parser.index)) {
                parser.valid = false;
                break;
            }
            PxPatternNode *node = make_node(&parser, PX_PATTERN_REPEAT);
            if (node == NULL) break;
            node->child = parser.last_node;
            node->min_repeat = minimum;
            node->unbounded = unbounded;
            node->max_repeat = maximum;
            bool ok;
            if (cp == '?') {
                CAtomInfo updated = parser.last_info;
                updated.nullable = true;
                ok = group_add_unquantified(&frame->gs, updated);
            } else {
                ok = group_add_variable(&frame->gs, parser.last_info);
            }
            parser.has_last = false;
            if (!ok) {
                parser.valid = false;
                break;
            }
            append_child(&parser, &frame->current_head,
                &frame->current_tail, &frame->current_count, node);
        } else if (cp == '{') {
            if (!parser.has_last) {
                parser.valid = false;
                break;
            }
            size_t next = 0;
            size_t minimum = 0;
            size_t maximum = 0;
            bool has_maximum = false;
            if (!parse_quantifier(&parser, parser.index, &next,
                    &minimum, &has_maximum, &maximum)) {
                parser.valid = false;
                break;
            }
            parser.index = next;
            if (!consume_lazy(&parser, &parser.index)) {
                parser.valid = false;
                break;
            }
            PxPatternNode *node = make_node(&parser, PX_PATTERN_REPEAT);
            if (node == NULL) break;
            node->child = parser.last_node;
            node->min_repeat = minimum;
            node->unbounded = !has_maximum;
            node->max_repeat = has_maximum ? maximum : 0;
            CFrame *frame = &parser.stack[parser.depth - 1];
            bool ok;
            if (has_maximum && maximum <= 1) {
                CAtomInfo updated = parser.last_info;
                if (minimum == 0) updated.nullable = true;
                ok = group_add_unquantified(&frame->gs, updated);
            } else {
                ok = group_add_variable(&frame->gs, parser.last_info);
            }
            parser.has_last = false;
            if (!ok) {
                parser.valid = false;
                break;
            }
            append_child(&parser, &frame->current_head,
                &frame->current_tail, &frame->current_count, node);
        } else if (cp == '^' || cp == '$') {
            flush_atom(&parser);
            if (!parser.valid) break;
            PxPatternNode *node = make_node(&parser,
                cp == '^' ? PX_PATTERN_START : PX_PATTERN_END);
            if (node == NULL) break;
            CFrame *frame = &parser.stack[parser.depth - 1];
            append_child(&parser, &frame->current_head,
                &frame->current_tail, &frame->current_count, node);
            parser.index++;
        } else if (cp == '.') {
            flush_atom(&parser);
            if (!parser.valid) break;
            PxPatternNode *node = make_node(&parser, PX_PATTERN_CHAR);
            if (node == NULL) break;
            node->matcher.dot = true;
            parser.last_node = node;
            parser.last_info = atom_new(cs_dot());
            parser.has_last = true;
            parser.index++;
        } else if (cp == ']') {
            parser.valid = false;
            break;
        } else {
            flush_atom(&parser);
            if (!parser.valid) break;
            PxPatternNode *node = make_node(&parser, PX_PATTERN_CHAR);
            if (node == NULL) break;
            node->matcher = matcher_single(parser.arena, cp);
            parser.last_node = node;
            parser.last_info = atom_new(cs_single(cp));
            parser.has_last = true;
            parser.index++;
        }
    }
    flush_atom(&parser);
    if (!parser.valid || parser.depth != 1) {
        free(chars);
        px_pattern_free(compiled);
        return NULL;
    }
    CFrame *root = &parser.stack[0];
    PxPatternNode *sequence =
        make_sequence(&parser, root->current_head, root->current_count);
    if (!parser.valid || sequence == NULL) {
        free(chars);
        px_pattern_free(compiled);
        return NULL;
    }
    append_child(&parser, &root->branches_head, &root->branches_tail,
        &root->branch_count, sequence);
    if (root->branch_count == 1) {
        compiled->root = root->branches_head->node;
    } else {
        PxPatternNode *alternation =
            make_node(&parser, PX_PATTERN_ALTERNATION);
        if (alternation == NULL) {
            free(chars);
            px_pattern_free(compiled);
            return NULL;
        }
        alternation->children = root->branches_head;
        alternation->child_count = root->branch_count;
        compiled->root = alternation;
    }
    free(chars);
    return compiled;
}

void px_pattern_free(PxPattern *pattern) {
    if (pattern == NULL) return;
    PxPatternBlock *block = pattern->arena.blocks;
    while (block != NULL) {
        PxPatternBlock *next = block->next;
        free(block);
        block = next;
    }
    free(pattern);
}
