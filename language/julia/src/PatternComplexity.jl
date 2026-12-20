const MAX_OVERLAPPING_QUANTIFIERS = 3

invalid_pattern(message::AbstractString) = throw(ArgumentError(message))

mutable struct PatternCharSet
    bits::Vector{Bool}
    non_ascii::Bool
end

empty_charset() = PatternCharSet(fill(false, 256), false)

function single_charset(code::Int)
    charset = empty_charset()
    if 0 <= code < 256
        charset.bits[code + 1] = true
    else
        charset.non_ascii = true
    end
    charset
end

function predicate_charset(chars::AbstractString, negated::Bool=false)
    bits = fill(false, 256)
    for char in chars
        code = Int(char)
        if code < 256
            bits[code + 1] = true
        end
    end
    if negated
        for index in eachindex(bits)
            bits[index] = !bits[index]
        end
    end
    PatternCharSet(bits, negated)
end

function dot_charset()
    bits = fill(true, 256)
    bits[10 + 1] = false
    PatternCharSet(bits, true)
end

copy_charset(charset::PatternCharSet) =
    PatternCharSet(copy(charset.bits), charset.non_ascii)

function union_charset!(target::PatternCharSet, source::PatternCharSet)
    for index in eachindex(target.bits)
        if source.bits[index]
            target.bits[index] = true
        end
    end
    target.non_ascii = target.non_ascii || source.non_ascii
    target
end

function overlaps_charset(left::PatternCharSet, right::PatternCharSet)
    if left.non_ascii && right.non_ascii
        return true
    end
    for index in eachindex(left.bits)
        if left.bits[index] && right.bits[index]
            return true
        end
    end
    false
end

function add_range_charset!(charset::PatternCharSet, low::Int, high::Int)
    high < low && invalid_pattern("invalid character class range")
    if low < 256
        for code in low:min(high, 255)
            charset.bits[code + 1] = true
        end
    end
    if high >= 256
        charset.non_ascii = true
    end
    charset
end

function negate_charset!(charset::PatternCharSet)
    for index in eachindex(charset.bits)
        charset.bits[index] = !charset.bits[index]
    end
    charset.non_ascii = true
    charset
end

struct PatternAtomInfo
    charset::PatternCharSet
    first::PatternCharSet
    nullable::Bool
    has_variable::Bool
    inner_overlap::Bool
    ambiguous::Bool
    active::Union{Nothing,PatternCharSet}
    overlap_count::Int
    group::Bool
end

new_atom(charset::PatternCharSet) =
    PatternAtomInfo(charset, charset, false, false, false, false, nothing, 0, false)

function with_nullable(atom::PatternAtomInfo, nullable::Bool)
    PatternAtomInfo(atom.charset, atom.first, nullable, atom.has_variable,
                    atom.inner_overlap, atom.ambiguous, atom.active,
                    atom.overlap_count, atom.group)
end

mutable struct PatternGroupState
    first::PatternCharSet
    branch_first::PatternCharSet
    all_chars::PatternCharSet
    nullable::Bool
    any_nullable::Bool
    has_alternation::Bool
    ambiguous::Bool
    has_variable::Bool
    inner_overlap::Bool
    active::PatternCharSet
    overlap_count::Int
end

function PatternGroupState()
    PatternGroupState(empty_charset(), empty_charset(), empty_charset(),
                      true, false, false, false, false, false,
                      empty_charset(), 0)
end

function note_branch_first!(state::PatternGroupState, chars::PatternCharSet)
    state.nullable || return
    if state.has_alternation && overlaps_charset(state.first, chars)
        state.ambiguous = true
    end
    union_charset!(state.branch_first, chars)
    nothing
end

function end_branch!(state::PatternGroupState)
    if state.nullable
        state.any_nullable = true
    end
    union_charset!(state.first, state.branch_first)
    nothing
end

function add_unquantified!(state::PatternGroupState, atom::PatternAtomInfo)
    note_branch_first!(state, atom.first)
    union_charset!(state.all_chars, atom.charset)
    if atom.has_variable
        state.has_variable = true
    end
    if atom.active !== nothing
        if !atom.nullable && !overlaps_charset(state.active, atom.first)
            state.active = copy_charset(atom.active)
            state.overlap_count = atom.overlap_count
        elseif overlaps_charset(state.active, atom.active)
            union_charset!(state.active, atom.active)
            state.overlap_count = max(state.overlap_count, atom.overlap_count)
        else
            state.active = copy_charset(atom.active)
            state.overlap_count = atom.overlap_count
        end
        if state.overlap_count > MAX_OVERLAPPING_QUANTIFIERS
            invalid_pattern("excessive overlapping variable quantifiers")
        end
    end
    state.nullable = atom.nullable
    nothing
end

function add_variable!(state::PatternGroupState, atom::PatternAtomInfo)
    if atom.group
        atom.nullable && invalid_pattern("quantified group can match empty")
        if atom.has_variable && atom.inner_overlap
            invalid_pattern("nested overlapping variable quantifiers are unsupported")
        end
        atom.ambiguous && invalid_pattern("ambiguous quantified alternation is unsupported")
    end
    chars = atom.group && atom.has_variable ? atom.first : atom.charset
    note_branch_first!(state, chars)
    union_charset!(state.all_chars, atom.charset)
    state.has_variable = true
    if overlaps_charset(state.branch_first, chars)
        state.inner_overlap = true
    end
    if atom.group && atom.has_variable && !overlaps_charset(state.active, chars)
        state.active = empty_charset()
        state.overlap_count = 0
    end
    if overlaps_charset(state.active, chars)
        union_charset!(state.active, chars)
        state.overlap_count += 1
    else
        state.active = copy_charset(chars)
        state.overlap_count = 1
    end
    if state.overlap_count > MAX_OVERLAPPING_QUANTIFIERS
        invalid_pattern("excessive overlapping variable quantifiers")
    end
    state.nullable = false
    nothing
end

function finish_group(state::PatternGroupState)
    end_branch!(state)
    PatternAtomInfo(state.all_chars, state.first, state.any_nullable,
                    state.has_variable, state.inner_overlap, state.ambiguous,
                    copy_charset(state.active), state.overlap_count, true)
end
