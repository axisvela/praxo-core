function conflict(detail)
if nargin < 1 || isempty(detail)
    detail = 'correlation conflict';
end
error('praxo:AGENT_CORRELATION_CONFLICT', '%s', detail);
end
