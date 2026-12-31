function result = add_causal_link(snapshot, link, untrusted)
if nargin < 3 || isempty(untrusted)
    untrusted = false;
end
result = praxo.correlation.validate_snapshot(snapshot, false);
item = praxo.correlation.validate_link(link, untrusted);
if ~isfield(result, 'causalLinks')
    links = {};
else
    links = result.causalLinks;
end
for index = 1:numel(links)
    if praxo.correlation.corr_helper('link_key_equal', links{index}, item)
        result = praxo.correlation.validate_snapshot(result, false);
        return;
    end
end
if numel(links) >= 16
    praxo.correlation.invalid('causalLinks limit reached');
end
links{end + 1} = item;
result.causalLinks = links;
result = praxo.correlation.validate_snapshot(result, false);
end
