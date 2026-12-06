function entry = candidate_catalog(code)
switch code
    case 'AGENT_MAX_STEPS'
        entry = mk('resource', {'run.execute'});
    case 'AGENT_MAX_TOKENS'
        entry = mk('resource', {'run.execute'});
    case 'AGENT_APPROVAL_DENIED'
        entry = mk('governance', {'approval.decide', 'tool.authorize'});
    case 'AGENT_INTERRUPT_UNHANDLED'
        entry = mk('configuration', {'approval.decide'});
    case 'AGENT_CONTEXT_BUDGET'
        entry = mk('resource', {'context.prepare'});
    case 'AGENT_SUBAGENT_UPDATE_UNSUPPORTED'
        entry = mk('lifecycle', {'subagent.update'});
    case 'AGENT_RUBRIC_FAILED'
        entry = mk('governance', {'evaluation.grade'});
    case 'AGENT_INTERRUPT_DECISION_INVALID'
        entry = mk('governance', {'approval.decide'});
    case 'AGENT_MODEL_CALL_LIMIT'
        entry = mk('resource', {'model.generate', 'model.stream'});
    case 'AGENT_TOOL_CALL_LIMIT'
        entry = mk('resource', {'tool.invoke'});
    case 'AGENT_STRUCTURED_OUTPUT'
        entry = mk('model', {'model.generate', 'model.stream', 'middleware.invoke'});
    case 'AGENT_TOOL_NOT_SELECTED'
        entry = mk('governance', {'tool.authorize'});
    case 'CHECKPOINT_TYPE_NOT_ALLOWED'
        entry = mk('governance', {'checkpoint.decode'});
    case 'HTTP_BODY_TOO_LARGE'
        entry = mk('resource', {'http.read'});
    case 'PLUGIN_NOT_ACTIVE'
        entry = mk('lifecycle', {'plugin.transition'});
    case 'PLUGIN_INVALID_TRANSITION'
        entry = mk('lifecycle', {'plugin.transition'});
    case 'PLUGIN_DRAIN_TIMEOUT'
        entry = mk('lifecycle', {'plugin.drain'});
    case 'PLUGIN_DRAIN_CANCELED'
        entry = mk('lifecycle', {'plugin.drain'});
    case 'PLUGIN_INFLIGHT_UNDERFLOW'
        entry = mk('internal', {'plugin.release'});
    case 'AGENT_ABORTED'
        entry = mk('lifecycle', {'run.execute'});
    case 'AGENT_CANCELLED'
        entry = mk('lifecycle', {'run.execute', 'model.generate', 'model.stream', 'tool.invoke'});
    case 'AGENT_INVALID_OPTIONS'
        entry = mk('configuration', {'run.validate'});
    case 'AGENT_POLICY_DENIED'
        entry = mk('governance', {'policy.authorize'});
    case 'AGENT_TOOL_NOT_ALLOWED'
        entry = mk('governance', {'tool.authorize'});
    case 'POLICY_ERROR'
        entry = mk('governance', {'policy.authorize', 'run.validate'});
    case 'TOOL_NOT_FOUND'
        entry = mk('tool', {'tool.resolve'});
    case 'AGENT_MIDDLEWARE'
        entry = mk('internal', {'middleware.invoke'});
    case 'AGENT_STREAM'
        entry = mk('lifecycle', {'model.stream', 'stream.deliver'});
    case 'MODEL_CONFIG'
        entry = mk('configuration', {'run.validate'});
    case 'MODEL_HTTP'
        entry = mk('transport', {'model.generate', 'model.stream'});
    case 'MODEL_RESPONSE'
        entry = mk('model', {'model.generate', 'model.stream'});
    case 'MODEL_STREAM'
        entry = mk('model', {'model.stream'});
    case 'TOOL_RESULT'
        entry = mk('tool', {'tool.result'});
    case 'AGENT_OFFLOAD'
        entry = mk('internal', {'tool.result'});
    case 'PRAXO_ERROR'
        entry = mk('internal', {'run.execute'});
    case 'CHECKPOINT_ERROR'
        entry = mk('lifecycle', {'checkpoint.store'});
    case 'PLUGIN_INVALID_MANIFEST'
        entry = mk('configuration', {'plugin.validate'});
    case 'MCP_ERROR'
        entry = mk('transport', {'mcp.call'});
    case 'MCP_PROTOCOL'
        entry = mk('transport', {'mcp.call'});
    case 'MCP_TRANSPORT'
        entry = mk('transport', {'mcp.call'});
    case 'MCP_HANDSHAKE'
        entry = mk('transport', {'mcp.call'});
    case 'MCP_PAGINATION'
        entry = mk('transport', {'mcp.call'});
    case 'MCP_DUPLICATE_TOOL'
        entry = mk('configuration', {'mcp.call'});
    case 'MCP_TOOL_ERROR'
        entry = mk('tool', {'mcp.call'});
    case 'MCP_RPC'
        entry = mk('transport', {'mcp.call'});
    case 'MCP_TIMEOUT'
        entry = mk('transport', {'mcp.call'});
    case 'MCP_CLOSED'
        entry = mk('lifecycle', {'mcp.call'});
    case 'MCP_CANCELLED'
        entry = mk('lifecycle', {'mcp.call'});
    case 'AGENT_MODEL_REQUIRED'
        entry = mk('configuration', {'run.validate'});
    case 'AGENT_POLICY_REQUIRED'
        entry = mk('configuration', {'run.validate'});
    case 'AGENT_TOOL_SCOPE_REQUIRED'
        entry = mk('configuration', {'run.validate'});
    case 'AGENT_POLICY_FAILED'
        entry = mk('governance', {'policy.authorize'});
    case 'AGENT_MODEL_FAILED'
        entry = mk('model', {'model.generate', 'model.stream'});
    case 'MODEL_OPERATION_UNSUPPORTED'
        entry = mk('model', {'model.generate', 'model.stream'});
    case 'TOOL_ARGUMENTS_INVALID'
        entry = mk('tool', {'tool.validate'});
    case 'TOOL_INVOCATION_FAILED'
        entry = mk('tool', {'tool.invoke'});
    case 'AGENT_DEADLINE_EXCEEDED'
        entry = mk('lifecycle', {'run.execute', 'model.generate', 'model.stream', 'tool.invoke'});
    case 'MIDDLEWARE_FAILED'
        entry = mk('internal', {'middleware.invoke'});
    case 'HOOK_FAILED'
        entry = mk('internal', {'hook.invoke'});
    case 'SINK_DELIVERY_FAILED'
        entry = mk('transport', {'sink.emit'});
    case 'STREAM_DELIVERY_FAILED'
        entry = mk('transport', {'stream.deliver'});
    case 'EXECUTION_CLEANUP_FAILED'
        entry = mk('lifecycle', {'run.cleanup'});
    case 'EXECUTION_INTERNAL'
        entry = mk('internal', {'run.execute'});
    otherwise
        entry = [];
end
end

function entry = mk(category, operations)
entry = struct('category', category, 'operations', {operations});
end
