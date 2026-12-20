#import "PraxoWire.h"
#import "PraxoJSON.h"

#import <math.h>

typedef struct {
    bool bits[256];
    bool nonAscii;
} PXRPatternCharSet;

typedef struct {
    PXRPatternCharSet charset;
    PXRPatternCharSet first;
    BOOL nullable;
    BOOL hasVariable;
    BOOL innerOverlap;
    BOOL ambiguous;
    BOOL hasActive;
    PXRPatternCharSet active;
    int overlapCount;
    BOOL group;
} PXRPatternAtom;

typedef struct {
    PXRPatternCharSet first;
    PXRPatternCharSet branchFirst;
    PXRPatternCharSet allChars;
    BOOL nullable;
    BOOL anyNullable;
    BOOL hasAlternation;
    BOOL ambiguous;
    BOOL hasVariable;
    BOOL innerOverlap;
    PXRPatternCharSet active;
    int overlapCount;
} PXRPatternGroupState;

typedef struct {
    PXRPatternCharSet charset;
    NSUInteger next;
    BOOL boundary;
    BOOL negateBoundary;
    BOOL hasSingle;
    uint32_t single;
} PXRPatternEscape;

static uint32_t *PXRDecodeCodePoints(NSString *text, NSUInteger *outCount) {
    NSUInteger length = text.length;
    unichar *units = malloc(sizeof(unichar) * (length > 0 ? length : 1));
    [text getCharacters:units range:NSMakeRange(0, length)];
    uint32_t *codepoints = malloc(sizeof(uint32_t) * (length > 0 ? length : 1));
    NSUInteger count = 0;
    for (NSUInteger i = 0; i < length; i++) {
        unichar value = units[i];
        if (value >= 0xD800 && value <= 0xDBFF && i + 1 < length) {
            unichar next = units[i + 1];
            if (next >= 0xDC00 && next <= 0xDFFF) {
                codepoints[count++] = 0x10000 +
                    ((uint32_t)(value - 0xD800) << 10) +
                    (uint32_t)(next - 0xDC00);
                i++;
                continue;
            }
        }
        codepoints[count++] = value;
    }
    free(units);
    *outCount = count;
    return codepoints;
}

static void PXRAppendCodePoint(NSMutableString *out, uint32_t cp) {
    if (cp <= 0xFFFF) {
        unichar value = (unichar)cp;
        [out appendString:[NSString stringWithCharacters:&value length:1]];
        return;
    }
    uint32_t adjusted = cp - 0x10000;
    unichar pair[2] = {
        (unichar)(0xD800 + (adjusted >> 10)),
        (unichar)(0xDC00 + (adjusted & 0x3FF))
    };
    [out appendString:[NSString stringWithCharacters:pair length:2]];
}

static PXRPatternCharSet PXRCharSetEmpty(void) {
    PXRPatternCharSet set;
    memset(&set, 0, sizeof(set));
    return set;
}

static PXRPatternCharSet PXRCharSetSingle(uint32_t cp) {
    PXRPatternCharSet set = PXRCharSetEmpty();
    if (cp < 256) {
        set.bits[cp] = true;
    } else {
        set.nonAscii = true;
    }
    return set;
}

static PXRPatternCharSet PXRCharSetPredicate(const char *chars, BOOL negated) {
    PXRPatternCharSet set = PXRCharSetEmpty();
    for (const char *cursor = chars; *cursor != '\0'; cursor++) {
        set.bits[(unsigned char)*cursor] = true;
    }
    if (negated) {
        for (int i = 0; i < 256; i++) {
            set.bits[i] = !set.bits[i];
        }
        set.nonAscii = true;
    }
    return set;
}

static PXRPatternCharSet PXRCharSetDot(void) {
    PXRPatternCharSet set = PXRCharSetEmpty();
    for (int i = 0; i < 256; i++) {
        set.bits[i] = i != '\n';
    }
    set.nonAscii = true;
    return set;
}

static void PXRCharSetUnion(PXRPatternCharSet *target, PXRPatternCharSet source) {
    for (int i = 0; i < 256; i++) {
        if (source.bits[i]) {
            target->bits[i] = true;
        }
    }
    target->nonAscii = target->nonAscii || source.nonAscii;
}

static BOOL PXRCharSetOverlaps(PXRPatternCharSet left, PXRPatternCharSet right) {
    if (left.nonAscii && right.nonAscii) {
        return YES;
    }
    for (int i = 0; i < 256; i++) {
        if (left.bits[i] && right.bits[i]) {
            return YES;
        }
    }
    return NO;
}

