function invalid(detail)
if nargin < 1 || isempty(detail)
    detail = 'correlation invalid';
end
error('praxo:AGENT_CORRELATION_INVALID', '%s', detail);
end
