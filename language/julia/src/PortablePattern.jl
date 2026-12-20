const MAX_PATTERN_REPEAT = 1000
const MAX_PATTERN_DEPTH = 32
const CLASS_PUNCTUATION = Set{Char}(['[', ']', '\\', '^', '-'])
const OUTSIDE_PUNCTUATION = Set{Char}(['.', '[', ']', '{', '}', '(', ')',
                                     '*', '+', '?', '^', '$', '|', '\\'])
const ASCII_WORD_CHARS = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_"
const ASCII_SPACE_CHARS = " \t\n\f\r"
const WORD_BOUNDARY_PATTERN =
    "(?:(?<![A-Za-z0-9_])(?=[A-Za-z0-9_])|(?<=[A-Za-z0-9_])(?![A-Za-z0-9_]))"
const NON_WORD_BOUNDARY_PATTERN =
    "(?:(?<![A-Za-z0-9_])(?![A-Za-z0-9_])|(?<=[A-Za-z0-9_])(?=[A-Za-z0-9_]))"

struct PatternTranslation
    text::String
    next::Int
    charset::PatternCharSet
    single::Union{Nothing,Int}
    boundary::Bool
end

struct PatternQuantifier
    text::String
    next::Int
    minimum::Int
    maximum::Union{Nothing,Int}
end

function is_escape_alnum(code::Int)
    code < 0 && return false
    if code < 128
        return (48 <= code <= 57) || (65 <= code <= 90) || (97 <= code <= 122)
    end
    return (0x00C0 <= code <= 0x02FF) ||
           (0x0370 <= code <= 0x1FFF) ||
           (0x2C00 <= code <= 0x2FFF) ||
           (0x3040 <= code <= 0x30FF) ||
           (0x3400 <= code <= 0x9FFF) ||
           (0xAC00 <= code <= 0xD7AF) ||
           (0xF900 <= code <= 0xFAFF) ||
           (0x20000 <= code <= 0x2FA1F)
end

function hex_value(code::Int)
    if 48 <= code <= 57
        return code - 48
    elseif 97 <= code <= 102
        return code - 97 + 10
    elseif 65 <= code <= 70
        return code - 65 + 10
    end
    -1
end

mutable struct PatternTranslator
    chars::Vector{Int}
    out::IOBuffer
    stack::Vector{PatternGroupState}
    last_atom::Union{Nothing,PatternAtomInfo}
    index::Int
end

function PatternTranslator(pattern::AbstractString)
    PatternTranslator([Int(char) for char in pattern], IOBuffer(),
                      [PatternGroupState()], nothing, 1)
end

at_code(state::PatternTranslator, index::Int) =
    1 <= index <= length(state.chars) ? state.chars[index] : -1

emit!(state::PatternTranslator, text::AbstractString) = print(state.out, text)
emit_char!(state::PatternTranslator, code::Int) = print(state.out, Char(code))

function flush_atom!(state::PatternTranslator)
    if state.last_atom !== nothing
        atom = state.last_atom
        state.last_atom = nothing
        add_unquantified!(state.stack[end], atom)
    end
    nothing
end

function consume_lazy!(state::PatternTranslator)
    char = at_code(state, state.index)
    if char == 63
        emit!(state, "?")
        state.index += 1
    elseif char == 43
        invalid_pattern("possessive quantifiers are unsupported")
    end
    nothing
end

function single_translation(code::Int, text::String, next_index::Int)
    PatternTranslation(text, next_index, single_charset(code), code, false)
end

