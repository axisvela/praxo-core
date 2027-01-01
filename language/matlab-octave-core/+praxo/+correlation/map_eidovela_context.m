function result = map_eidovela_context(record, profile)
if ~isstruct(record) || ~isscalar(record)
    praxo.correlation.invalid('EIDOVELA verified context must be an object');
end
if ~ischar(profile) || ~any(strcmp(profile, {'v2', 'v3'}))
    praxo.correlation.invalid('EIDOVELA profile must be v2 or v3');
end
if ~isfield(record, 'issuer')
    praxo.correlation.invalid('EIDOVELA issuer must be a non-empty trimmed string');
end
issuer = praxo.correlation.corr_helper('text', record.issuer, 'EIDOVELA issuer');
if ~isfield(record, 'subjectRef')
    praxo.correlation.invalid('EIDOVELA verified context requires subjectRef');
end
subject = record.subjectRef;
if isstruct(subject) && isscalar(subject)
    if ~isfield(subject, 'id')
        praxo.correlation.invalid('EIDOVELA subjectRef.id must be a non-empty trimmed string');
    end
    subject_id = praxo.correlation.corr_helper('text', subject.id, ...
        'EIDOVELA subjectRef.id');
elseif ischar(subject)
    subject_id = praxo.correlation.corr_helper('text', subject, 'EIDOVELA subjectRef');
else
    praxo.correlation.invalid('EIDOVELA verified context requires subjectRef');
end
if strcmp(profile, 'v3')
    if isfield(record, 'tenant_id')
        praxo.correlation.invalid('EIDOVELA v3 uses namespace, not legacy tenant_id');
    end
    if ~isfield(record, 'namespace')
        praxo.correlation.invalid('EIDOVELA v3 namespace must be a non-empty trimmed string');
    end
    namespace = praxo.correlation.corr_helper('text', record.namespace, ...
        'EIDOVELA v3 namespace');
else
    namespace = [];
end
if ischar(namespace) && ~isempty(namespace)
    namespace_part = namespace;
else
    namespace_part = '-';
end
composite_id = [issuer ':' namespace_part ':' subject_id];
verified = false;
if isfield(record, 'verified')
    verified = record.verified;
end
principal_input = struct('id', composite_id, 'version', profile, ...
    'verified', verified);
principal_ref = praxo.correlation.map_ref('eidovela', 'verifiedContext', ...
    principal_input, false);
result = struct('profile', profile, 'issuer', issuer, ...
    'principalRef', principal_ref, 'namespace', namespace);
if strcmp(profile, 'v2') && isfield(record, 'tenant_id')
    raw = record.tenant_id;
    if ~ischar(raw) || isempty(strtrim(raw))
        praxo.correlation.invalid('EIDOVELA raw tenant_id invalid');
    end
    result.rawTenantClaim = raw;
end
end
