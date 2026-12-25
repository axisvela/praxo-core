function varargout = contract04_governance(action, value)
switch action
    case 'vectors'
        report = praxo.contract04.governance_runner('vectors', value);
        varargout{1} = report;
    case 'vector'
        result = praxo.contract04.governance_runner('vector', value);
        varargout{1} = result;
    case 'problems'
        problems = praxo.contract04.governance_runner('problems', value{1}, value{2});
        varargout{1} = problems;
    otherwise
        error('praxo:contract04', 'unknown contract04 governance action');
end
end