function translate_escape(state::PatternTranslator, start::Int, in_class::Bool)
    next_char = at_code(state, start + 1)
    next_char == -1 && invalid_pattern("trailing backslash")
    if next_char == 100 # d
        text = in_class ? "0-9" : "[0-9]"
        return PatternTranslation(text, start + 2,
                                  predicate_charset("0123456789"), nothing, false)
    elseif next_char == 68 # D
        in_class && invalid_pattern("unsupported negated shorthand inside class")
        return PatternTranslation("[^0-9]", start + 2,
                                  predicate_charset("0123456789", true), nothing, false)
    elseif next_char == 119 # w
        text = in_class ? "A-Za-z0-9_" : "[A-Za-z0-9_]"
        return PatternTranslation(text, start + 2,
                                  predicate_charset(ASCII_WORD_CHARS), nothing, false)
    elseif next_char == 87 # W
        in_class && invalid_pattern("unsupported negated shorthand inside class")
        return PatternTranslation("[^A-Za-z0-9_]", start + 2,
                                  predicate_charset(ASCII_WORD_CHARS, true), nothing, false)
    elseif next_char == 115 # s
        text = in_class ? " \\t\\n\\f\\r" : "[ \\t\\n\\f\\r]"
        return PatternTranslation(text, start + 2,
                                  predicate_charset(ASCII_SPACE_CHARS), nothing, false)
    elseif next_char == 83 # S
        in_class && invalid_pattern("unsupported negated shorthand inside class")
        return PatternTranslation("[^ \\t\\n\\f\\r]", start + 2,
                                  predicate_charset(ASCII_SPACE_CHARS, true), nothing, false)
    elseif next_char == 98 || next_char == 66 # b or B
        in_class && invalid_pattern("word boundary inside class unsupported")
        text = next_char == 98 ? WORD_BOUNDARY_PATTERN : NON_WORD_BOUNDARY_PATTERN
        return PatternTranslation(text, start + 2, empty_charset(), nothing, true)
    elseif next_char == 110 # n
        return single_translation(10, "\\n", start + 2)
    elseif next_char == 114 # r
        return single_translation(13, "\\r", start + 2)
    elseif next_char == 116 # t
        return single_translation(9, "\\t", start + 2)
    elseif next_char == 102 # f
        return single_translation(12, "\\f", start + 2)
    elseif next_char == 120 # x
        start + 3 <= length(state.chars) || invalid_pattern("invalid hex escape")
        high_code = at_code(state, start + 2)
        low_code = at_code(state, start + 3)
        high = hex_value(high_code)
        low = hex_value(low_code)
        (high < 0 || low < 0) && invalid_pattern("invalid hex escape")
        value = (high << 4) | low
        text = string("\\x", Char(high_code), Char(low_code))
        return single_translation(value, text, start + 4)
    end
    if is_escape_alnum(next_char) || next_char == 95
        invalid_pattern("unsupported regex escape")
    end
    char = Char(next_char)
    text = if in_class
        char in CLASS_PUNCTUATION ? string("\\", char) : string(char)
    else
        char in OUTSIDE_PUNCTUATION ? string("\\", char) : string(char)
    end
    single_translation(next_char, text, start + 2)
end

function translate_class(state::PatternTranslator, start::Int)
    io = IOBuffer()
    print(io, '[')
    cursor = start + 1
    negated = at_code(state, cursor) == 94
    if negated
        print(io, '^')
        cursor += 1
    end
    content = false
    accumulated = empty_charset()
    previous = nothing
    while cursor <= length(state.chars)
        char = at_code(state, cursor)
        if char == 93 # ]
            content || invalid_pattern("empty character class")
            print(io, ']')
            if negated
                negate_charset!(accumulated)
            end
            return PatternTranslation(String(take!(io)), cursor + 1,
                                      accumulated, nothing, false)
        end
        if char == 45 && previous !== nothing &&
           at_code(state, cursor + 1) != -1 &&
           at_code(state, cursor + 1) != 93
            next_char = at_code(state, cursor + 1)
            if next_char == 92
                escaped = translate_escape(state, cursor + 1, true)
                escaped.single === nothing &&
                    invalid_pattern("unsupported character class range")
                high = escaped.single
                high_text = escaped.text
                cursor = escaped.next
            else
                high = next_char
                high_text = string(Char(next_char))
                cursor += 2
            end
            previous.single === nothing &&
                invalid_pattern("unsupported character class range")
            low = previous.single
            high < low && invalid_pattern("invalid character class range")
            print(io, '-', high_text)
            add_range_charset!(accumulated, low, high)
            previous = nothing
            content = true
            continue
        end
        if char == 92
            translated = translate_escape(state, cursor, true)
            cursor = translated.next
        elseif char == 91
            cursor += 1
            translated = PatternTranslation("\\[", cursor, single_charset(91),
                                            91, false)
        else
            cursor += 1
            translated = PatternTranslation(string(Char(char)), cursor,
                                            single_charset(char), char, false)
        end
        print(io, translated.text)
        union_charset!(accumulated, translated.charset)
        previous = translated
        content = true
    end
    invalid_pattern("unterminated character class")
end

function skip_digits(state::PatternTranslator, index::Int)
    cursor = index
    while 48 <= at_code(state, cursor) <= 57
        cursor += 1
    end
    cursor
end

function parse_repeat(state::PatternTranslator, start::Int, finish::Int)
    value = 0
    for cursor in start:(finish - 1)
        value = value * 10 + (state.chars[cursor] - 48)
        if value > MAX_PATTERN_REPEAT
            value = MAX_PATTERN_REPEAT + 1
        end
    end
    value
end

