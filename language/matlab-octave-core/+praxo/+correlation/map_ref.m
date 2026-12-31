function ref = map_ref(product, kind, record, trusted)
if nargin < 4 || isempty(trusted)
    trusted = false;
end
if ~islogical(trusted) || ~isscalar(trusted)
    trusted = logical(trusted);
end
if ~ischar(product) || ~ischar(kind)
    praxo.correlation.invalid('product and kind must be strings');
end
core_type = product_type(product, kind);
if ~isstruct(record) || ~isscalar(record)
    praxo.correlation.invalid('product record must be an object');
end
if ~isfield(record, 'id')
    praxo.correlation.invalid('id must be a non-empty trimmed string');
end
identifier = praxo.correlation.corr_helper('text', record.id, 'id');
ref = struct('source', product, 'type', core_type, 'id', identifier);
if isfield(record, 'version')
    ref.version = praxo.correlation.corr_helper('text', record.version, 'version');
end
if isfield(record, 'verified')
    if ~islogical(record.verified) || ~isscalar(record.verified)
        praxo.correlation.invalid('verified must be boolean');
    end
end
verified = false;
if trusted && isfield(record, 'verified')
    verified = record.verified;
end
ref.verified = logical(verified);
ref = praxo.correlation.validate_ref(ref, {core_type}, ~trusted);
end

function core_type = product_type(product, kind)
switch product
    case 'nomivela'
        switch kind
            case 'registryAgent'
                core_type = 'registryAgent';
            case 'namespace'
                core_type = 'namespace';
            case 'instance'
                core_type = 'instance';
            case 'evidence'
                core_type = 'external';
            otherwise
                core_type = missing_kind(product, kind);
        end
    case 'eidovela'
        if strcmp(kind, 'verifiedContext')
            core_type = 'principal';
        else
            core_type = missing_kind(product, kind);
        end
    case 'symbivela'
        switch kind
            case 'approval'
                core_type = 'approval';
            case 'humanDecision'
                core_type = 'humanDecision';
            otherwise
                core_type = missing_kind(product, kind);
        end
    case 'rheovela'
        switch kind
            case 'process'
                core_type = 'process';
            case 'event'
                core_type = 'event';
            otherwise
                core_type = missing_kind(product, kind);
        end
    case 'aegivela'
        switch kind
            case 'policyEvaluation'
                core_type = 'policyEvaluation';
            case 'policyDecision'
                core_type = 'policyDecision';
            case 'approval'
                core_type = 'approval';
            case 'grant'
                core_type = 'grant';
            case 'evidence'
                core_type = 'external';
            otherwise
                core_type = missing_kind(product, kind);
        end
    case 'harmovela'
        switch kind
            case 'envelope'
                core_type = 'correlation';
            case 'event'
                core_type = 'event';
            otherwise
                core_type = missing_kind(product, kind);
        end
    case 'kelivela'
        switch kind
            case 'sandbox'
                core_type = 'sandbox';
            case 'operation'
                core_type = 'operation';
            otherwise
                core_type = missing_kind(product, kind);
        end
    case 'ontovela'
        switch kind
            case 'twin'
                core_type = 'twin';
            case 'assertion'
                core_type = 'assertion';
            case 'snapshot'
                core_type = 'snapshot';
            case 'effect'
                core_type = 'effect';
            case 'receipt'
                core_type = 'receipt';
            otherwise
                core_type = missing_kind(product, kind);
        end
    otherwise
        praxo.correlation.invalid(['unknown product: ' product]);
        core_type = '';
end
end

function core_type = missing_kind(product, kind)
praxo.correlation.invalid(['unknown ' product ' mapping kind: ' kind]);
core_type = '';
end
