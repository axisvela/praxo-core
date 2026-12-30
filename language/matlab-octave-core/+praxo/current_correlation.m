function value = current_correlation()
global PRAXO_EXECUTION_CORRELATION
value = [];
if ~isempty(PRAXO_EXECUTION_CORRELATION) && isstruct(PRAXO_EXECUTION_CORRELATION)
    value = PRAXO_EXECUTION_CORRELATION;
end
end
