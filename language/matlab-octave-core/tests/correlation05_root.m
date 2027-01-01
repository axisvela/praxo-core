function root = correlation05_root()
root = '';
env = getenv('PRAXO_SPEC_ROOT');
if ~isempty(env) && exist(fullfile(env, 'contract-0.5.0', 'profile.json'), 'file') == 2
    root = env;
    return;
end
probes = {pwd()};
here = fileparts(mfilename('fullpath'));
probes{end + 1} = here;
directory = here;
for level = 1:6
    directory = fileparts(directory);
    if isempty(directory)
        break;
    end
    probes{end + 1} = directory;
end
for index = 1:numel(probes)
    candidate = fullfile(probes{index}, 'spec');
    if exist(fullfile(candidate, 'contract-0.5.0', 'profile.json'), 'file') == 2
        root = candidate;
        return;
    end
end
error('praxo:correlation05', 'unable to locate spec/contract-0.5.0 fixtures');
end