static void PXRCharSetNegate(PXRPatternCharSet *set) {
    for (int i = 0; i < 256; i++) {
        set->bits[i] = !set->bits[i];
    }
    set->nonAscii = true;
}

static void PXRCharSetAddRange(PXRPatternCharSet *set, uint32_t low, uint32_t high) {
    if (low < 256) {
        uint32_t end = high > 255 ? 255 : high;
        for (uint32_t cp = low; cp <= end; cp++) {
            set->bits[cp] = true;
        }
    }
    if (high >= 256) {
        set->nonAscii = true;
    }
}

static BOOL PXRIsAsciiDigit(uint32_t cp) {
    return cp >= '0' && cp <= '9';
}

static BOOL PXRIsEscapeAlphaNumeric(uint32_t cp) {
    if (cp < 128) {
        return (cp >= '0' && cp <= '9') || (cp >= 'A' && cp <= 'Z') ||
               (cp >= 'a' && cp <= 'z');
    }
    return (cp >= 0x00C0 && cp <= 0x02FF) ||
           (cp >= 0x0370 && cp <= 0x1FFF) ||
           (cp >= 0x2C00 && cp <= 0x2FFF) ||
           (cp >= 0x3040 && cp <= 0x30FF) ||
           (cp >= 0x3400 && cp <= 0x9FFF) ||
           (cp >= 0xAC00 && cp <= 0xD7AF) ||
           (cp >= 0xF900 && cp <= 0xFAFF) ||
           (cp >= 0x20000 && cp <= 0x2FA1F);
}

static void PXRGroupInit(PXRPatternGroupState *group) {
    memset(group, 0, sizeof(*group));
    group->nullable = YES;
}

static void PXRGroupNoteBranchFirst(PXRPatternGroupState *group,
                                    PXRPatternCharSet chars) {
    if (!group->nullable) {
        return;
    }
    if (group->hasAlternation &&
        PXRCharSetOverlaps(group->first, chars)) {
        group->ambiguous = YES;
    }
    PXRCharSetUnion(&group->branchFirst, chars);
}

static void PXRGroupEndBranch(PXRPatternGroupState *group) {
    if (group->nullable) {
        group->anyNullable = YES;
    }
    PXRCharSetUnion(&group->first, group->branchFirst);
}

static BOOL PXRGroupAddUnquantified(PXRPatternGroupState *group,
                                    PXRPatternAtom atom) {
    PXRGroupNoteBranchFirst(group, atom.first);
    PXRCharSetUnion(&group->allChars, atom.charset);
    group->hasVariable = group->hasVariable || atom.hasVariable;
    if (atom.hasActive) {
        if (!atom.nullable &&
            !PXRCharSetOverlaps(group->active, atom.first)) {
            group->active = atom.active;
            group->overlapCount = atom.overlapCount;
        } else if (PXRCharSetOverlaps(group->active, atom.active)) {
            PXRCharSetUnion(&group->active, atom.active);
            if (atom.overlapCount > group->overlapCount) {
                group->overlapCount = atom.overlapCount;
            }
        } else {
            group->active = atom.active;
            group->overlapCount = atom.overlapCount;
        }
        if (group->overlapCount > 3) {
            return NO;
        }
    }
    group->nullable = atom.nullable;
    return YES;
}

static BOOL PXRGroupAddVariable(PXRPatternGroupState *group,
                                PXRPatternAtom atom) {
    if (atom.group) {
        if (atom.nullable) {
            return NO;
        }
        if (atom.hasVariable && atom.innerOverlap) {
            return NO;
        }
        if (atom.ambiguous) {
            return NO;
        }
    }
    PXRPatternCharSet chars = atom.group && atom.hasVariable
        ? atom.first : atom.charset;
    PXRGroupNoteBranchFirst(group, chars);
    PXRCharSetUnion(&group->allChars, atom.charset);
    group->hasVariable = YES;
    if (PXRCharSetOverlaps(group->branchFirst, chars)) {
        group->innerOverlap = YES;
    }
    if (atom.group && atom.hasVariable &&
        !PXRCharSetOverlaps(group->active, chars)) {
        group->active = PXRCharSetEmpty();
        group->overlapCount = 0;
    }
    if (PXRCharSetOverlaps(group->active, chars)) {
        PXRCharSetUnion(&group->active, chars);
        group->overlapCount += 1;
    } else {
        group->active = chars;
        group->overlapCount = 1;
    }
    if (group->overlapCount > 3) {
        return NO;
    }
    group->nullable = NO;
    return YES;
}

