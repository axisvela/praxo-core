function diagnostics = config04_validate(data, host_allow_no_policy)
if nargin < 2
    host_allow_no_policy = false;
end
[diagnostics, ~] = praxo.contract04.config_validate(data, host_allow_no_policy);
end
