function result = portable_group(op, state, atom)
switch op
    case 'new'
        result = struct( ...
            'first', zeros(0, 2), ...
            'branch_first', zeros(0, 2), ...
            'all_chars', zeros(0, 2), ...
            'nullable', true, ...
            'any_nullable', false, ...
            'has_alternation', false, ...
            'ambiguous', false, ...
            'has_variable', false, ...
            'inner_overlap', false, ...
            'active_chars', zeros(0, 2), ...
            'overlap_count', 0, ...
            'can_empty', true, ...
            'any_empty', false);
    case 'unquantified'
        result = add_unquantified(state, atom);
    case 'variable'
        result = add_variable(state, atom);
    case 'alternate'
        result = alternate(state);
    case 'finish'
        result = finish_group(state);
    otherwise
        error('praxo:schema', 'Invalid pattern');
end
end

function state = note_branch_first(state, chars)
if ~state.nullable
    return;
end
if state.has_alternation && overlaps(state.first, chars)
    state.ambiguous = true;
end
state.branch_first = union_ranges(state.branch_first, chars);
end

function state = end_branch(state)
if state.nullable
    state.any_nullable = true;
end
state.first = union_ranges(state.first, state.branch_first);
end

function state = add_unquantified(state, atom)
state = note_branch_first(state, atom.first);
state.all_chars = union_ranges(state.all_chars, atom.charset);
state.has_variable = state.has_variable || atom.has_variable;
state.can_empty = state.can_empty && atom.empty_ok;
if atom.active_present
    atom_active = atom.active_chars;
    atom_count = atom.active_count;
    if ~atom.nullable && ~overlaps(state.active_chars, atom.first)
        state.active_chars = atom_active;
        state.overlap_count = atom_count;
    elseif overlaps(state.active_chars, atom_active)
        state.active_chars = union_ranges(state.active_chars, atom_active);
        state.overlap_count = max(state.overlap_count, atom_count);
    elseif ~isempty(atom_active)
        state.active_chars = atom_active;
        state.overlap_count = atom_count;
    end
    if state.overlap_count > 3
        error('praxo:schema', ...
            'Invalid pattern: excessive overlapping variable quantifiers');
    end
end
state.nullable = atom.nullable;
end

function state = add_variable(state, atom)
if atom.is_group
    if atom.nullable
        error('praxo:schema', 'Invalid pattern: quantified group can match empty');
    end
    if atom.has_variable && atom.inner_overlap
        error('praxo:schema', ...
            'Invalid pattern: nested overlapping variable quantifiers are unsupported');
    end
    if atom.ambiguous
        error('praxo:schema', ...
            'Invalid pattern: ambiguous quantified alternation is unsupported');
    end
end
if atom.is_group && atom.has_variable
    chars = atom.first;
else
    chars = atom.charset;
end
state = note_branch_first(state, chars);
state.all_chars = union_ranges(state.all_chars, atom.charset);
state.has_variable = true;
state.can_empty = state.can_empty && atom.empty_ok;
state.inner_overlap = state.inner_overlap || overlaps(state.branch_first, chars);
if atom.is_group && atom.has_variable && ~overlaps(state.active_chars, chars)
    state.active_chars = zeros(0, 2);
    state.overlap_count = 0;
end
if overlaps(state.active_chars, chars)
    state.active_chars = union_ranges(state.active_chars, chars);
    state.overlap_count = state.overlap_count + 1;
else
    state.active_chars = chars;
    state.overlap_count = 1;
end
if state.overlap_count > 3
    error('praxo:schema', ...
        'Invalid pattern: excessive overlapping variable quantifiers');
end
state.nullable = false;
end

function state = alternate(state)
state = end_branch(state);
state.has_alternation = true;
if state.nullable
    state.ambiguous = true;
end
state.branch_first = zeros(0, 2);
state.nullable = true;
state.active_chars = zeros(0, 2);
state.overlap_count = 0;
state.any_empty = state.any_empty || state.can_empty;
state.can_empty = true;
end

function atom = finish_group(state)
state = end_branch(state);
atom = struct( ...
    'charset', state.all_chars, ...
    'first', state.first, ...
    'nullable', state.any_nullable, ...
    'has_variable', state.has_variable, ...
    'inner_overlap', state.inner_overlap, ...
    'ambiguous', state.ambiguous, ...
    'active_chars', state.active_chars, ...
    'active_count', state.overlap_count, ...
    'active_present', true, ...
    'is_group', true, ...
    'empty_ok', state.any_empty || state.can_empty);
end

function result = union_ranges(left, right)
result = praxo.internal.portable_charset('union', left, right);
end

function result = overlaps(left, right)
result = praxo.internal.portable_charset('overlaps', left, right);
end