static PXRPatternAtom PXRGroupFinish(PXRPatternGroupState *group) {
    PXRGroupEndBranch(group);
    PXRPatternAtom atom;
    memset(&atom, 0, sizeof(atom));
    atom.charset = group->allChars;
    atom.first = group->first;
    atom.nullable = group->anyNullable;
    atom.hasVariable = group->hasVariable;
    atom.innerOverlap = group->innerOverlap;
    atom.ambiguous = group->ambiguous;
    atom.hasActive = YES;
    atom.active = group->active;
    atom.overlapCount = group->overlapCount;
    atom.group = YES;
    return atom;
}

static PXRPatternAtom PXRAtomWithCharset(PXRPatternCharSet charset) {
    PXRPatternAtom atom;
    memset(&atom, 0, sizeof(atom));
    atom.charset = charset;
    atom.first = charset;
    return atom;
}

static BOOL PXRFlushAtom(PXRPatternGroupState *group,
                         PXRPatternAtom *last,
                         BOOL *hasLast) {
    if (!*hasLast) {
        return YES;
    }
    PXRPatternAtom atom = *last;
    *hasLast = NO;
    return PXRGroupAddUnquantified(group, atom);
}

static void PXRAppendEscaped(NSMutableString *out,
                             uint32_t cp,
                             const char *punctuation) {
    for (const char *cursor = punctuation; *cursor != '\0'; cursor++) {
        if ((unsigned char)*cursor == cp) {
            [out appendString:@"\\"];
            break;
        }
    }
    PXRAppendCodePoint(out, cp);
}

static BOOL PXRTranslateEscape(const uint32_t *codepoints,
                               NSUInteger count,
                               NSUInteger index,
                               BOOL inClass,
                               NSMutableString *out,
                               PXRPatternEscape *result) {
    if (index + 1 >= count) {
        return NO;
    }
    memset(result, 0, sizeof(*result));
    uint32_t next = codepoints[index + 1];
    result->next = index + 2;
    switch (next) {
        case 'd':
            [out appendString:inClass ? @"0-9" : @"[0-9]"];
            result->charset = PXRCharSetPredicate("0123456789", NO);
            return YES;
        case 'D':
            if (inClass) {
                return NO;
            }
            [out appendString:@"[^0-9]"];
            result->charset = PXRCharSetPredicate("0123456789", YES);
            return YES;
        case 'w':
            [out appendString:inClass ? @"0-9A-Za-z_" : @"[0-9A-Za-z_]"];
            result->charset = PXRCharSetPredicate(
                "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_",
                NO);
            return YES;
        case 'W':
            if (inClass) {
                return NO;
            }
            [out appendString:@"[^0-9A-Za-z_]"];
            result->charset = PXRCharSetPredicate(
                "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_",
                YES);
            return YES;
        case 's':
            [out appendString:inClass ? @" \\t\\n\\f\\r" : @"[ \\t\\n\\f\\r]"];
            result->charset = PXRCharSetPredicate(" \t\n\f\r", NO);
            return YES;
        case 'S':
            if (inClass) {
                return NO;
            }
            [out appendString:@"[^ \\t\\n\\f\\r]"];
            result->charset = PXRCharSetPredicate(" \t\n\f\r", YES);
            return YES;
        case 'b':
        case 'B':
            if (inClass) {
                return NO;
            }
            [out appendString:next == 'b'
                ? @"(?:(?<![0-9A-Za-z_])(?=[0-9A-Za-z_])|(?<=[0-9A-Za-z_])(?![0-9A-Za-z_]))"
                : @"(?:(?<![0-9A-Za-z_])(?![0-9A-Za-z_])|(?<=[0-9A-Za-z_])(?=[0-9A-Za-z_]))"];
            result->charset = PXRCharSetEmpty();
            result->boundary = YES;
            result->negateBoundary = next == 'B';
            return YES;
        case 'n':
            [out appendString:@"\\n"];
            result->charset = PXRCharSetSingle('\n');
            result->hasSingle = YES;
            result->single = '\n';
            return YES;
        case 'r':
            [out appendString:@"\\r"];
            result->charset = PXRCharSetSingle('\r');
            result->hasSingle = YES;
            result->single = '\r';
            return YES;
        case 't':
            [out appendString:@"\\t"];
            result->charset = PXRCharSetSingle('\t');
            result->hasSingle = YES;
            result->single = '\t';
            return YES;
        case 'f':
            [out appendString:@"\\f"];
            result->charset = PXRCharSetSingle('\f');
            result->hasSingle = YES;
            result->single = '\f';
            return YES;
        case 'x': {
            if (index + 4 > count) {
                return NO;
            }
            uint32_t high = codepoints[index + 2];
            uint32_t low = codepoints[index + 3];
            int highValue = -1;
            int lowValue = -1;
            if (high >= '0' && high <= '9') highValue = (int)(high - '0');
            else if (high >= 'a' && high <= 'f') highValue = (int)(high - 'a' + 10);
            else if (high >= 'A' && high <= 'F') highValue = (int)(high - 'A' + 10);
            if (low >= '0' && low <= '9') lowValue = (int)(low - '0');
            else if (low >= 'a' && low <= 'f') lowValue = (int)(low - 'a' + 10);
            else if (low >= 'A' && low <= 'F') lowValue = (int)(low - 'A' + 10);
            if (highValue < 0 || lowValue < 0) {
                return NO;
            }
            uint32_t value = (uint32_t)((highValue << 4) | lowValue);
            [out appendString:@"\\x"];
            PXRAppendCodePoint(out, high);
            PXRAppendCodePoint(out, low);
            result->next = index + 4;
            result->charset = PXRCharSetSingle(value);
            result->hasSingle = YES;
            result->single = value;
            return YES;
        }
        default:
            break;
    }
    if (PXRIsEscapeAlphaNumeric(next) || next == '_') {
        return NO;
    }
    if (inClass) {
        PXRAppendEscaped(out, next, "[]\\^-");
    } else {
        PXRAppendEscaped(out, next, ".[]{}()*+?^$|\\");
    }
    result->charset = PXRCharSetSingle(next);
    result->hasSingle = YES;
    result->single = next;
    return YES;
}

