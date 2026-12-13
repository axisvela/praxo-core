function out = portable_config_append(out, stage, code, path, message)
item = portable_config_diagnostic(stage, code, path, message);
if isempty(out)
    out = item;
else
    out(end + 1) = item;
end
end
