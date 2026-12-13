function tf = portable_config_nonempty(value)
tf = ischar(value) && ~isempty(value);
end