static BOOL PXRTranslateClass(const uint32_t *codepoints,
                              NSUInteger count,
                              NSUInteger start,
                              NSMutableString *out,
                              PXRPatternCharSet *charsetOut,
                              NSUInteger *nextOut) {
    [out appendString:@"["];
    NSUInteger cursor = start + 1;
    BOOL negated = cursor < count && codepoints[cursor] == '^';
    if (negated) {
        [out appendString:@"^"];
        cursor += 1;
    }
    BOOL content = NO;
    BOOL hasPrevious = NO;
    BOOL hasPreviousSingle = NO;
    uint32_t previousSingle = 0;
    PXRPatternCharSet accumulated = PXRCharSetEmpty();
    while (cursor < count) {
        uint32_t cp = codepoints[cursor];
        if (cp == ']') {
            if (!content) {
                return NO;
            }
            [out appendString:@"]"];
            if (negated) {
                PXRCharSetNegate(&accumulated);
            }
            *charsetOut = accumulated;
            *nextOut = cursor + 1;
            return YES;
        }
        if (cp == '-' && hasPrevious && cursor + 1 < count &&
            codepoints[cursor + 1] != ']') {
            NSMutableString *highToken = [NSMutableString string];
            uint32_t high = 0;
            NSUInteger nextCursor = 0;
            if (codepoints[cursor + 1] == '\\') {
                PXRPatternEscape escaped;
                if (!PXRTranslateEscape(codepoints, count, cursor + 1,
                                        YES, highToken, &escaped)) {
                    return NO;
                }
                if (!escaped.hasSingle) {
                    return NO;
                }
                high = escaped.single;
                nextCursor = escaped.next;
            } else {
                high = codepoints[cursor + 1];
                PXRAppendEscaped(highToken, high, "[]\\^-");
                nextCursor = cursor + 2;
            }
            if (!hasPreviousSingle) {
                return NO;
            }
            if (high < previousSingle) {
                return NO;
            }
            [out appendString:@"-"];
            [out appendString:highToken];
            PXRCharSetAddRange(&accumulated, previousSingle, high);
            hasPrevious = NO;
            hasPreviousSingle = NO;
            cursor = nextCursor;
            content = YES;
            continue;
        }
        PXRPatternCharSet atomSet;
        BOOL atomSingle = NO;
        uint32_t atomSingleValue = 0;
        if (cp == '\\') {
            PXRPatternEscape escaped;
            if (!PXRTranslateEscape(codepoints, count, cursor, YES,
                                    out, &escaped)) {
                return NO;
            }
            atomSet = escaped.charset;
            atomSingle = escaped.hasSingle;
            atomSingleValue = escaped.single;
            cursor = escaped.next;
        } else if (cp == '[') {
            [out appendString:@"\\["];
            atomSet = PXRCharSetSingle('[');
            atomSingle = YES;
            atomSingleValue = '[';
            cursor += 1;
        } else {
            if (cp == '-' || cp == '^') {
                [out appendString:@"\\"];
            }
            PXRAppendCodePoint(out, cp);
            atomSet = PXRCharSetSingle(cp);
            atomSingle = YES;
            atomSingleValue = cp;
            cursor += 1;
        }
        PXRCharSetUnion(&accumulated, atomSet);
        hasPrevious = YES;
        hasPreviousSingle = atomSingle;
        previousSingle = atomSingle ? atomSingleValue : 0;
        content = YES;
    }
    return NO;
}