function translate_quantifier(state::PatternTranslator, start::Int)
    cursor = start + 1
    start_min = cursor
    cursor = skip_digits(state, cursor)
    cursor == start_min && invalid_pattern("invalid '{' quantifier")
    minimum = parse_repeat(state, start_min, cursor)
    maximum = minimum
    if at_code(state, cursor) == 44 # ,
        cursor += 1
        start_max = cursor
        cursor = skip_digits(state, cursor)
        maximum = cursor > start_max ? parse_repeat(state, start_max, cursor) : nothing
    end
    at_code(state, cursor) != 125 && invalid_pattern("unterminated '{' quantifier")
    if minimum > MAX_PATTERN_REPEAT ||
       (maximum !== nothing && maximum > MAX_PATTERN_REPEAT)
        invalid_pattern("repeat count exceeds 1000")
    end
    if maximum !== nothing && maximum < minimum
        invalid_pattern("invalid repeat range")
    end
    text = String([Char(state.chars[index]) for index in start:cursor])
    PatternQuantifier(text, cursor + 1, minimum, maximum)
end

function translate_pattern(pattern::AbstractString)::String
    state = PatternTranslator(pattern)
    chars = state.chars
    while state.index <= length(chars)
        char = at_code(state, state.index)
        if char == 92 # backslash
            flush_atom!(state)
            escaped = translate_escape(state, state.index, false)
            emit!(state, escaped.text)
            state.index = escaped.next
            state.last_atom = PatternAtomInfo(
                escaped.charset, escaped.charset, escaped.boundary,
                false, false, false, nothing, 0, false,
            )
        elseif char == 91 # [
            flush_atom!(state)
            translated = translate_class(state, state.index)
            emit!(state, translated.text)
            state.index = translated.next
            state.last_atom = new_atom(translated.charset)
        elseif char == 40 # (
            flush_atom!(state)
            if length(state.stack) >= MAX_PATTERN_DEPTH
                invalid_pattern("group nesting exceeds 32")
            end
            if at_code(state, state.index + 1) == 63
                at_code(state, state.index + 2) == 58 ||
                    invalid_pattern("unsupported regex syntax")
                emit!(state, "(?:")
                state.index += 3
            else
                emit!(state, "(")
                state.index += 1
            end
            push!(state.stack, PatternGroupState())
        elseif char == 41 # )
            length(state.stack) == 1 && invalid_pattern("unbalanced ')'")
            flush_atom!(state)
            group_state = pop!(state.stack)
            emit!(state, ")")
            state.index += 1
            state.last_atom = finish_group(group_state)
        elseif char == 124 # |
            flush_atom!(state)
            group_state = state.stack[end]
            end_branch!(group_state)
            group_state.has_alternation = true
            if group_state.nullable
                group_state.ambiguous = true
            end
            group_state.branch_first = empty_charset()
            group_state.nullable = true
            group_state.active = empty_charset()
            group_state.overlap_count = 0
            emit!(state, "|")
            state.index += 1
        elseif char == 42 || char == 43 || char == 63
            state.last_atom === nothing && invalid_pattern("quantifier has no target")
            emit_char!(state, char)
            state.index += 1
            consume_lazy!(state)
            atom = state.last_atom
            state.last_atom = nothing
            if char == 63
                add_unquantified!(state.stack[end], with_nullable(atom, true))
            else
                add_variable!(state.stack[end], atom)
            end
        elseif char == 123 # {
            state.last_atom === nothing && invalid_pattern("quantifier has no target")
            quantifier = translate_quantifier(state, state.index)
            emit!(state, quantifier.text)
            state.index = quantifier.next
            consume_lazy!(state)
            atom = state.last_atom
            state.last_atom = nothing
            if quantifier.maximum !== nothing && quantifier.maximum <= 1
                updated = quantifier.minimum == 0 ? with_nullable(atom, true) : atom
                add_unquantified!(state.stack[end], updated)
            else
                add_variable!(state.stack[end], atom)
            end
        elseif char == 94 # ^
            flush_atom!(state)
            emit!(state, "\\A")
            state.index += 1
        elseif char == 36 # $
            flush_atom!(state)
            emit!(state, "\\z")
            state.index += 1
        elseif char == 46 # .
            flush_atom!(state)
            emit!(state, "[^\\n]")
            state.index += 1
            state.last_atom = new_atom(dot_charset())
        elseif char == 93 # ]
            invalid_pattern("unmatched ']'")
        else
            flush_atom!(state)
            emit_char!(state, char)
            state.index += 1
            state.last_atom = new_atom(single_charset(char))
        end
    end
    flush_atom!(state)
    length(state.stack) != 1 && invalid_pattern("unbalanced '('")
    return String(take!(state.out))
end

function compile_portable_pattern(pattern::AbstractString)::Regex
    Regex(translate_pattern(pattern))
end

function match_portable_pattern(pattern::AbstractString, text::AbstractString)::Bool
    occursin(compile_portable_pattern(pattern), text)
end
