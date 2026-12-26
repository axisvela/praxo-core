function manager = delegation04_manager(root, options)
if nargin < 2
    options = struct();
end
manager = praxo.contract04.delegation_manager(root, options);
end
