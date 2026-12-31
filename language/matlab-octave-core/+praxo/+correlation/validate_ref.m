function result = validate_ref(value, expected_types, untrusted)
if nargin < 2
    expected_types = {};
end
if nargin < 3 || isempty(untrusted)
    untrusted = false;
end
if ~islogical(untrusted) || ~isscalar(untrusted)
    untrusted = logical(untrusted);
end
if ~isstruct(value) || ~isscalar(value)
    praxo.correlation.invalid('ref must be an object');
end
allowed = {'source', 'type', 'id', 'version', 'verified'};
names = fieldnames(value);
for index = 1:numel(names)
    if ~any(strcmp(names{index}, allowed))
        praxo.correlation.invalid('ref contains unknown fields');
    end
end
if ~isfield(value, 'source') || ~isfield(value, 'type') || ~isfield(value, 'id')
    praxo.correlation.invalid('ref missing required fields');
end
source = value.source;
if ~ischar(source) || isempty(regexp(source, '^[a-z0-9][a-z0-9._-]{0,63}$', 'once'))
    praxo.correlation.invalid('ref source invalid');
end
rtype = value.type;
ref_types = praxo.correlation.corr_helper('ref_types');
if ~ischar(rtype) || ~any(strcmp(ref_types, rtype)) || ...
        isempty(regexp(rtype, '^[a-z][a-zA-Z0-9]{0,63}$', 'once'))
    praxo.correlation.invalid('ref type not in frozen enum');
end
if ~isempty(expected_types) && ~any(strcmp(expected_types, rtype))
    praxo.correlation.invalid('ref type not allowed for this field or edge');
end
rid = value.id;
if ~ischar(rid) || isempty(rid) || ~isrow(rid) || ~strcmp(rid, strtrim(rid)) || ...
        numel(rid) > 256 || praxo.correlation.corr_helper('has_control', rid)
    praxo.correlation.invalid('ref id invalid');
end
result = struct('source', source, 'type', rtype, 'id', rid);
if isfield(value, 'version')
    version = value.version;
    if ~ischar(version) || isempty(version) || ~isrow(version) || ...
            numel(version) > 64 || praxo.correlation.corr_helper('has_control', version)
        praxo.correlation.invalid('ref version invalid');
    end
    result.version = version;
end
verified = false;
if isfield(value, 'verified')
    if ~islogical(value.verified) || ~isscalar(value.verified)
        praxo.correlation.invalid('ref verified must be a boolean');
    end
    verified = value.verified;
end
if untrusted
    verified = false;
end
result.verified = logical(verified);
end
