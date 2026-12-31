function result = validate_link(value, untrusted)
if nargin < 2 || isempty(untrusted)
    untrusted = false;
end
if ~islogical(untrusted) || ~isscalar(untrusted)
    untrusted = logical(untrusted);
end
if ~isstruct(value) || ~isscalar(value)
    praxo.correlation.invalid('causal link must have exactly type and target');
end
names = fieldnames(value);
if numel(names) ~= 2 || ~isfield(value, 'type') || ~isfield(value, 'target')
    praxo.correlation.invalid('causal link must have exactly type and target');
end
ltype = value.type;
if ~ischar(ltype)
    praxo.correlation.invalid('causal edge type not in frozen enum');
end
allowed = praxo.correlation.corr_helper('edge_types', ltype);
if isempty(allowed)
    praxo.correlation.invalid('causal edge type not in frozen enum');
end
target = praxo.correlation.validate_ref(value.target, allowed, untrusted);
result = struct('type', ltype, 'target', target);
end
