function item = portable_config_diagnostic(stage, code, path, message)
item = struct();
item.stage = stage;
item.code = code;
item.path = path;
item.message = message;
end
