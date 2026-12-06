function varargout = candidate_registry(action, varargin)
persistent records
if isempty(records)
    records = {};
end
switch action
    case 'put'
        record = varargin{1};
        token = sprintf('E%d', numel(records) + 1);
        record.token = token;
        records{end + 1} = record;
        varargout{1} = token;
    case 'get'
        token = varargin{1};
        varargout{1} = [];
        for i = 1:numel(records)
            if strcmp(records{i}.token, token)
                varargout{1} = records{i};
                return;
            end
        end
    otherwise
        error('praxo:candidate', 'unknown candidate registry action');
end
end
