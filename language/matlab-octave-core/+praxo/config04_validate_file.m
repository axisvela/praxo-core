function diagnostics = config04_validate_file(path, host_allow_no_policy)
if nargin < 2
    host_allow_no_policy = false;
end
diagnostics = praxo.config04_validate(fileread(path), host_allow_no_policy);
end
