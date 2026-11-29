function result = resolve_path(value)
path = strrep(value, '\', '/');
if ispc && numel(path) >= 3 && path(2) == ':' && path(3) ~= '/'
    error('praxo:policy', 'POLICY_ERROR');
end
if ~is_absolute(path)
    path = [strrep(pwd, '\', '/') '/' path];
end
result = resolve_impl(path, 0);
result = strrep(result, '\', '/');
if ispc
    result = lower(result);
end
end

function result = resolve_impl(path, depth)
path = strrep(path, '\', '/');
if depth > 64
    error('praxo:policy', 'POLICY_ERROR');
end
if path_exists(path)
    result = canonical_existing(path);
    return;
end
target = symlink_target(path);
if ~isempty(target)
    target = strrep(target, '\', '/');
    if ~is_absolute(target)
        target = [parent_path(path) '/' target];
    end
    result = resolve_impl(target, depth + 1);
    return;
end
parent = parent_path(path);
if isempty(parent) || strcmp(parent, path)
    result = path;
    return;
end
if numel(path) <= numel(parent)
    result = path;
    return;
end
base = path(numel(parent) + 2:end);
resolved_parent = resolve_impl(parent, depth + 1);
result = [resolved_parent '/' base];
end

function result = canonical_existing(path)
result = '';
try
    file = javaObject('java.io.File', path);
    return_value = char(file.getCanonicalPath());
    if ~isempty(return_value)
        result = return_value;
        return;
    end
catch
end
try
    candidate = canonicalize_file_name(path);
    if ~isempty(candidate)
        result = candidate;
        return;
    end
catch
end
error('praxo:policy', 'POLICY_ERROR');
end

function result = path_exists(path)
result = false;
try
    file = javaObject('java.io.File', path);
    result = logical(file.exists());
    return;
catch
end
if exist('OCTAVE_VERSION', 'builtin')
    result = exist(path, 'file') ~= 0;
end
end

function result = symlink_target(path)
result = '';
try
    file = javaObject('java.io.File', path);
    link = file.toPath();
    if logical(javaMethod('isSymbolicLink', 'java.nio.file.Files', link))
        target = javaMethod('readSymbolicLink', 'java.nio.file.Files', link);
        result = char(target.toString());
        return;
    end
catch
end
[info, err] = lstat_safe(path);
if err == 0 && isfield(info, 'mode') && bitand(info.mode, 40960) == 40960
    try
        result = readlink(path);
    catch
        result = '';
    end
end
end

function [info, err] = lstat_safe(path)
info = struct();
err = 1;
if exist('OCTAVE_VERSION', 'builtin')
    [info, err] = lstat(path);
end
end

function result = is_absolute(path)
result = ~isempty(path) && (path(1) == '/' || (numel(path) >= 3 && path(2) == ':' && path(3) == '/'));
end

function result = parent_path(path)
index = find(path == '/', 1, 'last');
if isempty(index)
    result = '';
elseif index == 1
    result = '/';
elseif index == 3 && numel(path) >= 3 && path(2) == ':'
    result = path(1:3);
else
    result = path(1:index - 1);
end
end
