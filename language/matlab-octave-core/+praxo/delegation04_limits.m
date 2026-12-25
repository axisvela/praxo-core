function limits = delegation04_limits(varargin)
if nargin == 4
    values = cell(1, 4);
    for index = 1:4
        values{index} = praxo.contract04.delegation_input('int', varargin{index});
    end
    limits = struct('childRuns', values{1}, 'modelCalls', values{2}, ...
        'toolCalls', values{3}, 'maxDepth', values{4});
    return;
end
if nargin == 2
    action = varargin{1};
    data = varargin{2};
    if strcmp(action, 'json')
        limits = praxo.contract04.delegation_input('limits', data);
        return;
    end
    if strcmp(action, 'root')
        limits = praxo.contract04.delegation_input('root', data);
        return;
    end
    error('praxo:delegation', 'input-denied');
end
if nargin == 1
    limits = praxo.contract04.delegation_input('limits', varargin{1});
    return;
end
error('praxo:delegation', 'input-denied');
end
