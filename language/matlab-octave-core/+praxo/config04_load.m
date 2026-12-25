function result = config04_load(data, bindings, options)
if nargin < 2 || isempty(bindings)
    bindings = struct();
end
if nargin < 3
    options = [];
end
result = praxo.contract04.config_loader(data, bindings, options);
end
