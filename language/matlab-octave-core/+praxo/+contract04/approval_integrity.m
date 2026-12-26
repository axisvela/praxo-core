function [ok, message] = approval_integrity(call, original_name, original_args)
ok = strcmp(call.name, original_name) && ...
    strcmp(praxo.encode_json(call.arguments), original_args);
message = '';
if ok
    return;
end
if ~strcmp(call.name, original_name)
    message = 'tool changed after approval';
else
    message = 'arguments changed after approval';
end
end
