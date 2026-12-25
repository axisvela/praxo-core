function varargout = config_activation(action, varargin)
switch action
    case 'open'
        varargout{1} = open_mcp(varargin{1}, varargin{2}, varargin{3});
    case 'install'
        [varargout{1}, varargout{2}] = install_extensions(varargin{1}, ...
            varargin{2}, varargin{3}, varargin{4}, varargin{5}, varargin{6});
    otherwise
        error('praxo:contract04', 'unknown config activation action');
end
end

function failure = open_mcp(pending, lifecycle, opts)
failure = [];
for index = 1:numel(pending)
    entry = pending{index};
    if entry.borrowed || isempty(entry.open)
        continue;
    end
    if cancelled(opts.cancel)
        failure = praxo.contract04.diag('binding', 'CONFIG_BINDING_UNRESOLVED', ...
            entry.path, 'candidate preparation was canceled');
        return;
    end
    try
        resource = entry.open();
    catch
        resource = [];
    end
    if isempty(resource)
        failure = praxo.contract04.diag('binding', 'CONFIG_BINDING_UNRESOLVED', ...
            entry.path, 'candidate MCP transport preparation failed');
        return;
    end
    closer = extract_closer(resource);
    if isempty(closer)
        failure = praxo.contract04.diag('binding', 'CONFIG_BINDING_UNRESOLVED', ...
            entry.path, 'candidate MCP transport has no close operation');
        return;
    end
    lifecycle.addOwned(entry.path, closer);
end
end

function closer = extract_closer(resource)
closer = [];
if isa(resource, 'function_handle')
    closer = resource;
    return;
end
if isstruct(resource) && isscalar(resource) && isfield(resource, 'close') && ...
        isa(resource.close, 'function_handle')
    close_fn = resource.close;
    closer = @() close_fn();
end
end

function [report, failure] = install_extensions(pending, installer, bindings, ...
    lifecycle, opts, report)
failure = [];
for index = 1:numel(pending)
    entry = pending{index};
    if cancelled(opts.cancel)
        failure = praxo.contract04.diag('binding', 'CONFIG_BINDING_UNRESOLVED', ...
            {'extensions'}, 'candidate preparation was canceled');
        return;
    end
    if entry.legacy
        try
            bindings.extension(entry.id, entry.config);
        catch
            failure = praxo.contract04.diag('binding', 'CONFIG_EXTENSION_UNRESOLVED', ...
                {'extensions'}, 'extension binding is not supplied by the host');
            return;
        end
        report.extensions{end + 1} = entry.id;
        continue;
    end
    install_failed = false;
    try
        installed = installer.install(entry.plan);
    catch
        install_failed = true;
        installed = [];
    end
    if install_failed || isempty(installed)
        failure = praxo.contract04.diag('binding', 'CONFIG_EXTENSION_UNRESOLVED', ...
            {'extensions'}, 'extension installation is not supplied by the host');
        return;
    end
    cleanup_fn = installer.cleanup;
    lifecycle.addOwned({'extensions'}, @() cleanup_fn(installed));
    activate_failed = false;
    try
        activated = installer.activate(installed);
        if islogical(activated) && isscalar(activated) && ~activated
            activate_failed = true;
        end
    catch
        activate_failed = true;
    end
    if activate_failed
        failure = praxo.contract04.diag('binding', 'CONFIG_EXTENSION_UNRESOLVED', ...
            {'extensions'}, 'extension activation is not supplied by the host');
        return;
    end
    report.extensions{end + 1} = entry.id;
end
end

function tf = cancelled(token)
tf = false;
if isempty(token)
    return;
end
if isa(token, 'function_handle')
    try
        tf = logical(token());
    catch
        tf = false;
    end
elseif isstruct(token) && isfield(token, 'cancelled') && ...
        isa(token.cancelled, 'function_handle')
    try
        tf = logical(token.cancelled());
    catch
        tf = false;
    end
elseif islogical(token) && isscalar(token)
    tf = token;
end
end