static int PXRParseRepeat(const uint32_t *codepoints,
                          NSUInteger start,
                          NSUInteger end) {
    int value = 0;
    for (NSUInteger i = start; i < end; i++) {
        if (value > 1000) {
            return 1001;
        }
        value = value * 10 + (int)(codepoints[i] - '0');
        if (value > 1000) {
            return 1001;
        }
    }
    return value;
}

static NSString *PXRPortablePatternTranslate(NSString *pattern) {
    NSUInteger count = 0;
    uint32_t *codepoints = PXRDecodeCodePoints(pattern, &count);
    NSMutableString *out = [NSMutableString string];
    PXRPatternGroupState stack[32];
    NSUInteger depth = 0;
    PXRGroupInit(&stack[depth++]);
    PXRPatternAtom last;
    memset(&last, 0, sizeof(last));
    BOOL hasLast = NO;
    NSUInteger index = 0;
    BOOL valid = YES;
    while (valid && index < count) {
        uint32_t cp = codepoints[index];
        if (cp == '\\') {
            if (!PXRFlushAtom(&stack[depth - 1], &last, &hasLast)) {
                valid = NO;
                break;
            }
            PXRPatternEscape escaped;
            if (!PXRTranslateEscape(codepoints, count, index, NO,
                                    out, &escaped)) {
                valid = NO;
                break;
            }
            index = escaped.next;
            last = PXRAtomWithCharset(escaped.charset);
            if (escaped.boundary) {
                last.nullable = YES;
            }
            hasLast = YES;
        } else if (cp == '[') {
            if (!PXRFlushAtom(&stack[depth - 1], &last, &hasLast)) {
                valid = NO;
                break;
            }
            PXRPatternCharSet charset;
            NSUInteger next = 0;
            if (!PXRTranslateClass(codepoints, count, index, out,
                                   &charset, &next)) {
                valid = NO;
                break;
            }
            index = next;
            last = PXRAtomWithCharset(charset);
            hasLast = YES;
        } else if (cp == '(') {
            if (!PXRFlushAtom(&stack[depth - 1], &last, &hasLast)) {
                valid = NO;
                break;
            }
            if (depth >= 32) {
                valid = NO;
                break;
            }
            if (index + 2 < count && codepoints[index + 1] == '?' &&
                codepoints[index + 2] == ':') {
                [out appendString:@"(?:"];
                index += 3;
            } else if (index + 1 < count && codepoints[index + 1] == '?') {
                valid = NO;
                break;
            } else {
                [out appendString:@"("];
                index += 1;
            }
            PXRGroupInit(&stack[depth++]);
        } else if (cp == ')') {
            if (depth == 1) {
                valid = NO;
                break;
            }
            if (!PXRFlushAtom(&stack[depth - 1], &last, &hasLast)) {
                valid = NO;
                break;
            }
            depth -= 1;
            last = PXRGroupFinish(&stack[depth]);
            [out appendString:@")"];
            index += 1;
            hasLast = YES;
        } else if (cp == '|') {
            if (!PXRFlushAtom(&stack[depth - 1], &last, &hasLast)) {
                valid = NO;
                break;
            }
            PXRPatternGroupState *group = &stack[depth - 1];
            PXRGroupEndBranch(group);
            group->hasAlternation = YES;
            if (group->nullable) {
                group->ambiguous = YES;
            }
            group->branchFirst = PXRCharSetEmpty();
            group->nullable = YES;
            group->active = PXRCharSetEmpty();
            group->overlapCount = 0;
            [out appendString:@"|"];
            index += 1;
        } else if (cp == '*' || cp == '+' || cp == '?') {
            if (!hasLast) {
                valid = NO;
                break;
            }
            uint32_t quantifier = cp;
            PXRAppendCodePoint(out, cp);
            index += 1;
            if (index < count && codepoints[index] == '?') {
                [out appendString:@"?"];
                index += 1;
            } else if (index < count && codepoints[index] == '+') {
                valid = NO;
                break;
            }
            PXRPatternAtom atom = last;
            hasLast = NO;
            if (quantifier == '?') {
                atom.nullable = YES;
                if (!PXRGroupAddUnquantified(&stack[depth - 1], atom)) {
                    valid = NO;
                    break;
                }
            } else if (!PXRGroupAddVariable(&stack[depth - 1], atom)) {
                valid = NO;
                break;
            }
        } else if (cp == '{') {
            if (!hasLast) {
                valid = NO;
                break;
            }
            NSUInteger cursor = index + 1;
            NSUInteger startMin = cursor;
            while (cursor < count && PXRIsAsciiDigit(codepoints[cursor])) {
                cursor += 1;
            }
            if (cursor == startMin) {
                valid = NO;
                break;
            }
            int minimum = PXRParseRepeat(codepoints, startMin, cursor);
            BOOL hasMax = YES;
            int maximum = minimum;
            if (cursor < count && codepoints[cursor] == ',') {
                cursor += 1;
                NSUInteger startMax = cursor;
                while (cursor < count && PXRIsAsciiDigit(codepoints[cursor])) {
                    cursor += 1;
                }
                if (cursor > startMax) {
                    maximum = PXRParseRepeat(codepoints, startMax, cursor);
                } else {
                    hasMax = NO;
                    maximum = 0;
                }
            }
            if (cursor >= count || codepoints[cursor] != '}') {
                valid = NO;
                break;
            }
            if (minimum > 1000 || (hasMax && maximum > 1000)) {
                valid = NO;
                break;
            }
            if (hasMax && maximum < minimum) {
                valid = NO;
                break;
            }
            for (NSUInteger i = index; i <= cursor; i++) {
                PXRAppendCodePoint(out, codepoints[i]);
            }
            index = cursor + 1;
            if (index < count && codepoints[index] == '?') {
                [out appendString:@"?"];
                index += 1;
            } else if (index < count && codepoints[index] == '+') {
                valid = NO;
                break;
            }
            PXRPatternAtom atom = last;
            hasLast = NO;
            if (hasMax && maximum <= 1) {
                if (minimum == 0) {
                    atom.nullable = YES;
                }
                if (!PXRGroupAddUnquantified(&stack[depth - 1], atom)) {
                    valid = NO;
                    break;
                }
            } else if (!PXRGroupAddVariable(&stack[depth - 1], atom)) {
                valid = NO;
                break;
            }
        } else if (cp == '^') {
            if (!PXRFlushAtom(&stack[depth - 1], &last, &hasLast)) {
                valid = NO;
                break;
            }
            [out appendString:@"\\A"];
            index += 1;
        } else if (cp == '$') {
            if (!PXRFlushAtom(&stack[depth - 1], &last, &hasLast)) {
                valid = NO;
                break;
            }
            [out appendString:@"\\z"];
            index += 1;
        } else if (cp == '.') {
            if (!PXRFlushAtom(&stack[depth - 1], &last, &hasLast)) {
                valid = NO;
                break;
            }
            [out appendString:@"[^\\n]"];
            index += 1;
            last = PXRAtomWithCharset(PXRCharSetDot());
            hasLast = YES;
        } else if (cp == ']') {
            valid = NO;
            break;
        } else {
            if (!PXRFlushAtom(&stack[depth - 1], &last, &hasLast)) {
                valid = NO;
                break;
            }
            if (cp == '}') {
                [out appendString:@"\\}"];
            } else {
                PXRAppendCodePoint(out, cp);
            }
            index += 1;
            last = PXRAtomWithCharset(PXRCharSetSingle(cp));
            hasLast = YES;
        }
    }
    if (valid && !PXRFlushAtom(&stack[depth - 1], &last, &hasLast)) {
        valid = NO;
    }
    if (valid && depth != 1) {
        valid = NO;
    }
    free(codepoints);
    return valid ? out : nil;
}

