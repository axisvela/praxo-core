function result = add_domain_ref(snapshot, ref, untrusted)
if nargin < 3 || isempty(untrusted)
    untrusted = false;
end
result = praxo.correlation.validate_snapshot(snapshot, false);
item = praxo.correlation.validate_ref(ref, {}, untrusted);
if ~isfield(result, 'domainRefs')
    refs = {};
else
    refs = result.domainRefs;
end
for index = 1:numel(refs)
    if praxo.correlation.corr_helper('ref_key_equal', refs{index}, item)
        refs{index}.verified = refs{index}.verified && item.verified;
        result.domainRefs = refs;
        result = praxo.correlation.validate_snapshot(result, false);
        return;
    end
end
if numel(refs) >= 32
    praxo.correlation.invalid('domainRefs limit reached');
end
refs{end + 1} = item;
result.domainRefs = refs;
result = praxo.correlation.validate_snapshot(result, false);
end
