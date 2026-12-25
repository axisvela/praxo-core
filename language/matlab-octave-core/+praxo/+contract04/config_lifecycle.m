function lifecycle = config_lifecycle(cleanup_timeout)
if nargin < 1 || isempty(cleanup_timeout)
    cleanup_timeout = 1.0;
end
if ~isnumeric(cleanup_timeout) || ~isscalar(cleanup_timeout) || ...
        ~isreal(cleanup_timeout) || ~isfinite(cleanup_timeout) || cleanup_timeout <= 0
    error('praxo:contract04', 'cleanup timeout must be positive and finite');
end
entries = {};
released = false;
diagnostics = struct('stage', {}, 'code', {}, 'path', {}, 'message', {});
lifecycle = struct('addOwned', @add_owned, 'release', @release, ...
    'closedCount', @closed_count, 'entryCount', @entry_count);

    function identifier = add_owned(path, closer)
        if released
            error('praxo:contract04', 'candidate cleanup has already started');
        end
        if ~isa(closer, 'function_handle')
            error('praxo:contract04', 'owned resource requires a closer');
        end
        entries{end + 1} = struct('path', {path}, 'closer', closer, 'closed', false);
        identifier = numel(entries);
    end

    function result = release()
        if ~released
            released = true;
            collected = struct('stage', {}, 'code', {}, 'path', {}, 'message', {});
            for index = numel(entries):-1:1
                entry = entries{index};
                if entry.closed
                    continue;
                end
                entries{index}.closed = true;
                started = tic;
                failure = false;
                try
                    entry.closer();
                catch
                    failure = true;
                end
                elapsed = toc(started);
                if failure || elapsed > cleanup_timeout
                    if elapsed > cleanup_timeout
                        code = 'CONFIG_CLEANUP_INCOMPLETE';
                    else
                        code = 'CONFIG_CLEANUP_FAILED';
                    end
                    item = praxo.contract04.diag('binding', code, entry.path, ...
                        'candidate resource cleanup did not complete successfully');
                    if isempty(collected)
                        collected = item;
                    else
                        collected(end + 1) = item;
                    end
                end
            end
            diagnostics = collected;
        end
        result = diagnostics;
    end

    function count = closed_count()
        count = 0;
        for index = 1:numel(entries)
            if entries{index}.closed
                count = count + 1;
            end
        end
    end

    function count = entry_count()
        count = numel(entries);
    end
end
