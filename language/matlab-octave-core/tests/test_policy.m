function test_policy()
root = fileparts(fileparts(fileparts(fileparts(mfilename('fullpath')))));
document = praxo.parse_json(fileread(fullfile(root, 'spec', 'vectors', 'policy.json')));
vectors = praxo.json_field(document, 'vectors');
original_directory = pwd;
vector_directory = tempname();
mkdir(vector_directory);
cleanup = onCleanup(@() cleanup_vectors(original_directory, vector_directory));
cd(vector_directory);
missing = fullfile(vector_directory, 'missing');
assert(strcmp(praxo.resolve_path([missing '/./child']), praxo.resolve_path([missing '/child'])), ...
    'policy missing path dot component was not normalized');
assert(strcmp(praxo.resolve_path([missing '/nested/../child']), praxo.resolve_path([missing '/child'])), ...
    'policy missing path parent component was not normalized');
missing_checker = praxo.path_checker(struct('root', [missing '/./child'], 'access', 'readwrite'));
assert(praxo.path_allowed(missing_checker, [missing '/child/new.txt'], 'write'), ...
    'policy equivalent missing grant root was denied');
missing_checker = praxo.path_checker(struct('root', missing, 'access', 'readwrite'));
assert(~praxo.path_allowed(missing_checker, [missing '/../outside/new.txt'], 'write'), ...
    'policy missing root parent escape was allowed');
for i = 1:numel(vectors.value)
    id = field_value(vectors.value{i}, 'id', 'unknown');
    input = praxo.json_field(vectors.value{i}, 'input');
    expect = praxo.json_field(vectors.value{i}, 'expect');
    directories = praxo.json_field(input, 'makeDirs');
    for j = 1:numel(directories.value)
        directory = directories.value{j}.value;
        if exist(directory, 'dir') ~= 7, mkdir(directory); end
    end
    raw_grants = praxo.json_field(input, 'grants');
    grants = [];
    for j = 1:numel(raw_grants.value)
        grants(j).root = field_value(raw_grants.value{j}, 'root', '');
        grants(j).access = field_value(raw_grants.value{j}, 'access', 'read');
    end
    target = field_value(input, 'target', '');
    need = field_value(input, 'need', 'read');
    expected_error = false;
    [error_node, found] = praxo.json_field(expect, 'error');
    if found, expected_error = error_node.value; end
    if expected_error
        failed = false;
        try
            checker = praxo.path_checker(grants);
            praxo.path_check(checker, target, need);
        catch
            failed = true;
        end
        assert(failed, sprintf('%s: expected POLICY_ERROR (target=%s, need=%s)', id, target, need));
    else
        checker = praxo.path_checker(grants);
        decision = praxo.path_check(checker, target, need);
        allowed = field_value(expect, 'allowed', false);
        assert(decision.allowed == allowed, ...
            sprintf('%s: target=%s, resolved=%s, need=%s, expected allowed=%d, actual=%d (%s)', ...
            id, target, praxo.resolve_path(target), need, allowed, decision.allowed, decision.reason));
    end
end
checker = praxo.path_checker(struct('root', 'allowed', 'access', 'read'));
paths = {'../allowed/secret', '../../allowed/secret', 'x/../../allowed/secret', '..\allowed\secret'};
for i = 1:numel(paths)
    assert(~praxo.path_allowed(checker, paths{i}, 'read'));
end
assert(praxo.path_allowed(checker, 'allowed/sub/../secret', 'read'));
assert(strcmp(praxo.normalize_path('../../a/../b'), '../../b'));
assert(strcmp(praxo.normalize_path('/../../allowed'), '/allowed'));
parent = praxo.path_checker(struct('root', '../allowed', 'access', 'read'));
assert(praxo.path_allowed(parent, '../allowed/secret', 'read'));
assert(~praxo.path_allowed(parent, 'allowed/secret', 'read'));
empty_rejected = false;
try
    praxo.path_checker(struct('root', '', 'access', 'read'));
catch
    empty_rejected = true;
end
assert(empty_rejected, 'policy empty root was accepted');
current_checker = praxo.path_checker(struct('root', '.', 'access', 'read'));
assert(praxo.path_allowed(current_checker, 'inside/file', 'read'));
assert(~praxo.path_allowed(current_checker, '/outside', 'read'));
if ~ispc
    root_checker = praxo.path_checker(struct('root', '/', 'access', 'read'));
    assert(praxo.path_allowed(root_checker, '/outside', 'read'));
end
if ispc
    rejected = false;
    try
        drive = praxo.path_checker(struct('root', 'allowed', 'access', 'read'));
        praxo.path_check(drive, 'C:evil.txt', 'read');
    catch
        rejected = true;
    end
    assert(rejected);
end
tmp = tempname();
mkdir(tmp);
mkdir(fullfile(tmp, 'root'));
mkdir(fullfile(tmp, 'outside'));
mkdir(fullfile(tmp, 'outside', 'subdir'));
fid = fopen(fullfile(tmp, 'outside', 'secret.txt'), 'w');
fputs(fid, 'secret');
fclose(fid);
link_path = fullfile(tmp, 'root', 'link');
outside_path = fullfile(tmp, 'outside', 'subdir');
made = false;
if ispc
    command = ['cmd /c mklink /J "' strrep(link_path, '/', '\') '" "' strrep(outside_path, '/', '\') '" >NUL'];
    [status, ~] = system(command);
    made = (status == 0);
else
    [status, ~] = system(['ln -s "' outside_path '" "' link_path '"']);
    made = (status == 0);
end
if made
    linked_checker = praxo.path_checker(struct('root', fullfile(tmp, 'root'), 'access', 'readwrite'));
    if ~ispc
        decision = praxo.path_check(linked_checker, fullfile(link_path, '..', 'secret.txt'), 'read');
        assert(~decision.allowed, 'policy link parent escape was allowed');
    end
    decision = praxo.path_check(linked_checker, fullfile(link_path, 'new.txt'), 'write');
    assert(~decision.allowed, 'policy missing target through link was allowed');
    if ~ispc
        dangling = fullfile(tmp, 'root', 'dangling');
        [status, ~] = system(['ln -s "' fullfile(tmp, 'outside', 'new.txt') '" "' dangling '"']);
        if status == 0
            decision = praxo.path_check(linked_checker, dangling, 'write');
            assert(~decision.allowed, 'policy dangling link escape was allowed');
        else
            fprintf('dangling link test skipped: link creation unavailable\n');
        end
    end
else
    fprintf('policy link test skipped: link creation unavailable\n');
end
if made
    if ispc
        system(['cmd /c rmdir "' strrep(link_path, '/', '\') '" >NUL']);
    else
        system(['rm -f "' link_path '"']);
    end
end
if exist('dangling', 'var')
    system(['rm -f "' dangling '"']);
end
rmdir(tmp, 's');
disp('test_policy passed');
end

function cleanup_vectors(original_directory, vector_directory)
cd(original_directory);
rmdir(vector_directory, 's');
end

function value = field_value(node, key, fallback)
[item, found] = praxo.json_field(node, key);
if found, value = item.value; else, value = fallback; end
end
