function result = validate(snapshot, untrusted)
if nargin < 2
    untrusted = false;
end
result = praxo.correlation.validate_snapshot(snapshot, untrusted);
end
