function result = resolve_context(explicit, ambient, untrusted_explicit)
if nargin < 1
    explicit = [];
end
if nargin < 2
    ambient = [];
end
if nargin < 3 || isempty(untrusted_explicit)
    untrusted_explicit = false;
end
if is_nil(explicit) && is_nil(ambient)
    praxo.correlation.invalid('no context provided');
end
if ~is_nil(ambient)
    a = praxo.correlation.validate_snapshot(ambient, false);
else
    a = [];
end
if ~is_nil(explicit)
    e = praxo.correlation.validate_snapshot(explicit, untrusted_explicit);
else
    e = [];
end
if is_nil(e)
    result = a;
    return;
end
if is_nil(a)
    result = e;
    return;
end
string_fields = {'runId', 'rootRunId', 'sessionId', 'parentRunId'};
for index = 1:numel(string_fields)
    key = string_fields{index};
    if isfield(a, key) && isfield(e, key) && ~strcmp(a.(key), e.(key))
        praxo.correlation.conflict(['explicit and ambient disagree on ' key]);
    end
end
ref_fields = {'scopeRef', 'correlationRef', 'sessionRef', ...
    'processRef', 'checkpointRef'};
for index = 1:numel(ref_fields)
    key = ref_fields{index};
    if isfield(a, key) && isfield(e, key) && ...
            ~praxo.correlation.corr_helper('ref_key_equal', a.(key), e.(key))
        praxo.correlation.conflict(['explicit and ambient disagree on ' key]);
    end
end
merged = a;
for index = 1:numel(string_fields)
    key = string_fields{index};
    if ~isfield(merged, key) && isfield(e, key)
        merged.(key) = e.(key);
    end
end
action_fields = {'actionId', 'attemptId'};
for index = 1:numel(action_fields)
    key = action_fields{index};
    if isfield(e, key)
        merged.(key) = e.(key);
    elseif isfield(a, key)
        merged.(key) = a.(key);
    end
end
for index = 1:numel(ref_fields)
    key = ref_fields{index};
    if isfield(a, key) && isfield(e, key)
        item = e.(key);
        item.verified = logical(a.(key).verified && e.(key).verified);
        merged.(key) = item;
    elseif isfield(e, key)
        merged.(key) = e.(key);
    end
end
if isfield(a, 'domainRefs') || isfield(e, 'domainRefs')
    refs = {};
    if isfield(a, 'domainRefs')
        refs = a.domainRefs;
    end
    if isfield(e, 'domainRefs')
        for index = 1:numel(e.domainRefs)
            item = e.domainRefs{index};
            found = false;
            for offset = 1:numel(refs)
                if praxo.correlation.corr_helper('ref_key_equal', refs{offset}, item)
                    refs{offset}.verified = logical(refs{offset}.verified || item.verified);
                    found = true;
                    break;
                end
            end
            if ~found
                refs{end + 1} = item;
            end
        end
    end
    if ~isempty(refs)
        merged.domainRefs = refs;
    end
end
if isfield(a, 'causalLinks') || isfield(e, 'causalLinks')
    links = {};
    if isfield(a, 'causalLinks')
        links = a.causalLinks;
    end
    if isfield(e, 'causalLinks')
        for index = 1:numel(e.causalLinks)
            item = e.causalLinks{index};
            found = false;
            for offset = 1:numel(links)
                if praxo.correlation.corr_helper('link_key_equal', links{offset}, item)
                    links{offset} = item;
                    found = true;
                    break;
                end
            end
            if ~found
                links{end + 1} = item;
            end
        end
    end
    if ~isempty(links)
        merged.causalLinks = links;
    end
end
result = praxo.correlation.validate_snapshot(merged, false);
end

function tf = is_nil(value)
tf = isempty(value) && ~isstruct(value) && ~iscell(value);
end