static BOOL PXRPortablePatternMatches(NSString *pattern, NSString *text) {
    if (pattern.length == 0) {
        return YES;
    }
    NSString *translated = PXRPortablePatternTranslate(pattern);
    if (translated == nil) {
        return NO;
    }
    NSError *error = nil;
    NSRegularExpression *regex = [NSRegularExpression
        regularExpressionWithPattern:translated
                             options:0
                               error:&error];
    if (regex == nil) {
        return NO;
    }
    NSRange range = NSMakeRange(0, text.length);
    return [regex firstMatchInString:text options:0 range:range] != nil;
}

static BOOL PXRValidateSchemaShape(id raw, NSUInteger depth) {
    if (raw == nil || raw == [NSNull null]) {
        return YES;
    }
    if (depth > 64) {
        return NO;
    }
    if (![raw isKindOfClass:[NSDictionary class]]) {
        return NO;
    }
    NSDictionary<NSString *, id> *schema = raw;
    for (NSString *keyword in @[@"type", @"pattern", @"description"]) {
        id value = schema[keyword];
        if (value != nil && value != [NSNull null] &&
            ![value isKindOfClass:[NSString class]]) {
            return NO;
        }
    }
    id properties = schema[@"properties"];
    if (properties != nil && properties != [NSNull null]) {
        if (![properties isKindOfClass:[NSDictionary class]]) {
            return NO;
        }
        for (NSString *key in properties) {
            id child = properties[key];
            if (child == [NSNull null]) {
                continue;
            }
            if (![child isKindOfClass:[NSDictionary class]]) {
                return NO;
            }
            if (!PXRValidateSchemaShape(child, depth + 1)) {
                return NO;
            }
        }
    }
    id items = schema[@"items"];
    if (items != nil && items != [NSNull null]) {
        if (![items isKindOfClass:[NSDictionary class]]) {
            return NO;
        }
        if (!PXRValidateSchemaShape(items, depth + 1)) {
            return NO;
        }
    }
    id required = schema[@"required"];
    if (required != nil && required != [NSNull null]) {
        if (![required isKindOfClass:[NSArray class]]) {
            return NO;
        }
        for (id item in required) {
            if (![item isKindOfClass:[NSString class]]) {
                return NO;
            }
        }
    }
    id enumValues = schema[@"enum"];
    if (enumValues != nil && enumValues != [NSNull null] &&
        ![enumValues isKindOfClass:[NSArray class]]) {
        return NO;
    }
    for (NSString *keyword in @[@"minLength", @"maxLength"]) {
        id value = schema[keyword];
        if (value != nil && value != [NSNull null]) {
            if (!PXRIsNumberValue(value)) {
                return NO;
            }
            double number = [value doubleValue];
            if (!isfinite(number) || trunc(number) != number) {
                return NO;
            }
        }
    }
    for (NSString *keyword in @[@"minimum", @"maximum"]) {
        id value = schema[keyword];
        if (value != nil && value != [NSNull null]) {
            if (!PXRIsNumberValue(value) ||
                !isfinite([value doubleValue])) {
                return NO;
            }
        }
    }
    return YES;
}

