function value = candidate_all_registered_tools(options)
if ~isstruct(options) || ~isscalar(options)
    praxo.candidate_error('AGENT_INVALID_OPTIONS', 'run.validate', ...
        'candidate: options required');
end
tools = {};
if isfield(options, 'tools')
    tools = options.tools;
end
names = praxo.candidate_tool_names(tools);
options.scope = names;
options.allowAllTools = false;
options.registeredSnapshot = names;
options.toolSnapshot = praxo.CandidateInternal.snapshot_tools(tools);
value = options;
end
