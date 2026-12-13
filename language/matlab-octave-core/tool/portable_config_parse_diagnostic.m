function diagnostics = portable_config_parse_diagnostic(identifier)
code = 'CONFIG_JSON_INVALID';
if strcmp(identifier, 'portable:utf8')
    code = 'CONFIG_JSON_INVALID_UTF8';
elseif strcmp(identifier, 'portable:duplicate')
    code = 'CONFIG_JSON_DUPLICATE_KEY';
elseif strcmp(identifier, 'portable:trailing')
    code = 'CONFIG_JSON_TRAILING';
elseif strcmp(identifier, 'portable:not_object')
    code = 'CONFIG_JSON_NOT_OBJECT';
end
diagnostics = portable_config_diagnostic('parse', code, {}, 'invalid configuration');
end