static void PXRVisitSchema(NSDictionary<NSString *, id> *schema,
                           id data,
                           NSString *path,
                           NSMutableArray<NSString *> *errors);

static void PXRCheckEnum(NSDictionary<NSString *, id> *schema,
                         id data,
                         NSString *path,
                         NSMutableArray<NSString *> *errors) {
    NSArray *values = schema[@"enum"];
    if (![values isKindOfClass:[NSArray class]] || values.count == 0) {
        return;
    }
    for (id value in values) {
        if (PXRJSONEqual(value, data)) {
            return;
        }
    }
    [errors addObject:path];
}

static void PXRVisitObject(NSDictionary<NSString *, id> *schema,
                           id data,
                           NSString *path,
                           NSMutableArray<NSString *> *errors) {
    if (![data isKindOfClass:[NSDictionary class]]) {
        [errors addObject:path];
        return;
    }
    NSDictionary<NSString *, id> *object = data;
    NSArray *required = schema[@"required"];
    if ([required isKindOfClass:[NSArray class]]) {
        for (id item in required) {
            if ([item isKindOfClass:[NSString class]] && object[item] == nil) {
                [errors addObject:PXRChildPath(path, item)];
            }
        }
    }
    NSDictionary<NSString *, id> *properties = schema[@"properties"];
    if ([properties isKindOfClass:[NSDictionary class]]) {
        for (NSString *key in properties) {
            id value = object[key];
            id child = properties[key];
            if (value != nil && [child isKindOfClass:[NSDictionary class]]) {
                PXRVisitSchema(child, value, PXRChildPath(path, key), errors);
            }
        }
    }
    PXRCheckEnum(schema, data, path, errors);
}

