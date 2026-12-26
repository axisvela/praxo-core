function varargout = node(action, varargin)
switch action
    case 'kind'
        varargout{1} = varargin{1}.kind;
    case 'field'
        [varargout{1}, varargout{2}] = field_of(varargin{1}, varargin{2});
    case 'get'
        [value, found] = field_of(varargin{1}, varargin{2});
        if ~found
            value = [];
        end
        varargout{1} = value;
    case 'has'
        [~, found] = field_of(varargin{1}, varargin{2});
        varargout{1} = found;
    case 'keys'
        subject = varargin{1};
        if is_kind(subject, 'object')
            varargout{1} = subject.value(:, 1);
        else
            varargout{1} = {};
        end
    case 'set'
        varargout{1} = set_field(varargin{1}, varargin{2}, varargin{3});
    case 'array'
        subject = varargin{1};
        if is_kind(subject, 'array')
            varargout{1} = subject.value;
        else
            varargout{1} = {};
        end
    case 'string'
        subject = varargin{1};
        if is_kind(subject, 'string')
            varargout{1} = subject.value;
        else
            varargout{1} = '';
        end
    case 'number'
        subject = varargin{1};
        if is_kind(subject, 'number')
            varargout{1} = subject.value;
        else
            varargout{1} = NaN;
        end
    case 'bool'
        subject = varargin{1};
        if is_kind(subject, 'boolean')
            varargout{1} = subject.value;
        else
            varargout{1} = false;
        end
    case 'equal'
        varargout{1} = praxo.json_equal(varargin{1}, varargin{2});
    case 'copy'
        varargout{1} = copy_node(varargin{1});
    case 'empty_object'
        varargout{1} = struct('kind', 'object', 'value', {cell(0, 2)});
    case 'empty_array'
        varargout{1} = struct('kind', 'array', 'value', {{}});
    case 'make_string'
        varargout{1} = struct('kind', 'string', 'value', varargin{1});
    case 'make_number'
        varargout{1} = struct('kind', 'number', 'value', varargin{1});
    case 'make_bool'
        varargout{1} = struct('kind', 'boolean', 'value', varargin{1});
    case 'make_null'
        varargout{1} = struct('kind', 'null', 'value', []);
    otherwise
        error('praxo:contract04', 'unknown node action');
end
end

function tf = is_kind(subject, kind)
tf = isstruct(subject) && isscalar(subject) && isfield(subject, 'kind') && ...
    isfield(subject, 'value') && ischar(subject.kind) && strcmp(subject.kind, kind);
end

function [value, found] = field_of(subject, key)
value = [];
found = false;
if ~is_kind(subject, 'object') || ~ischar(key)
    return;
end
for index = 1:size(subject.value, 1)
    if strcmp(subject.value{index, 1}, key)
        value = subject.value{index, 2};
        found = true;
        return;
    end
end
end

function subject = set_field(subject, key, value)
if ~is_kind(subject, 'object')
    subject = struct('kind', 'object', 'value', {cell(0, 2)});
end
for index = 1:size(subject.value, 1)
    if strcmp(subject.value{index, 1}, key)
        subject.value{index, 2} = value;
        return;
    end
end
subject.value(end + 1, :) = {key, value};
end

function out = copy_node(subject)
if ~isstruct(subject) || ~isscalar(subject) || ~isfield(subject, 'kind')
    out = subject;
    return;
end
switch subject.kind
    case 'object'
        items = cell(size(subject.value));
        for index = 1:size(subject.value, 1)
            items{index, 1} = subject.value{index, 1};
            items{index, 2} = copy_node(subject.value{index, 2});
        end
        out = struct('kind', 'object', 'value', {items});
    case 'array'
        items = cell(1, numel(subject.value));
        for index = 1:numel(subject.value)
            items{index} = copy_node(subject.value{index});
        end
        out = struct('kind', 'array', 'value', {items});
    otherwise
        out = subject;
end
end