static void PXRVisitArray(NSDictionary<NSString *, id> *schema,
                          id data,
                          NSString *path,
                          NSMutableArray<NSString *> *errors) {
    if (![data isKindOfClass:[NSArray class]]) {
        [errors addObject:path];
        return;
    }
    NSArray *array = data;
    NSDictionary<NSString *, id> *items = schema[@"items"];
    if ([items isKindOfClass:[NSDictionary class]]) {
        for (NSUInteger i = 0; i < array.count; i++) {
            PXRVisitSchema(items, array[i], PXRIndexPath(path, i), errors);
        }
    }
    PXRCheckEnum(schema, data, path, errors);
}

static void PXRVisitString(NSDictionary<NSString *, id> *schema,
                           id data,
                           NSString *path,
                           NSMutableArray<NSString *> *errors) {
    if (![data isKindOfClass:[NSString class]]) {
        [errors addObject:path];
        return;
    }
    NSString *text = data;
    NSUInteger length = PXRCodePointCount(text);
    id minValue = schema[@"minLength"];
    id maxValue = schema[@"maxLength"];
    if (PXRIsNumberValue(minValue) && [minValue doubleValue] > 0 &&
        length < (NSUInteger)[minValue doubleValue]) {
        [errors addObject:path];
    }
    if (PXRIsNumberValue(maxValue) && [maxValue doubleValue] > 0 &&
        length > (NSUInteger)[maxValue doubleValue]) {
        [errors addObject:path];
    }
    id patternValue = schema[@"pattern"];
    if ([patternValue isKindOfClass:[NSString class]]) {
        if (!PXRPortablePatternMatches(patternValue, text)) {
            [errors addObject:path];
        }
    }
    PXRCheckEnum(schema, data, path, errors);
}

static void PXRVisitNumber(NSDictionary<NSString *, id> *schema,
                           NSString *kind,
                           id data,
                           NSString *path,
                           NSMutableArray<NSString *> *errors) {
    if (!PXRIsNumberValue(data)) {
        [errors addObject:path];
        return;
    }
    NSNumber *number = data;
    double value = number.doubleValue;
    if ([kind isEqualToString:@"integer"] && trunc(value) != value) {
        [errors addObject:path];
        return;
    }
    PXRCheckEnum(schema, data, path, errors);
    id minimum = schema[@"minimum"];
    id maximum = schema[@"maximum"];
    if (PXRIsNumberValue(minimum) && [minimum doubleValue] != 0 &&
        value < [minimum doubleValue]) {
        [errors addObject:path];
    }
    if (PXRIsNumberValue(maximum) && [maximum doubleValue] != 0 &&
        value > [maximum doubleValue]) {
        [errors addObject:path];
    }
}

static void PXRVisitBoolean(NSDictionary<NSString *, id> *schema,
                            id data,
                            NSString *path,
                            NSMutableArray<NSString *> *errors) {
    if (!PXRIsBooleanValue(data)) {
        [errors addObject:path];
        return;
    }
    PXRCheckEnum(schema, data, path, errors);
}

static void PXRVisitSchema(NSDictionary<NSString *, id> *schema,
                           id data,
                           NSString *path,
                           NSMutableArray<NSString *> *errors) {
    NSString *kind = schema[@"type"];
    if (![kind isKindOfClass:[NSString class]]) {
        kind = @"";
    }
    if (data == nil || data == [NSNull null]) {
        if (kind.length > 0) {
            [errors addObject:path];
        } else {
            PXRCheckEnum(schema, data ?: [NSNull null], path, errors);
        }
        return;
    }
    if ([kind isEqualToString:@"object"]) {
        PXRVisitObject(schema, data, path, errors);
    } else if ([kind isEqualToString:@"array"]) {
        PXRVisitArray(schema, data, path, errors);
    } else if ([kind isEqualToString:@"string"]) {
        PXRVisitString(schema, data, path, errors);
    } else if ([kind isEqualToString:@"number"] ||
               [kind isEqualToString:@"integer"]) {
        PXRVisitNumber(schema, kind, data, path, errors);
    } else if ([kind isEqualToString:@"boolean"]) {
        PXRVisitBoolean(schema, data, path, errors);
    } else if (kind.length == 0) {
        PXRCheckEnum(schema, data, path, errors);
    }
}

NSArray<NSString *> *PXRValidateSchema(NSDictionary<NSString *, id> *schema,
                                       id data) {
    if (![schema isKindOfClass:[NSDictionary class]]) {
        return @[@"$"];
    }
    if (!PXRValidateSchemaShape(schema, 0)) {
        return @[@"$"];
    }
    NSMutableArray<NSString *> *errors = [NSMutableArray array];
    PXRVisitSchema(schema, data ?: [NSNull null], @"$", errors);
    return errors;
}
